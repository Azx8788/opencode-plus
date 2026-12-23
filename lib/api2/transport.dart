import 'dart:convert';
import 'dart:io' show HandshakeException;
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'dialect.dart';
import '../domain/models.dart' show unexpectedHealthShapeTag;
import 'http_keep_alive.dart' if (dart.library.io) 'http_keep_alive_io.dart';
import '../diagnostics/perf_trace.dart';
import '../ui/kit/kit_redact.dart';
import '../domain/server_trust.dart';

/// Transport layer for the OpenCode 2 server API (`/api/...`).
///
/// Owns base-URL normalization, HTTP Basic auth (username is always
/// `opencode`), timeouts, and typed mapping of the `_tag`-discriminated
/// error envelope.
///
/// Credentials travel in the `Authorization` header and nowhere else. The
/// server also accepts `?auth_token=<basic token>` for contexts where
/// headers are awkward, and this class used to offer helpers that built such
/// URLs — but a URL is logged by proxies and servers, lands in crash
/// reports, and is visible in a screenshot, and base64 of
/// `opencode:<password>` is trivially reversible. The one context that
/// needed it, the PTY WebSocket upgrade, uses a single-use 60-second ticket
/// instead (docs/opencode2-protocol-notes.md §9), so the helpers were dead
/// weight pointed at the user's password. Do not reintroduce them.
class Api2Transport {
  /// Server root without a trailing slash or `/api` suffix.
  final String serverRoot;
  final String username;
  final String password;
  final String? cleartextConfirmedOrigin;
  final String? certificatePinSha256;
  late final Dio _dio;
  bool _closed = false;

  static const connectTimeout = Duration(seconds: 8);
  static const requestTimeout = Duration(minutes: 2);
  static const longPollTimeout = Duration(minutes: 10);

  Dio get dio => _dio;
  bool get isClosed => _closed;
  String get apiBase => '$serverRoot/api';

