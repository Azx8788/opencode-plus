import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/api2/client.dart';
import 'package:opencode_mobile/api2/gateway_operations.dart';
import 'package:opencode_mobile/domain/product_repository.dart';
import 'package:opencode_mobile/domain/server_gateway.dart';

typedef _Request = ({
  String method,
  String path,
  String? directory,
  Object? body,
});
typedef _Response = ({int status, Object? json});

const _statePath = '/api/session/ses_1/compaction';
const _compactPath = '/api/session/ses_1/compact';
const _restorePath = '$_statePath/msg_existing/revert';
bool _isState(_Request request) =>
    request.method == 'GET' && request.path == _statePath;
const _options = CompactionOptions(
  retainTurns: 1,
  requestID: 'msg_attempt',
  instructions: '  Keep decisions.  ',
);
const _state = (
  status: 200,
  json: {
    'data': {
      'version': 1,
      'maxRetainTurns': 100,
      'compactionID': 'msg_existing',
    },
  },
);
const _absent = (status: 404, json: null);

Future<({Api2OperationsGateway gateway, List<_Request> requests})> _open(
  _Response Function(_Request) answer,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final requests = <_Request>[];
  server.listen((request) async {
    final text = await utf8.decoder.bind(request).join();
    final log = (
      method: request.method,
      path: request.uri.path,
      directory: request.uri.queryParameters['location[directory]'],
      body: text.isEmpty ? null : jsonDecode(text),
    );
    requests.add(log);
    final reply = answer(log);
    request.response.statusCode = reply.status;
    if (reply.json != null) {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(reply.json));
    }
    await request.response.close();
  });
  final client = Api2Client.connect(
    baseUrl: 'http://127.0.0.1:${server.port}',
    password: '',
    directory: '/work',
  );
  addTearDown(() async {
    client.close();
    await server.close(force: true);
  });
  return (gateway: Api2OperationsGateway(client: client), requests: requests);
}

Future<void> _compact(
  Api2OperationsGateway gateway, [
  CompactionOptions? options,
]) => gateway.compactSession(
  'ses_1',
  providerID: '',
  modelID: '',
  options: options,
);

Matcher _failure(CompactionRevertFailure failure) =>
    isA<CompactionRevertException>().having(
      (e) => e.failure,
      'failure',
      failure,
    );

void main() {
  test('stock server sees only a legacy empty compaction payload', () async {
    final (:gateway, :requests) = await _open(
      (request) =>
          request.path == _statePath ? _absent : (status: 200, json: null),
    );
    expect(await gateway.loadCompactionState('ses_1'), isNull);
    await expectLater(
      _compact(gateway, _options),
      throwsA(isA<ProductException>()),
    );
    await expectLater(
      gateway.revertCompaction('ses_1', 'msg_existing'),
      throwsA(_failure(CompactionRevertFailure.unsupported)),
    );
    await _compact(gateway);
    final posts = requests.where((r) => r.method == 'POST');
    expect(posts.single.path, _compactPath);
    expect(posts.single.body, isEmpty);
  });

  test(
    'extension accepts exact turns and trimmed one-time instructions',
    () async {
      final (:gateway, :requests) = await _open((request) {
        if (_isState(request)) return _state;
        return (
          status: 200,
          json: {
            'data': {
              'id': 'msg_attempt',
              'type': 'compaction',
              'sessionID': 'ses_1',
              'payload': {
                'instructions': 'Keep decisions.',
                'retain': {'mode': 'turn', 'turns': 1},
              },
            },
          },
        );
      });
      await _compact(gateway, _options);
      expect(requests.map((r) => (r.method, r.path)), [
        ('GET', _statePath),
        ('POST', _statePath),
      ]);
      expect(requests.every((r) => r.directory == '/work'), isTrue);
      expect(requests.last.body, {
        'id': 'msg_attempt',
        'instructions': 'Keep decisions.',
        'retain': {'mode': 'turn', 'turns': 1},
      });
    },
  );

  test('ignoring the option payload cannot be reported as success', () async {
    final (:gateway, :requests) = await _open(
      (request) => _isState(request)
          ? _state
          : (
              status: 200,
              json: {
                'data': {
                  'type': 'compaction',
                  'sessionID': 'ses_1',
                  'payload': {},
                },
              },
            ),
    );
    await expectLater(
      _compact(gateway, _options),
      throwsA(isA<ProductException>()),
    );
    expect(requests.length, 2);
  });

  test(
    'a missing extension write never falls back to ordinary compaction',
    () async {
      final (:gateway, :requests) = await _open(
        (request) => _isState(request) ? _state : _absent,
      );
      await expectLater(
        _compact(gateway, _options),
        throwsA(
          isA<CompactionStartException>().having(
            (error) => error.failure,
            'failure',
            CompactionStartFailure.unsupported,
          ),
        ),
      );
      expect(requests.where((r) => r.method == 'POST').single.path, _statePath);
    },
  );

  test('future or malformed protocol never triggers a mutation', () async {
    final (:gateway, :requests) = await _open(
      (_) => (
        status: 200,
        json: {
          'data': {'version': 2, 'maxRetainTurns': 100},
        },
      ),
    );
    await expectLater(
      _compact(gateway, _options),
      throwsA(isA<ProductException>()),
    );
    expect(requests.single.method, 'GET');
  });

  test(
    'undo posts only for the exact server-confirmed head checkpoint',
    () async {
      var undone = false;
      final (:gateway, :requests) = await _open((request) {
        if (request.path == _statePath) {
          return undone
              ? (
                  status: 200,
                  json: {
                    'data': {'version': 1, 'maxRetainTurns': 100},
                  },
                )
              : _state;
        }
        undone = true;
        return (status: 204, json: null);
      });
      await expectLater(
        gateway.revertCompaction('ses_1', 'msg_older'),
        throwsA(_failure(CompactionRevertFailure.stale)),
      );
      expect(requests.single.method, 'GET');
      await gateway.revertCompaction('ses_1', 'msg_existing');
      final post = requests.where((r) => r.method == 'POST').single;
      expect(post.path, _restorePath);
      expect(post.body, isEmpty);
      expect(post.directory, '/work');
    },
  );

  test(
    'an acknowledgment without a changed boundary is not a successful undo',
    () async {
      final (:gateway, requests: _) = await _open(
        (request) =>
            request.path == _statePath ? _state : (status: 204, json: null),
      );
      await expectLater(
        gateway.revertCompaction('ses_1', 'msg_existing'),
        throwsA(_failure(CompactionRevertFailure.failed)),
      );
    },
  );

  test('a server that becomes busy after the read refuses the undo', () async {
    final (:gateway, :requests) = await _open(
      (request) => request.path == _statePath
          ? _state
          : (
              status: 409,
              json: {'_tag': 'SessionBusyError', 'message': 'busy'},
            ),
    );
    await expectLater(
      gateway.revertCompaction('ses_1', 'msg_existing'),
      throwsA(_failure(CompactionRevertFailure.busy)),
    );
    expect(requests.last.path, _restorePath);
  });

  test('a tagged session 404 is not mistaken for a missing endpoint', () async {
    final (:gateway, :requests) = await _open(
      (_) => (
        status: 404,
        json: {'_tag': 'SessionNotFoundError', 'message': 'missing'},
      ),
    );
    await expectLater(
      gateway.loadCompactionState('ses_1'),
      throwsA(isA<ProductException>()),
    );
    expect(requests.single.method, 'GET');
  });
}
