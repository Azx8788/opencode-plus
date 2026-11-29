import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/api2/client.dart';
import 'package:opencode_mobile/api2/dialect.dart';
import 'package:opencode_mobile/api2/models.dart';
import 'package:opencode_mobile/api2/transport.dart';
import 'package:opencode_mobile/channels/channel_tasks.dart';
import 'package:opencode_mobile/channels/manager/manager_agent.dart';
import 'package:opencode_mobile/channels/manager/opencode_manager_model.dart';

const _model = Api2ModelRef(
  providerID: 'configured-provider',
  id: 'manager-alias',
);
const _password = 'fixture-phone-server-password';
const _textRoute = '/api/experimental/generate/text';
const _originalRoute = '/api/experimental/generate';

typedef _Response = ({int status, Object? body});

_Response _text(String text) => (
  status: 200,
  body: {
    'data': {'text': text},
  },
);

class _Server {
  _Server(this._server, List<_Response> responses)
    : client = Api2Client.connect(
        baseUrl: 'http://127.0.0.1:${_server.port}',
        password: _password,
        directory: '/root/projects/fixture',
      ) {
    client.transport.settleDialect(Api2Dialect.stable);
    _server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      paths.add(request.uri.path);
      requests.add((
        uri: request.uri,
        body: body,
        auth: request.headers.value('Authorization'),
      ));
      final response = paths.length <= responses.length
          ? responses[paths.length - 1]
          : (status: 500, body: null);
      request.response.statusCode = response.status;
      if (response.body != null) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(response.body));
      }
      await request.response.close();
    });
  }

  final HttpServer _server;
  final Api2Client client;
  final paths = <String>[];
  final requests = <({Uri uri, Map body, String? auth})>[];

  static Future<_Server> start(List<_Response> responses) async => _Server(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    responses,
  );

  Future<void> close() async {
    client.close();
    await _server.close(force: true);
  }
}

class _Host implements ManagerHost {
  final submitted = <String>[];
  final sent = <String>[];

  @override
  String get channelLabel => 'QQ private chat';
  @override
  String get projectLabel => 'fixture project';

  @override
  Future<String?> submitTask(String text) async {
    submitted.add(text);
    return 'fixture-task';
  }

  @override
  Future<bool> sendMessage(String text) async {
    sent.add(text);
    return true;
  }

  @override
  Future<bool> cancelTask(String id) async => false;
  @override
  List<ChannelTaskRecord> recentTasks({int limit = 10}) => const [];
  @override
  ChannelTaskRecord? taskById(String id) => null;
}

void main() {
  test(
    'uses local server authentication and the exact saved provider alias',
    () async {
      final server = await _Server.start([_text('fixture reply')]);
      addTearDown(server.close);

      expect(
        await server.client.generateText(
          model: _model,
          prompt: 'fixture input',
        ),
        'fixture reply',
      );
      expect(server.paths, [_textRoute]);
      final request = server.requests.single;
      expect(request.body, {
        'model': {'id': 'manager-alias', 'providerID': 'configured-provider'},
        'prompt': 'fixture input',
      });
      expect(
        request.uri.queryParameters['location[directory]'],
        '/root/projects/fixture',
      );
      expect(
        request.auth,
        'Basic ${base64Encode(utf8.encode('opencode:$_password'))}',
      );
    },
  );

  test(
    'remembers the older V2 generation route when the new route is absent',
    () async {
      final server = await _Server.start([
        (status: 404, body: null),
        _text('old route'),
        _text('second call'),
      ]);
      addTearDown(server.close);

      for (final expected in ['old route', 'second call']) {
        expect(
          await server.client.generateText(
            model: _model,
            prompt: 'fixture input',
          ),
          expected,
        );
      }
      expect(server.paths, [_textRoute, _originalRoute, _originalRoute]);
      expect(
        server.requests.map((r) => r.body['model']),
        everyElement(_model.toJson()),
      );
    },
  );

  test('a missing provider/model does not trigger another request', () async {
    final server = await _Server.start([
      (status: 404, body: {'_tag': 'ModelNotFoundError'}),
    ]);
    addTearDown(server.close);
    await expectLater(
      server.client.generateText(model: _model, prompt: 'fixture input'),
      throwsA(
        isA<Api2Error>().having((e) => e.tag, 'tag', 'ModelNotFoundError'),
      ),
    );
    expect(server.paths, [_textRoute]);
  });

  test(
    'managed generation keeps task tools and results local to this host',
    () async {
      final server = await _Server.start([
        _text(
          '{"calls":[{"name":"submit_task","arguments":{"text":"run tests"}}]}',
        ),
        _text(
          '```json\n{"calls":[{"name":"send_message","arguments":{"text":"submitted"}}]}\n```',
        ),
        _text('{"calls":[]}'),
        _text('{"calls":[]}'),
      ]);
      addTearDown(server.close);
      final host = _Host();
      final client = OpenCodeManagerModel(
        generate: (prompt) =>
            server.client.generateText(model: _model, prompt: prompt),
      );
      final manager = ChannelManagerAgent(client: client);
      final result = await manager.handleUserMessage(
        conversationKey: 'only-this-chat',
        text: 'please run tests',
        host: host,
      );

      expect(result.spoke, isTrue);
      expect(host.submitted, ['run tests']);
      expect(host.sent, ['submitted']);
      expect(server.paths, [_textRoute, _textRoute, _textRoute]);
      expect(server.requests[1].body['prompt'], contains('fixture-task'));

      await manager.handleUserMessage(
        conversationKey: 'only-this-chat',
        text: 'any updates?',
        host: host,
      );
      expect(
        server.requests.last.body['prompt'],
        contains('"role":"assistant","content":"submitted"'),
      );
    },
  );

  for (final invalid in [
    {
      'name': 'approve_permission',
      'arguments': {'id': 'permission'},
    },
    {
      'name': 'send_message',
      'arguments': {'text': 'hi', 'to': 'other-chat'},
    },
    {'name': 'submit_task', 'arguments': <String, Object?>{}},
  ]) {
    test('rejects the whole plan before a disallowed call: $invalid', () async {
      final client = OpenCodeManagerModel(
        generate: (_) async => jsonEncode({
          'calls': [
            {
              'name': 'send_message',
              'arguments': {'text': 'must not send'},
            },
            invalid,
          ],
        }),
      );
      final host = _Host();
      final manager = ChannelManagerAgent(client: client);
      final result = await manager.handleUserMessage(
        conversationKey: 'only-this-chat',
        text: 'hi',
        host: host,
      );

      expect(result.spoke, isFalse);
      expect(result.reason, contains('工具计划'));
      expect(host.sent, isEmpty);
      expect(host.submitted, isEmpty);
    });
  }

  test(
    'replacing the manager ignores an in-flight plan from the old selection',
    () async {
      final reply = Completer<String>();
      final client = OpenCodeManagerModel(generate: (_) => reply.future);
      final manager = ChannelManagerAgent(client: client);
      final host = _Host();
      final pending = manager.handleUserMessage(
        conversationKey: 'only-this-chat',
        text: 'hi',
        host: host,
      );
      client.close();
      reply.complete(
        '{"calls":[{"name":"send_message","arguments":{"text":"old plan"}}]}',
      );
      expect((await pending).spoke, isFalse);
      expect(host.sent, isEmpty);
    },
  );
}