  Api2Transport({
    required String baseUrl,
    required this.password,
    this.username = 'opencode',
    this.cleartextConfirmedOrigin,
    this.certificatePinSha256,
  }) : serverRoot = normalizeServerRoot(baseUrl) {
    KitRedact.registerKnownSecret(password);
    _dio = Dio(
      BaseOptions(
        baseUrl: '${normalizeServerRoot(baseUrl)}/api',
        connectTimeout: connectTimeout,
        receiveTimeout: requestTimeout,
        followRedirects: false,
        maxRedirects: 0,
        responseType: ResponseType.json,
        validateStatus: (s) => s != null && s >= 200 && s < 300,
      ),
    );
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          try {
            validateServerTrust(
              baseUrl: serverRoot,
              cleartextConfirmedOrigin: cleartextConfirmedOrigin,
              certificatePinSha256: certificatePinSha256,
            );
            if (serverOrigin(options.uri.origin) != serverOrigin(serverRoot) ||
                options.uri.userInfo.isNotEmpty) {
              throw const ServerOriginChangedException();
            }
            options.followRedirects = false;
            options.maxRedirects = 0;
            handler.next(options);
          } on Exception catch (error) {
            handler.reject(DioException(requestOptions: options, error: error));
          }
        },
      ),
    );
    configureHttpKeepAlive(
      _dio,
      baseUrl: serverRoot,
      cleartextConfirmedOrigin: cleartextConfirmedOrigin,
      certificatePinSha256: certificatePinSha256,
    );
    if (password.isNotEmpty) {
      _dio.options.headers['Authorization'] = 'Basic $basicToken';
    }
    PerfTraceInterceptor.attach(_dio, 'oc2');
  }

  /// Strips trailing slashes and a trailing `/api` path segment so both
  /// `http://host:4097` and `http://host:4097/api/` resolve identically.
  static String normalizeServerRoot(String url) {
    var root = url.trim();
    while (root.endsWith('/')) {
      root = root.substring(0, root.length - 1);
    }
    if (root.endsWith('/api')) {
      root = root.substring(0, root.length - 4);
    }
    return root;
  }

  /// `base64("opencode:<password>")` — the value carried by the Basic header.
  /// Header only: see the class comment on why it never enters a URL.
  String get basicToken => base64Encode(utf8.encode('$username:$password'));

  String get authorizationHeader => 'Basic $basicToken';

  void close() {
    if (_closed) return;
    _closed = true;
    _dio.close(force: true);
  }

  Future<dynamic> getJson(
    String path, {
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
    Duration? receiveTimeout,
  }) => _send(
    path,
    method: 'GET',
    query: query,
    cancelToken: cancelToken,
    receiveTimeout: receiveTimeout,
  );

  /// Upper bound for one JSON response read by [getJsonBounded].
  static const int defaultJsonByteLimit = 32 * 1024 * 1024;
  static const int _errorBodyLimit = 256 * 1024;

  /// GET JSON with a byte budget and no double copy of a declared body.
  ///
  /// A response with `Content-Length` inside [byteLimit] is read straight
  /// into one array of that size; only a short or unexpectedly longer body
  /// takes the fallback path. Over-limit responses are cancelled before JSON
  /// decoding, so a large conversation page cannot allocate chunks + joined
  /// body + string + tree all at once. Error envelopes are still decoded so
  /// callers see the same typed [Api2Error] as [getJson].
  Future<dynamic> getJsonBounded(
    String path, {
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
    Duration? receiveTimeout,
    int byteLimit = defaultJsonByteLimit,
  }) async {
    if (byteLimit <= 0) {
      throw ArgumentError.value(byteLimit, 'byteLimit');
    }
    final known = _dialect;
    final route = known == Api2Dialect.stable
        ? stableRoute('GET', path, query: query)
        : Api2Route('GET', path, query: query);
    try {
      final response = await _dio.request<ResponseBody>(
        route.path,
        queryParameters: _cleanQuery(route.query),
        options: Options(
          method: 'GET',
          responseType: ResponseType.stream,
          receiveTimeout: receiveTimeout ?? requestTimeout,
          validateStatus: (_) => true,
        ),
        cancelToken: cancelToken,
      );
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300) {
        final data = await _readErrorBody(response);
        final errorResponse = Response<dynamic>(
          requestOptions: response.requestOptions,
          data: data,
          statusCode: status,
          statusMessage: response.statusMessage,
          headers: response.headers,
        );
        throw mapError(
          DioException(
            requestOptions: response.requestOptions,
            response: errorResponse,
            type: DioExceptionType.badResponse,
          ),
          'GET ${route.path}',
        );
      }
      final bytes = await _readBoundedBytes(response, byteLimit, cancelToken);
      final dynamic decoded = jsonDecode(utf8.decode(bytes));
      if (known == null && path == '/health') _dialect = Api2Dialect.beta;
      return known == Api2Dialect.stable
          ? stableResponse('GET', path, decoded)
          : decoded;
    } on DioException catch (e) {
      if (known == null &&
          e.response?.statusCode == 404 &&
          _moved('GET', path, query: query) &&
          await _detectStable()) {
        return getJsonBounded(
          path,
          query: query,
          cancelToken: cancelToken,
          receiveTimeout: receiveTimeout,
          byteLimit: byteLimit,
        );
      }
      throw mapError(e, 'GET ${route.path}');
    } on Api2Error {
      rethrow;
    } on FormatException catch (e) {
      throw Api2RequestError(
        'GET ${route.path} returned invalid JSON: ${e.message}',
      );
    }
  }

  Future<Uint8List> _readBoundedBytes(
    Response<ResponseBody> response,
    int byteLimit,
    CancelToken? cancelToken,
  ) async {
    final stream = response.data?.stream;
    if (stream == null) return Uint8List(0);
    final declared = int.tryParse(
      response.headers.value(Headers.contentLengthHeader) ?? '',
    );
    Api2RequestError tooLarge() {
      cancelToken?.cancel('Response exceeds $byteLimit bytes');
      return Api2RequestError('Response exceeds $byteLimit bytes');
    }

    if (declared != null && declared > byteLimit) {
      final error = tooLarge();
      await stream.listen((_) {}).cancel();
      throw error;
    }
    if (declared != null && declared >= 0) {
      final buffer = Uint8List(declared);
      var offset = 0;
      List<Uint8List>? chunks;
      var total = 0;
      await for (final chunk in stream) {
        if (chunk.isEmpty) continue;
        if (chunks != null) {
          if (total + chunk.length > byteLimit) throw tooLarge();
          chunks.add(chunk);
          total += chunk.length;
          continue;
        }
        if (offset + chunk.length <= declared) {
          buffer.setRange(offset, offset + chunk.length, chunk);
          offset += chunk.length;
        } else {
          total = offset + chunk.length;
          if (total > byteLimit) throw tooLarge();
          chunks = <Uint8List>[
            if (offset > 0) Uint8List.sublistView(buffer, 0, offset),
            chunk,
          ];
        }
      }
      if (chunks != null) return _joinChunks(chunks, total);
      if (offset == declared) return buffer;
      return Uint8List.sublistView(buffer, 0, offset);
    }

    final chunks = <Uint8List>[];
    var total = 0;
    await for (final chunk in stream) {
      if (chunk.isEmpty) continue;
      if (total + chunk.length > byteLimit) throw tooLarge();
      chunks.add(chunk);
      total += chunk.length;
    }
    if (chunks.isEmpty) return Uint8List(0);
    if (chunks.length == 1) return chunks.single;
    return _joinChunks(chunks, total);
  }

  static Uint8List _joinChunks(List<Uint8List> chunks, int total) {
    final joined = Uint8List(total);
    var offset = 0;
    for (final chunk in chunks) {
      joined.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    return joined;
  }

  Future<dynamic> _readErrorBody(Response<ResponseBody> response) async {
    final stream = response.data?.stream;
    if (stream == null) return null;
    final bytes = BytesBuilder(copy: false);
    try {
      await for (final chunk in stream) {
        if (bytes.length + chunk.length > _errorBodyLimit) break;
        bytes.add(chunk);
      }
    } catch (_) {
      // Keep whatever the server sent before the stream broke.
    }
    if (bytes.isEmpty) return null;
    final text = utf8.decode(bytes.takeBytes(), allowMalformed: true);
    try {
      return jsonDecode(text);
    } on FormatException {
      return text;
    }
  }

  Future<dynamic> postJson(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
    Duration? receiveTimeout,
  }) => _send(
    path,
    method: 'POST',
    body: body,
    query: query,
    cancelToken: cancelToken,
    receiveTimeout: receiveTimeout,
  );

  Future<dynamic> putJson(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
  }) => _send(path, method: 'PUT', body: body, query: query);

  Future<dynamic> patchJson(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
  }) => _send(path, method: 'PATCH', body: body, query: query);

  Future<dynamic> deleteJson(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
  }) => _send(path, method: 'DELETE', body: body, query: query);

  Future<dynamic> _send(
    String path, {
    required String method,
    Object? body,
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
    Duration? receiveTimeout,
  }) async {
    final known = _dialect;
    final route = known == Api2Dialect.stable
        ? stableRoute(method, path, query: query, body: body)
        : Api2Route(method, path, query: query, body: body);
    try {
      final response = await _dio.request<dynamic>(
        route.path,
        data: route.body,
        queryParameters: _cleanQuery(route.query),
        options: Options(
          method: route.method,
          receiveTimeout: receiveTimeout ?? requestTimeout,
        ),
        cancelToken: cancelToken,
      );
      if (known == null && path == '/health') _dialect = Api2Dialect.beta;
      return known == Api2Dialect.stable
          ? stableResponse(method, path, response.data)
          : response.data;
    } on DioException catch (e) {
      // A 404 before the generation is known may only mean this is the
      // stable line, where the route moved. Ask once, then send it again
      // the way that generation expects. Health is the usual first call, so
      // connecting settles this with no extra request on a beta server.
      if (known == null &&
          e.response?.statusCode == 404 &&
          _moved(method, path, query: query, body: body) &&
          await _detectStable()) {
        return _send(
          path,
          method: method,
          body: body,
          query: query,
          cancelToken: cancelToken,
          receiveTimeout: receiveTimeout,
        );
      }
      throw mapError(e, '${route.method} ${route.path}');
    }
  }

  Api2Dialect? _dialect;

  /// The API generation this server speaks; null until a request settled it.
  Api2Dialect? get dialect => _dialect;

  /// Records a generation learned elsewhere (the connect-time probe reports
  /// the server's version), so no request has to find it out again.
  void settleDialect(Api2Dialect value) => _dialect = value;

  bool _moved(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
  }) {
    try {
      final route = stableRoute(method, path, query: query, body: body);
      return route.method != method || route.path != path;
    } on Api2RemovedInStable {
      return true;
    }
  }

  /// `/api/info` exists only on the stable line. Anything but a clean answer
  /// leaves the generation unknown, so a later request can ask again.
  Future<bool> _detectStable() async {
    try {
      final response = await _dio.get<dynamic>(
        '/info',
        options: Options(receiveTimeout: const Duration(seconds: 8)),
      );
      final data = response.data;
      if (data is Map && data['version'] is String) {
        _dialect = Api2Dialect.stable;
        return true;
      }
    } on DioException catch (e) {
      // A clean 404 is the beta answering; remember it so later 404s do not
      // ask again. Anything else (auth, a dropped connection) settles nothing.
      if (e.response?.statusCode == 404) _dialect = Api2Dialect.beta;
    }
    return false;
  }

  /// Raw bytes (used by `/api/fs/read/...` which has no JSON envelope).
  Future<List<int>> getBytes(
    String path, {
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    final known = _dialect;
    final route = known == Api2Dialect.stable
        ? stableRoute('GET', path, query: query)
        : Api2Route('GET', path, query: query);
    try {
      final response = await _dio.get<List<int>>(
        route.path,
        queryParameters: _cleanQuery(route.query),
        options: Options(responseType: ResponseType.bytes),
        cancelToken: cancelToken,
        onReceiveProgress: onReceiveProgress,
      );
      return response.data ?? const [];
    } on DioException catch (e) {
      if (known == null &&
          e.response?.statusCode == 404 &&
          _moved('GET', path, query: query) &&
          await _detectStable()) {
        return getBytes(
          path,
          query: query,
          cancelToken: cancelToken,
          onReceiveProgress: onReceiveProgress,
        );
      }
      throw mapError(e, 'GET ${route.path}');
    }
  }

  /// Opens a long-lived SSE response with no receive timeout.
  Future<Response<ResponseBody>> openStream(
    String path, {
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
  }) async {
    try {
      return await _dio.get<ResponseBody>(
        path,
        queryParameters: _cleanQuery(query),
        options: Options(
          responseType: ResponseType.stream,
          headers: {'Accept': 'text/event-stream'},
          receiveTimeout: null,
        ),
        cancelToken: cancelToken,
      );
    } on DioException catch (e) {
      throw mapError(e, 'GET $path');
    }
  }

  /// Reads `/api/health`. 503 while the app layer boots surfaces as
  /// [Api2Unavailable]; a missing/denied password as [Api2AuthRequired].
  Future<Api2Health> health({CancelToken? cancelToken}) async {
    final json = await getJson('/health', cancelToken: cancelToken);
    final version = json is Map ? json['version'] : null;
    final supportedVersion =
        version is String &&
        (version.startsWith('0.0.0-beta-') ||
            (int.tryParse(version.split('.').first) ?? 0) >= 2);
    if (json is! Map<String, dynamic> ||
        json['healthy'] is! bool ||
        !supportedVersion) {
      // OC1 also serves /api/health, but without an OC2 version. A web UI
      // can answer HTML with 200. Neither proves a supported connection.
      // Preserve this signal through the domain mapper so connect re-probes
      // and shows the explicit legacy-upgrade explanation.
      throw const Api2RequestError(
        'This address did not return an OpenCode 2 health response.',
        statusCode: 200,
        tag: unexpectedHealthShapeTag,
      );
    }
    return Api2Health.fromJson(json);
  }

  /// Health probe that also reports whether the server speaks the v2 API
  /// this client targets (any `0.0.0-beta-*`/newer server that serves
  /// `/api/health` qualifies; the version string is surfaced for pinning).
  Future<Api2Health> checkServer({CancelToken? cancelToken}) async {
    final health = await this.health(cancelToken: cancelToken);
    if (!health.healthy) {
      throw Api2Unavailable(
        'Server at $serverRoot is not healthy'
        '${health.version != null ? ' (version ${health.version})' : ''}',
      );
    }
    return health;
  }

  Map<String, dynamic>? _cleanQuery(Map<String, dynamic>? query) {
    if (query == null) return null;
    final cleaned = <String, dynamic>{};
    query.forEach((key, value) {
      if (value != null) cleaned[key] = value;
    });
    return cleaned.isEmpty ? null : cleaned;
  }

  /// Maps a transport failure onto the typed [Api2Error] hierarchy using the
  /// `_tag`-discriminated error envelope. 401 is always [Api2AuthRequired]
  /// even when the body is empty (the Basic-auth gate sends none).
  static Api2Error mapError(DioException e, String what) {
    final trustTag = serverTrustErrorTag(e.error);
    if (trustTag != null) {
      return Api2NetworkError(e.error.toString(), tag: trustTag);
    }
    if (e.error is HandshakeException ||
        e.type == DioExceptionType.badCertificate) {
      return const Api2NetworkError(
        'The server certificate could not be verified.',
      );
    }
    final status = e.response?.statusCode;
    var raw = e.response?.data;
    // Byte downloads still carry JSON error envelopes. Preserve their tags so
    // a missing session cannot be mistaken for a missing export endpoint.
    if (raw is List<int>) {
      try {
        raw = utf8.decode(raw);
      } catch (_) {}
    }
    Map<String, dynamic>? body;
    if (raw is Map) {
      body = Map<String, dynamic>.from(raw);
    } else if (raw is String && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) body = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    final tag = body?['_tag']?.toString() ?? body?['code']?.toString();
    final message =
        body?['message']?.toString() ??
        (status != null ? 'HTTP $status' : e.message ?? 'network error');
    if (status == 401 || tag == 'UnauthorizedError') {
      return Api2AuthRequired('$what: authentication required', body: body);
    }
    if (status == null) {
      final timedOut =
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout;
      return Api2NetworkError(
        '$what failed: $message',
        timedOut: timedOut,
        cancelled: e.type == DioExceptionType.cancel,
      );
    }
    if (status == 503 ||
        tag == 'ServiceUnavailableError' ||
        tag == 'service_starting' ||
        tag == 'service_stopping' ||
        tag == 'service_failed') {
      return Api2Unavailable(
        '$what: $message',
        statusCode: status,
        tag: tag,
        body: body,
      );
    }
    return Api2RequestError(
      '$what failed (HTTP $status): $message',
      statusCode: status,
      tag: tag,
      body: body,
    );
  }
}

