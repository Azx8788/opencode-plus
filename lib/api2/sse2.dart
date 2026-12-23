import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;

import 'events.dart';
import 'transport.dart';
import '../diagnostics/perf_trace.dart';

/// Connection lifecycle surfaced to the UI.
enum Api2StreamStatus { connecting, connected, reconnecting, disconnected }

/// One parsed SSE frame. Unlike the v1 consumer, the `event:` field is
/// preserved — v2 needs it.
class Sse2Frame {
  final String? event;
  final String? id;
  final String data;
  const Sse2Frame({this.event, this.id, required this.data});
}

/// Incremental SSE parser: feed raw bytes, receive complete frames.
///
/// Handles CRLF/LF line endings, `: comment` keep-alives, multi-line `data:`
/// (joined with `\n`), and the `event:`/`id:` fields. A frame larger than
/// [maxFrameBytes] is dropped without killing the stream.
class Sse2Parser {
  final void Function(Sse2Frame frame) onFrame;
  final int maxFrameBytes;

  Sse2Parser(this.onFrame, {this.maxFrameBytes = 16 * 1024 * 1024});

  final List<int> _line = <int>[];
  final List<String> _data = <String>[];
  String? _event;
  String? _id;
  int _frameBytes = 0;
  bool _discarding = false;

  void add(List<int> chunk) {
    for (final byte in chunk) {
      if (byte == 10) {
        final lineBytes = List<int>.from(_line);
        _line.clear();
        _processLine(lineBytes);
        continue;
      }
      if (_line.length >= maxFrameBytes) {
        _line.clear();
        _discarding = true;
        continue;
      }
      _line.add(byte);
    }
  }

  /// Dispatches a trailing frame that was not followed by a blank line.
  void flush() {
    if (_line.isNotEmpty) {
      final lineBytes = List<int>.from(_line);
      _line.clear();
      _processLine(lineBytes);
    }
    _dispatch();
  }

  void _processLine(List<int> lineBytes) {
    if (lineBytes.isNotEmpty && lineBytes.last == 13) {
      lineBytes = lineBytes.sublist(0, lineBytes.length - 1);
    }
    if (lineBytes.isEmpty) {
      if (_discarding) {
        _discarding = false;
        _reset();
        return;
      }
      _dispatch();
      return;
    }
    if (_discarding) return;
    final line = utf8.decode(lineBytes, allowMalformed: true);
    if (line.startsWith(':')) return;
    final colon = line.indexOf(':');
    final field = colon == -1 ? line : line.substring(0, colon);
    var value = colon == -1 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'data':
        _frameBytes += value.length;
        if (_frameBytes > maxFrameBytes) {
          _discarding = true;
          _reset();
          return;
        }
        _data.add(value);
      case 'event':
        _event = value;
      case 'id':
        _id = value;
    }
  }

  void _dispatch() {
    if (_data.isEmpty && _event == null && _id == null) return;
    final frame = Sse2Frame(event: _event, id: _id, data: _data.join('\n'));
    _reset();
    if (frame.data.isNotEmpty) onFrame(frame);
  }

  void _reset() {
    _data.clear();
    _event = null;
    _id = null;
    _frameBytes = 0;
  }
}

/// Retry cadence for [Api2EventStream].
///
/// Mirrors upstream RECON-01: only a connection that actually delivered bytes
/// for [resetAfterStable] and then ended without stalling resets the attempt
/// count. A stalled connection never looks stable, and a hidden app backs off
/// much further than a foreground one after the first quick attempts.
class Api2EventBackoff {
  final Duration resetAfterStable;
  final Duration stallTimeout;
  final Duration baseDelay;
  final Duration maxDelay;
  final Duration hiddenMinDelay;
  final Duration hiddenMaxDelay;
  final int hiddenAfterAttempts;
  final int giveUpVisualAfter;

