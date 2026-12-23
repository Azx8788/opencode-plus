import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/api2/sse2.dart';
import 'package:opencode_mobile/api2/transport.dart';

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 6),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition was not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  group('Api2EventBackoff', () {
    test('foreground waits double to the 16 s cap', () {
      const backoff = Api2EventBackoff();
      expect(
        [
          for (var attempt = 1; attempt <= 7; attempt++)
            backoff.foregroundDelay(attempt).inMilliseconds,
        ],
        [1000, 2000, 4000, 8000, 16000, 16000, 16000],
      );
    });

    test('hidden waits use the 60-120 s range after two attempts', () {
      const backoff = Api2EventBackoff();
      expect(
        backoff
            .delayFor(
              attempt: 2,
              hidden: true,
              batterySaver: false,
              nextInt: (_) => 0,
            )
            .inSeconds,
        2,
      );
      expect(
        backoff
            .delayFor(
              attempt: 3,
              hidden: true,
              batterySaver: false,
              nextInt: (_) => 0,
            )
            .inSeconds,
        60,
      );
      expect(
        backoff
            .delayFor(
              attempt: 3,
              hidden: true,
              batterySaver: false,
              nextInt: (max) => max - 1,
            )
            .inSeconds,
        120,
      );
      expect(
        backoff
            .delayFor(
              attempt: 1,
              hidden: true,
              batterySaver: true,
              nextInt: (_) => 0,
            )
            .inSeconds,
        60,
      );
    });
  });

  test(
    'stalled hidden streams do not reset backoff after receiving bytes',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final opens = <DateTime>[];
      final held = <HttpResponse>[];
      final subscription = server.listen((request) async {
        opens.add(DateTime.now());
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.bufferOutput = false;
        request.response.write(': first\n\n');
        await request.response.flush();
        // Receive bytes for longer than resetAfterStable, then go silent.
        // A stalled end must never count as stable.
        await Future<void>.delayed(const Duration(milliseconds: 80));
        request.response.write(': second\n\n');
        await request.response.flush();
        // Keep the stream open silently so the 250 ms stall watchdog owns
        // the end of every attempt.
        held.add(request.response);
      });
      final transport = Api2Transport(
        baseUrl: 'http://127.0.0.1:${server.port}',
        password: 'test',
      );
      final stream = Api2EventStream(
        transport: transport,
        onEvent: (_, _) {},
        onStatus: (_) {},
        backoff: const Api2EventBackoff(
          resetAfterStable: Duration(milliseconds: 40),
          stallTimeout: Duration(milliseconds: 250),
          baseDelay: Duration(milliseconds: 20),
          maxDelay: Duration(milliseconds: 160),
          hiddenMinDelay: Duration(milliseconds: 400),
          hiddenMaxDelay: Duration(milliseconds: 420),
          hiddenAfterAttempts: 2,
        ),
        nextInt: (_) => 0,
      );
      stream.setHidden(true);
      stream.start();
      try {
        await _waitUntil(() => opens.length >= 4);
      } finally {
        await stream.dispose();
        transport.close();
        await subscription.cancel();
        for (final response in held) {
          try {
            await response.close();
          } catch (_) {}
        }
        await server.close(force: true);
      }

      final gaps = [
        for (var i = 1; i < opens.length; i++)
          opens[i].difference(opens[i - 1]).inMilliseconds,
      ];
      // Each attempt: 80 ms of bytes + 250 ms stall + retry delay.
      // Without the stall check the delay stays at 40 ms because 80 ms of
      // bytes "resets" the backoff, and the third gap never reaches hidden.
      expect(gaps[0], greaterThanOrEqualTo(320));
      expect(gaps[1], greaterThanOrEqualTo(350));
      expect(gaps[2], greaterThanOrEqualTo(650));
      expect(gaps[2] - gaps[1], greaterThanOrEqualTo(200));
    },
  );

  test(
    'a stream receiving bytes for the stability window resets backoff',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final reconnectingDelays = <int>[];
      var index = 0;
      final subscription = server.listen((request) async {
        final i = index++;
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.bufferOutput = false;
        if (i < 3) {
          await request.response.flush();
          await request.response.close();
          return;
        }
        for (var beat = 0; beat < 5; beat++) {
          request.response.write(': ping\n\n');
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        await request.response.close();
      });
      final transport = Api2Transport(
        baseUrl: 'http://127.0.0.1:${server.port}',
        password: 'test',
      );
      late final Api2EventStream stream;
      stream = Api2EventStream(
        transport: transport,
        onEvent: (_, _) {},
        onStatus: (status) {
          if (status == Api2StreamStatus.reconnecting) {
            final next = stream.nextAttempt.value;
            if (next != null) {
              final delay = next.difference(DateTime.now()).inMilliseconds;
              // A new pump also reports reconnecting while the previous
              // nextAttempt is already in the past; only the schedule set
              // after a pump ends has a positive delay.
              if (delay > 0) reconnectingDelays.add(delay);
            }
          }
        },
        backoff: const Api2EventBackoff(
          resetAfterStable: Duration(milliseconds: 150),
          stallTimeout: Duration(milliseconds: 500),
          baseDelay: Duration(milliseconds: 50),
          maxDelay: Duration(seconds: 1),
          hiddenMinDelay: Duration(seconds: 60),
          hiddenMaxDelay: Duration(seconds: 120),
        ),
      );
      stream.start();
      try {
        await _waitUntil(() => index >= 4);
        await _waitUntil(() => reconnectingDelays.length >= 4);
      } finally {
        await stream.dispose();
        transport.close();
        await subscription.cancel();
        await server.close(force: true);
      }
      // Attempts 1..3 increase 100 -> 200 -> 400 ms. The fourth connection
      // receives bytes for ~200 ms (>= 150 ms) and closes cleanly, resetting to
      // the first 100 ms delay instead of the 800 ms an unreset attempt would get.
      expect(reconnectingDelays.sublist(0, 3), [
        closeTo(100, 20),
        closeTo(200, 20),
        closeTo(400, 20),
      ]);
      expect(reconnectingDelays[3], lessThan(300));
    },
  );
}
