import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/api2/client.dart';
import 'package:opencode_mobile/api2/gateway_operations.dart';
import 'package:opencode_mobile/domain/server_gateway.dart';

/// A tiny server that answers every request with one status and body, and
/// records what it was asked.
class _Recorder {
  _Recorder(this.status, this.body);

  final int status;
  final Map<String, dynamic> body;
  final List<(String, String)> requests = [];

  Future<HttpServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests.add((request.method, request.uri.path));
      final text = await utf8.decoder.bind(request).join();
      if (text.isNotEmpty) requests.add(('body', text));
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(body));
      await request.response.close();
    });
    return server;
  }
}

Future<Api2OperationsGateway> _gateway(
  HttpServer server, {
  void Function()? onDone,
}) async {
  final client = Api2Client.connect(
    baseUrl: 'http://127.0.0.1:${server.port}',
    password: '',
    directory: '/workspace',
  );
  addTearDown(() {
    client.close();
    onDone?.call();
  });
  return Api2OperationsGateway(client: client);
}

void main() {
  test('undo posts to the compaction boundary route with an empty body', () async {
    final recorder = _Recorder(200, {'data': {}});
    final server = await recorder.start();
    addTearDown(() => server.close(force: true));
    final gateway = await _gateway(server);

    expect(gateway.compactionRevertSupport, CompactionRevertSupport.unknown);
    await gateway.revertCompaction('ses_1', 'cmp_1');

    expect(recorder.requests.first, (
      'POST',
      '/api/session/ses_1/compaction/cmp_1/revert',
    ));
    // The boundary moves; nothing about the messages is sent.
    expect(recorder.requests[1], ('body', '{}'));
    expect(gateway.compactionRevertSupport, CompactionRevertSupport.supported);
  });

  test('session and compaction ids are path-escaped, not concatenated', () async {
    final recorder = _Recorder(200, {'data': {}});
    final server = await recorder.start();
    addTearDown(() => server.close(force: true));
    final gateway = await _gateway(server);

    await gateway.revertCompaction('ses/../admin', 'cmp 1');

    expect(
      recorder.requests.first.$2,
      '/api/session/ses%2F..%2Fadmin/compaction/cmp%201/revert',
    );
  });

  test('a server without the route is remembered, and asked once', () async {
    final recorder = _Recorder(405, {
      '_tag': 'MethodNotAllowedError',
      'message': 'method not allowed',
    });
    final server = await recorder.start();
    addTearDown(() => server.close(force: true));
    final gateway = await _gateway(server);

    await expectLater(
      gateway.revertCompaction('ses_1', 'cmp_1'),
      throwsA(
        isA<CompactionRevertException>().having(
          (error) => error.failure,
          'failure',
          CompactionRevertFailure.unsupported,
        ),
      ),
    );
    expect(gateway.compactionRevertSupport, CompactionRevertSupport.unsupported);

    final before = recorder.requests.length;
    await expectLater(
      gateway.revertCompaction('ses_1', 'cmp_1'),
      throwsA(isA<CompactionRevertException>()),
    );
    // No second request: the answer is a property of the server, not of the
    // moment, so a long press never hammers a route that does not exist.
    expect(recorder.requests.length, before);
  });

  test('an untagged 404 is a missing route, a tagged one is a missing compaction', () async {
    final missingRoute = _Recorder(404, {'message': 'not found'});
    final routeServer = await missingRoute.start();
    addTearDown(() => routeServer.close(force: true));
    final routeGateway = await _gateway(routeServer);
    await expectLater(
      routeGateway.revertCompaction('ses_1', 'cmp_1'),
      throwsA(
        isA<CompactionRevertException>().having(
          (error) => error.failure,
          'failure',
          CompactionRevertFailure.unsupported,
        ),
      ),
    );
    expect(
      routeGateway.compactionRevertSupport,
      CompactionRevertSupport.unsupported,
    );

    final missingCompaction = _Recorder(404, {
      '_tag': 'CompactionNotFoundError',
      'message': 'no such compaction',
    });
    final compactionServer = await missingCompaction.start();
    addTearDown(() => compactionServer.close(force: true));
    final compactionGateway = await _gateway(compactionServer);
    await expectLater(
      compactionGateway.revertCompaction('ses_1', 'cmp_9'),
      throwsA(
        isA<CompactionRevertException>().having(
          (error) => error.failure,
          'failure',
          CompactionRevertFailure.stale,
        ),
      ),
    );
    // The route exists here: this must not be remembered as "unsupported".
    expect(
      compactionGateway.compactionRevertSupport,
      CompactionRevertSupport.unknown,
    );
  });

  test('a running conversation reports busy, not a generic failure', () async {
    final recorder = _Recorder(409, {
      '_tag': 'SessionBusyError',
      'message': 'session is running',
    });
    final server = await recorder.start();
    addTearDown(() => server.close(force: true));
    final gateway = await _gateway(server);

    await expectLater(
      gateway.revertCompaction('ses_1', 'cmp_1'),
      throwsA(
        isA<CompactionRevertException>().having(
          (error) => error.failure,
          'failure',
          CompactionRevertFailure.busy,
        ),
      ),
    );
  });

  test('an empty id never reaches the server', () async {
    final recorder = _Recorder(200, {'data': {}});
    final server = await recorder.start();
    addTearDown(() => server.close(force: true));
    final gateway = await _gateway(server);

    await expectLater(
      gateway.revertCompaction('ses_1', ''),
      throwsA(isA<CompactionRevertException>()),
    );
    expect(recorder.requests, isEmpty);
  });
}