  const Api2EventBackoff({
    this.resetAfterStable = const Duration(seconds: 30),
    this.stallTimeout = const Duration(seconds: 45),
    this.baseDelay = const Duration(milliseconds: 500),
    this.maxDelay = const Duration(seconds: 16),
    this.hiddenMinDelay = const Duration(seconds: 60),
    this.hiddenMaxDelay = const Duration(seconds: 120),
    this.hiddenAfterAttempts = 2,
    this.giveUpVisualAfter = 6,
  });

  Duration foregroundDelay(int attempt) {
    final shift = attempt.clamp(0, 5);
    final maxMs = maxDelay.inMilliseconds;
    final ms = baseDelay.inMilliseconds * (1 << shift);
    return Duration(milliseconds: ms > maxMs ? maxMs : ms);
  }

  Duration delayFor({
    required int attempt,
    required bool hidden,
    required bool batterySaver,
    required int Function(int max) nextInt,
  }) {
    if (!hidden || (!batterySaver && attempt <= hiddenAfterAttempts)) {
      return foregroundDelay(attempt);
    }
    final minMs = hiddenMinDelay.inMilliseconds;
    final span = hiddenMaxDelay.inMilliseconds - minMs + 1;
    if (span <= 1) return Duration(milliseconds: minMs);
    return Duration(milliseconds: minMs + nextInt(span));
  }
}

enum _PumpEnd { clean, failed, stalled, cancelled }

class _PumpResult {
  final _PumpEnd end;
  final DateTime? connectedAt;
  final DateTime? lastByteAt;
  const _PumpResult(this.end, this.connectedAt, this.lastByteAt);
}

/// `GET /api/event` consumer with automatic reconnect + exponential backoff.
///
/// The stream is volatile: events during a disconnect are lost. Callers must
/// reconcile (refetch sessions/messages/pending lists) whenever [onStatus]
/// reports a reconnect — signalled by `server.connected` arriving again.
class Api2EventStream {
  final Api2Transport transport;
  final void Function(Api2EventEnvelope event, Sse2Frame frame) onEvent;
  final void Function(Api2StreamStatus status) onStatus;
  final void Function(Object error)? onError;
  final Map<String, dynamic> Function()? queryBuilder;
  final String path;
  final Api2EventBackoff backoff;
  final DateTime Function() _now;
  final int Function(int max)? _nextInt;

  Api2EventStream({
    required this.transport,
    required this.onEvent,
    required this.onStatus,
    this.onError,
    this.queryBuilder,
    this.path = '/event',
    Api2EventBackoff? backoff,
    DateTime Function()? now,
    int Function(int max)? nextInt,
    bool hidden = false,
  }) : backoff = backoff ?? const Api2EventBackoff(),
       _now = now ?? DateTime.now,
       _nextInt = nextInt,
       _hidden = hidden;

  CancelToken? _cancelToken;
  StreamSubscription<Uint8List>? _subscription;
  Completer<void>? _streamDone;
  Timer? _retryTimer;
  bool _running = false;
  bool _started = false;
  bool _disposed = false;
  bool _hidden;
  bool _batterySaver = false;
  int _attempt = 0;
  int _generation = 0;
  final _random = Random();
  final _nextAttempt = ValueNotifier<DateTime?>(null);

  /// When the next automatic try is, set with the retry timer and kept
  /// while that try is in flight (a time already past); null while
  /// connected and once disposed. A real schedule, so a screen may count
  /// down to it.
  ValueListenable<DateTime?> get nextAttempt => _nextAttempt;

  void start() {
    assert(!_disposed);
    if (_disposed) return;
    _started = true;
    _connect();
  }

  /// Updates the visibility used for the next retry delay. Foreground attempts
  /// stay fast; hidden/battery-saver attempts use the long jittered range.
  void setHidden(bool hidden, {bool batterySaver = false}) {
    _hidden = hidden;
    _batterySaver = batterySaver;
  }

  /// A person or the foreground woke the stream: drop the waiting timer and
  /// dial immediately from a clean attempt count.
  void retryNow() {
    if (_disposed || !_started || _running) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    _nextAttempt.value = null;
    _attempt = 0;
    _connect();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _started = false;
    _generation += 1;
    _retryTimer?.cancel();
    _retryTimer = null;
    _nextAttempt.value = null;
    _cancelToken?.cancel('Event stream disposed');
    _cancelToken = null;
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    final streamDone = _streamDone;
    _streamDone = null;
    if (streamDone != null && !streamDone.isCompleted) streamDone.complete();
  }

