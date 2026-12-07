/// Pure address derivation and explicit connection probing for Claude Code.
///
/// Claude Code appends `/v1/messages` to `ANTHROPIC_BASE_URL`, so candidates
/// never end in `/v1`. The phone only probes after the person presses Test;
/// deriving or saving a provider never performs network I/O here.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'custom_provider.dart' show ProviderProtocol;

/// The one credential header Claude Code should send.
enum ClaudeGatewayAuth { bearer, apiKey }

/// A deliberately small table of official platforms whose Anthropic endpoint
/// is not the OpenAI root. Add or remove entries here; matching is exact-host
/// based so a similarly named user domain is never rewritten.
const claudeGatewayPathPresets = <String, String>{
  'api.deepseek.com': '/anthropic',
  'open.bigmodel.cn': '/anthropic',
  'api.moonshot.cn': '/anthropic',
  'api.minimax.chat': '/anthropic',
  'api.minimax.io': '/anthropic',
};

abstract final class ClaudeGatewayAddresses {
  static const endpointTails = <String>[
    '/chat/completions',
    '/responses',
    '/messages',
    '/completions',
  ];

  /// Removes copied endpoint tails and trailing slashes, adds a missing
  /// scheme, and rejects credentials/query/fragment rather than leaking them.
  static String normalize(String raw) {
    var value = raw.trim();
    if (value.isEmpty) {
      throw const FormatException('Enter the provider API address');
    }
    if (!value.contains('://')) value = 'https://$value';
    final uri = Uri.tryParse(value);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        RegExp(r'[\x00-\x20\x7f]').hasMatch(value)) {
      throw const FormatException(
        'Use an address like https://gateway.example.com',
      );
    }
    var path = uri.path;
    var changed = true;
    while (changed && path != '/') {
      changed = false;
      while (path.endsWith('/')) {
        path = path.substring(0, path.length - 1);
        changed = true;
      }
      for (final tail in endpointTails) {
        if (path.toLowerCase().endsWith(tail)) {
          path = path.substring(0, path.length - tail.length);
          changed = true;
          break;
        }
      }
    }
    return _build(uri, path);
  }

  /// Candidate Anthropic base addresses, nearest first. A known official
  /// platform prefix is offered first; generic candidates remain available to
  /// the explicit probe, which is the authority on what actually works.
  static List<String> candidates(String raw) {
    final normalized = normalize(raw);
    final uri = Uri.parse(normalized);
    final preset = claudeGatewayPathPresets[uri.host.toLowerCase()];
    final out = <String>[];
    void add(String value) {
      if (!out.contains(value)) out.add(value);
    }

    if (preset != null) add(_build(uri, preset));
    var path = uri.path;
    while (path.endsWith('/') && path.length > 1) {
      path = path.substring(0, path.length - 1);
    }
    if (path.toLowerCase().endsWith('/v1')) {
      path = path.substring(0, path.length - 3);
    }
    while (path.endsWith('/') && path.length > 1) {
      path = path.substring(0, path.length - 1);
    }
    if (path.isNotEmpty && path != '/') {
      add(_build(uri, path));
      var slash = path.lastIndexOf('/');
      while (slash > 0) {
        path = path.substring(0, slash);
        add(_build(uri, path));
        slash = path.lastIndexOf('/');
      }
    }
    add(_build(uri, ''));
    return out;
  }

  /// The no-I/O value placed in the Anthropic address box on first derivation.
  static String derived(String raw) => candidates(raw).first;

  static String _build(Uri uri, String path) {
    final clean = path == '/' ? '' : path;
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: clean,
    ).toString();
  }
}

final class ClaudeGatewayAttempt {
  const ClaudeGatewayAttempt({
    required this.baseUrl,
    required this.auth,
    this.statusCode,
    required this.summary,
  });

  final String baseUrl;
  final ClaudeGatewayAuth auth;
  final int? statusCode;

  /// Bounded and secret-free. The probe redacts the credential before storing.
  final String summary;

  String get authLabel =>
      auth == ClaudeGatewayAuth.bearer ? 'Bearer' : 'x-api-key';
}

final class ClaudeGatewayProbeResult {
  const ClaudeGatewayProbeResult({
    required this.success,
    required this.attempts,
    this.baseUrl,
    this.auth,
    this.modelDiscovery = false,
    this.translated = false,
  });

  final bool success;
  final List<ClaudeGatewayAttempt> attempts;
  final String? baseUrl;
  final ClaudeGatewayAuth? auth;
  final bool translated;

  /// True only when `/v1/models` returned an Anthropic-shaped list containing
  /// at least one id Claude Code's discovery filter keeps.
  final bool modelDiscovery;