/// `GET /api/health` payload.
class Api2Health {
  final bool healthy;
  final String? version;
  final int? pid;
  Api2Health({required this.healthy, this.version, this.pid});

  factory Api2Health.fromJson(Map<String, dynamic> j) => Api2Health(
    healthy: j['healthy'] == true,
    version: j['version']?.toString(),
    pid: j['pid'] is num ? (j['pid'] as num).toInt() : null,
  );
}

/// Base class for every failure surfaced by [Api2Transport].
sealed class Api2Error implements Exception {
  final String message;
  final int? statusCode;
  final String? tag;
  final Map<String, dynamic>? body;
  const Api2Error(this.message, {this.statusCode, this.tag, this.body});

  bool get isNotFound => statusCode == 404;
  bool get isConflict => statusCode == 409;

  /// Extra field carried by the tagged error (e.g. `sessionID`, `field`).
  String? detail(String key) => body?[key]?.toString();

  @override
  String toString() => message;
}

/// 401 — bad or missing password. Distinct so callers can prompt for
/// credentials instead of retrying.
class Api2AuthRequired extends Api2Error {
  const Api2AuthRequired(super.message, {super.body})
    : super(statusCode: 401, tag: 'UnauthorizedError');
}

/// Could not reach the server at all (DNS, refused, timeout, cancelled).
class Api2NetworkError extends Api2Error {
  final bool timedOut;
  final bool cancelled;
  const Api2NetworkError(
    super.message, {
    this.timedOut = false,
    this.cancelled = false,
    super.tag,
  });
}

/// 503 / boot-time `service_starting|stopping|failed` bodies.
class Api2Unavailable extends Api2Error {
  const Api2Unavailable(
    super.message, {
    super.statusCode,
    super.tag,
    super.body,
  });
}

/// Any other non-2xx with an optional `_tag`-typed body.
class Api2RequestError extends Api2Error {
  const Api2RequestError(
    super.message, {
    super.statusCode,
    super.tag,
    super.body,
  });
}