  Map<String, dynamic>? buildQuery() => queryBuilder?.call();

  void handleEvent(Api2EventEnvelope envelope, Sse2Frame frame) =>
      onEvent(envelope, frame);

  void _connect() {
    if (_disposed || _running) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    _running = true;
    final generation = ++_generation;
    onStatus(
      _attempt == 0
          ? Api2StreamStatus.connecting
          : Api2StreamStatus.reconnecting,
    );
    unawaited(
      _pump(generation).then(
        (result) => _finishPump(generation, result),
        onError: (Object error, StackTrace stackTrace) {
          _finishPump(
            generation,
            const _PumpResult(_PumpEnd.failed, null, null),
          );
        },
      ),
    );
  }

  void _finishPump(int generation, _PumpResult result) {
    if (!_isCurrent(generation)) return;
    _running = false;
    final connectedAt = result.connectedAt;
    final lastByteAt = result.lastByteAt;
    final stable =
        result.end != _PumpEnd.stalled &&
        result.end != _PumpEnd.cancelled &&
        connectedAt != null &&
        lastByteAt != null &&
        lastByteAt.difference(connectedAt).inMilliseconds >=
            backoff.resetAfterStable.inMilliseconds;
    if (stable) _attempt = 0;
    _attempt += 1;
    final delay = backoff.delayFor(
      attempt: _attempt,
      hidden: _hidden,
      batterySaver: _batterySaver,
      nextInt: _nextInt ?? _random.nextInt,
    );
    // Known before the status goes out, so whoever hears "reconnecting"
    // already reads when the next try is.
    _nextAttempt.value = _now().add(delay);
    onStatus(
      _attempt >= backoff.giveUpVisualAfter
          ? Api2StreamStatus.disconnected
          : Api2StreamStatus.reconnecting,
    );
    if (!_isCurrent(generation)) {
      _nextAttempt.value = null;
      return;
    }
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (_isCurrent(generation)) _connect();
    });
  }

  Future<_PumpResult> _pump(int generation) async {
    if (!_isCurrent(generation)) {
      return const _PumpResult(_PumpEnd.cancelled, null, null);
    }
    Timer? stallTimer;
    CancelToken? requestCancelToken;
    StreamSubscription<Uint8List>? subscription;
    var subscriptionTerminated = false;
    DateTime? connectedAt;
    DateTime? lastByteAt;
    var outcome = _PumpEnd.failed;
    var stallTriggered = false;
    // Time from (re)connect to the first event: how long the live view
    // waits before anything can move.
    final connectStarted = PerfTrace.nowMicros;
    final attempt = _attempt;
    var sawEvent = false;
    try {
      final cancelToken = CancelToken();
      requestCancelToken = cancelToken;
      _cancelToken = cancelToken;
      final response = await transport.openStream(
        path,
        query: buildQuery(),
        cancelToken: cancelToken,
      );
      if (!_isCurrent(generation)) {
        return const _PumpResult(_PumpEnd.cancelled, null, null);
      }
      connectedAt = _now();
      _nextAttempt.value = null;
      onStatus(Api2StreamStatus.connected);

      final done = Completer<void>();
      _streamDone = done;

      void finish([Object? error, StackTrace? stackTrace]) {
        if (done.isCompleted) return;
        if (error == null) {
          done.complete();
        } else {
          done.completeError(error, stackTrace);
        }
      }

      void armStall() {
        stallTimer?.cancel();
        stallTimer = Timer(backoff.stallTimeout, () {
          if (done.isCompleted || !_isCurrent(generation)) return;
          stallTriggered = true;
          outcome = _PumpEnd.stalled;
          requestCancelToken?.cancel('Event stream stalled');
          finish();
        });
      }

      final parser = Sse2Parser((frame) {
        if (!_isCurrent(generation)) return;
        try {
          final json = jsonDecode(frame.data);
          if (json is Map<String, dynamic>) {
            final envelope = Api2EventEnvelope.fromJson(json);
            if (envelope.type.isNotEmpty) {
              if (!sawEvent) {
                sawEvent = true;
                PerfTrace.recordSince(
                  this is Api2SessionLogStream
                      ? 'events.first.session_log'
                      : 'events.first',
                  connectStarted,
                  attrs: {'api': 'oc2', 'attempt': attempt},
                );
              }
              handleEvent(envelope, frame);
            }
          }
        } catch (_) {
          // Malformed frame - skip it rather than killing the stream.
        }
      });

      subscription = response.data!.stream.cast<Uint8List>().listen(
        (chunk) {
          if (!_isCurrent(generation)) return;
          if (chunk.isNotEmpty) {
            lastByteAt = _now();
            armStall();
          }
          parser.add(chunk);
        },
        onError: (Object error, StackTrace stackTrace) {
          subscriptionTerminated = true;
          if (!stallTriggered) outcome = _PumpEnd.failed;
          finish(error, stackTrace);
        },
        onDone: () {
          subscriptionTerminated = true;
          if (!stallTriggered) {
            if (_isCurrent(generation)) parser.flush();
            outcome = _PumpEnd.clean;
          }
          finish();
        },
        cancelOnError: true,
      );
      _subscription = subscription;
      armStall();
      await done.future;
    } catch (e) {
      if (!stallTriggered) {
        outcome = _PumpEnd.failed;
        if (_isCurrent(generation)) {
          onError?.call(
            e is Api2Error ? e : Exception('Event stream lost: $e'),
          );
        }
      }
    } finally {
      stallTimer?.cancel();
      if (!subscriptionTerminated) await subscription?.cancel();
      if (requestCancelToken != null && !requestCancelToken.isCancelled) {
        requestCancelToken.cancel('Event stream pump finished');
      }
      if (_isCurrent(generation)) {
        _cancelToken = null;
        _subscription = null;
        _streamDone = null;
      }
    }
    return _PumpResult(outcome, connectedAt, lastByteAt);
  }

  bool _isCurrent(int generation) => !_disposed && generation == _generation;
}