  bool get noAnthropicEntrance =>
      !success && attempts.every((attempt) => attempt.statusCode == 404);
}

final class ClaudeGatewayResponse {
  const ClaudeGatewayResponse({required this.statusCode, required this.body});
  final int statusCode;
  final String body;
}

typedef ClaudeGatewayPost =
    Future<ClaudeGatewayResponse> Function(
      Uri url,
      Map<String, String> headers,
      String body,
      Duration timeout,
    );
typedef ClaudeGatewayGet =
    Future<ClaudeGatewayResponse> Function(
      Uri url,
      Map<String, String> headers,
      Duration timeout,
    );

abstract final class ClaudeGatewayProbe {
  static const anthropicVersion = '2023-06-01';
  static const requestTimeout = Duration(seconds: 20);

  static Future<ClaudeGatewayProbeResult> run(
    String providerBaseUrl, {
    required String apiKey,
    required String model,
    List<String>? candidates,
    ProviderProtocol? openAiProtocol,
    Map<String, String> providerHeaders = const {},
    ClaudeGatewayPost? post,
    ClaudeGatewayGet? get,
    Duration timeout = requestTimeout,
  }) async {
    final key = apiKey.trim();
    if (key.isEmpty) throw const FormatException('Enter the provider API key');
    final cleanModel = model.trim();
    if (cleanModel.isEmpty) {
      throw const FormatException('Choose the real model name');
    }
    if (openAiProtocol != null) {
      return _testOpenAi(
        ClaudeGatewayAddresses.normalize(providerBaseUrl),
        openAiProtocol,
        key,
        cleanModel,
        providerHeaders,
        post ?? _post,
        timeout,
      );
    }
    final roots =
        candidates ?? ClaudeGatewayAddresses.candidates(providerBaseUrl);
    final send = post ?? _post;
    final read = get ?? _get;
    final attempts = <ClaudeGatewayAttempt>[];
    final payload = jsonEncode({
      'model': cleanModel,
      'max_tokens': 1,
      'stream': false,
      'messages': [
        {'role': 'user', 'content': '.'},
      ],
    });

    for (final root in roots) {
      for (final auth in ClaudeGatewayAuth.values) {
        final uri = Uri.parse('$root/v1/messages');
        final headers = _headers(key, auth, providerHeaders);
        try {
          final answer = await send(uri, headers, payload, timeout);
          final summary = _summary(answer.body, [
            key,
            ...providerHeaders.values,
          ]);
          attempts.add(
            ClaudeGatewayAttempt(
              baseUrl: root,
              auth: auth,
              statusCode: answer.statusCode,
              summary: summary,
            ),
          );
          if (answer.statusCode == 200 &&
              _jsonObject(answer.body)?['content'] is List) {
            final discovery = await _discover(
              root,
              key,
              auth,
              providerHeaders,
              read,
              timeout,
            );
            return ClaudeGatewayProbeResult(
              success: true,
              attempts: List.unmodifiable(attempts),
              baseUrl: root,
              auth: auth,
              modelDiscovery: discovery,
            );
          }
          if (answer.statusCode == 404) break;
          if (answer.statusCode != 401 && answer.statusCode != 403) break;
        } on Object catch (error) {
          attempts.add(
            ClaudeGatewayAttempt(
              baseUrl: root,
              auth: auth,
              summary: _networkSummary(error),
            ),
          );
          break;
        }
      }
    }
    return ClaudeGatewayProbeResult(
      success: false,
      attempts: List.unmodifiable(attempts),
    );
  }

  static Future<ClaudeGatewayProbeResult> _testOpenAi(
    String base,
    ProviderProtocol protocol,
    String key,
    String model,
    Map<String, String> providerHeaders,
    ClaudeGatewayPost post,
    Duration timeout,
  ) async {
    final responses = protocol == ProviderProtocol.responses;
    if (!responses && protocol != ProviderProtocol.chatCompletions) {
      throw const FormatException('Unsupported OpenAI protocol');
    }
    const auth = ClaudeGatewayAuth.bearer;
    final uri = Uri.parse('$base${protocol.chatPath}');
    try {
      final answer = await post(
        uri,
        {
          'authorization': 'Bearer $key',
          ...providerHeaders,
          'content-type': 'application/json',
          'accept': 'application/json',
        },
        jsonEncode({
          'model': model,
          'stream': false,
          if (responses) ...{
            'input': '.',
            'max_output_tokens': 16,
            'store': false,
          } else ...{
            'messages': [
              {'role': 'user', 'content': '.'},
            ],
            if (uri.host == 'api.openai.com')
              'max_completion_tokens': 1
            else
              'max_tokens': 1,
          },
        }),
        timeout,
      );
      final body = _jsonObject(answer.body);
      final success =
          answer.statusCode == 200 &&
          body?['error'] == null &&
          body?[responses ? 'output' : 'choices'] is List;
      return ClaudeGatewayProbeResult(
        success: success,
        translated: true,
        baseUrl: base,
        auth: auth,
        attempts: [
          ClaudeGatewayAttempt(
            baseUrl: uri.toString(),
            auth: auth,
            statusCode: answer.statusCode,
            // Never echo provider headers or a response that may contain them.
            summary: success
                ? 'OpenAI protocol confirmed'
                : 'The provider did not return a reply in this OpenAI format',
          ),
        ],
      );
    } on Object catch (error) {
      return ClaudeGatewayProbeResult(
        success: false,
        translated: true,
        attempts: [
          ClaudeGatewayAttempt(
            baseUrl: uri.toString(),
            auth: auth,
            summary: _networkSummary(error),
          ),
        ],
      );
    }
  }