/// Durable per-session log reader:
/// `GET /api/experimental/session/{id}/log?after=N&follow=true`.
///
/// Replays the session's durable events from the exclusive [after] cursor,
/// signals the replay/live boundary via [onSynced] when the `log.synced`
/// marker arrives, and — unlike `/api/event` — resumes precisely after a
/// reconnect because the last seen `durable.seq` becomes the next `after`.
class Api2SessionLogStream extends Api2EventStream {
  final String sessionID;
  final bool follow;
  int? _after;

  Api2SessionLogStream({
    required super.transport,
    required this.sessionID,
    int? after,
    this.follow = true,
    required void Function(Api2EventEnvelope event) onEvent,
    void Function(int? seq)? onSynced,
    required super.onStatus,
    super.onError,
  }) : _after = after,
       _onLogEvent = onEvent,
       _onSynced = onSynced,
       super(path: '/experimental/session/$sessionID/log', onEvent: _ignore);

  static void _ignore(Api2EventEnvelope envelope, Sse2Frame frame) {}

  final void Function(Api2EventEnvelope event) _onLogEvent;
  final void Function(int? seq)? _onSynced;

  /// The last durable sequence number observed (replayed or live).
  int? get lastSeq => _after;

  @override
  Map<String, dynamic>? buildQuery() => {
    if (_after != null) 'after': _after,
    'follow': follow,
  };

  @override
  void handleEvent(Api2EventEnvelope envelope, Sse2Frame frame) {
    final event = envelope.event;
    if (event is Api2LogSyncedEvent) {
      if (event.seq != null) _after = event.seq;
      _onSynced?.call(event.seq);
      return;
    }
    final seq = envelope.durable?.seq;
    if (seq != null) _after = seq;
    _onLogEvent(envelope);
  }
}