  static Map<String, dynamic>? _jsonObject(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  static Map<String, String> _headers(
    String key,
    ClaudeGatewayAuth auth, [
    Map<String, String> additional = const {},
  ]) => {
    'content-type': 'application/json',
    'accept': 'application/json',
    'anthropic-version': anthropicVersion,
    if (auth == ClaudeGatewayAuth.bearer)
      'authorization': 'Bearer $key'
    else
      'x-api-key': key,
    ...additional,
  };

  static Future<bool> _discover(
    String root,
    String key,
    ClaudeGatewayAuth auth,
    Map<String, String> additional,
    ClaudeGatewayGet get,
    Duration timeout,
  ) async {
    try {
      final answer = await get(
        Uri.parse('$root/v1/models?limit=1000'),
        _headers(key, auth, additional)..remove('content-type'),
        timeout,
      );
      return answer.statusCode == 200 && isAnthropicModelDiscovery(answer.body);
    } on Object {
      return false;
    }
  }

  /// Mirrors the official filter: a `data` array whose ids contain `claude` or
  /// `anthropic` (case-insensitive). OpenAI-only lists therefore keep discovery
  /// off, and the app's own model picker supplies the models instead.
  static bool isAnthropicModelDiscovery(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map || decoded['data'] is! List) return false;
      // OpenAI lists commonly carry `object: "list"` even when every id is a
      // Claude alias. Claude Code's discovery parser expects its own shape.
      if (decoded['object'] == 'list') return false;
      final entries = decoded['data'] as List;
      return entries.any((entry) {
        if (entry is! Map || entry['id'] is! String) return false;
        final id = (entry['id'] as String).toLowerCase();
        return id.contains('claude') || id.contains('anthropic');
      });
    } on FormatException {
      return false;
    }
  }

  static String _summary(String body, Iterable<String> secrets) {
    var text = body;
    for (final secret in secrets.where((value) => value.isNotEmpty)) {
      text = text
          .replaceAll(secret, '[redacted]')
          .replaceAll(
            RegExp('Bearer\\s+${RegExp.escape(secret)}', caseSensitive: false),
            '[redacted]',
          );
    }
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.length > 240) text = '${text.substring(0, 240)}…';
    return text.isEmpty ? 'empty response' : text;
  }

  static String _networkSummary(Object error) => switch (error) {
    TimeoutException() => 'timeout',
    SocketException() => 'network unreachable',
    HandshakeException() => 'TLS handshake failed',
    HttpException() => 'HTTP connection failed',
    _ => 'request failed',
  };

  static Future<ClaudeGatewayResponse> _post(
    Uri url,
    Map<String, String> headers,
    String body,
    Duration timeout,
  ) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.postUrl(url).timeout(timeout);
      request.followRedirects = false;
      request.maxRedirects = 0;
      headers.forEach(request.headers.set);
      request.add(utf8.encode(body));
      final response = await request.close().timeout(timeout);
      final text = await _read(response, timeout);
      return ClaudeGatewayResponse(statusCode: response.statusCode, body: text);
    } finally {
      client.close(force: true);
    }
  }

  static Future<ClaudeGatewayResponse> _get(
    Uri url,
    Map<String, String> headers,
    Duration timeout,
  ) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(url).timeout(timeout);
      request.followRedirects = false;
      request.maxRedirects = 0;
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      final text = await _read(response, timeout);
      return ClaudeGatewayResponse(statusCode: response.statusCode, body: text);
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _read(
    HttpClientResponse response,
    Duration timeout,
  ) async {
    final bytes = <int>[];
    await for (final chunk in response.timeout(timeout)) {
      bytes.addAll(chunk.take(4096 - bytes.length));
      if (bytes.length >= 4096) break;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }
}
