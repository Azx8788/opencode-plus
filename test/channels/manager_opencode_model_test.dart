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

const _model = Api2ModelRef(providerID: 'saved', id: 'org/manager-alias');
const _password = 'fixture-server-sign-in';
const _textRoute = '/api/experimental/generate/text';
const _originalRoute = '/api/experimental/generate';
const _emptyPlan = '{"calls":[]}';

typedef _Response = ({int status, Object? body});

_Response _text(String text) => (
  status: 200,
  body: {
    'data': {'text': text},
  },
);

class _Server {
  _Server(this._server, List<_Response> responses, Api2Dialect dialect)
    : client = Api2Client.connect(
        baseUrl: 'http://127.0.0.1:${_server.port}',
        password: _password,
        directory: '/fixture/project',
      ) {
    client.transport.settleDialect(dialect);
    _server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final i = requests.length;
      requests.add((
        uri: request.uri,
        method: request.method,
        body: body,
        auth: request.headers.value(HttpHeaders.authorizationHeader),
      ));
      final response = i < responses.length
          ? responses[i]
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
  final requests = <({Uri uri, String method, Map body, String? auth})>[];

  List<String> get paths =>
      requests.map((request) => request.uri.path).toList();

  static Future<_Server> start(
    List<_Response> responses, {
    Api2Dialect dialect = Api2Dialect.stable,
  }) async {
    final server = _Server(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      responses,
      dialect,
    );
    addTearDown(() async {
      server.client.close();
      await server._server.close(force: true);
    });
    return server;
  }

  Future<String> generate(String prompt) =>
      client.generateText(model: _model, prompt: prompt);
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

  Future<ManagerOutcome> run(ChannelManagerAgent manager, String text) =>
      manager.handleUserMessage(
        conversationKey: 'only-this-chat',
        text: text,
        host: this,
      );
}

void main() {
  test(
    'uses server auth and the exact saved model without a session or a key',
    () async {
      final server = await _Server.start([_text('fixture reply')]);

      expect(await server.generate('fixture input'), 'fixture reply');
      expect(server.paths, [_textRoute]);
      final request = server.requests.single;
      expect(request.method, 'POST');
      expect(request.uri.hasQuery, isFalse);
      expect(request.body, {
        'model': {'id': 'org/manager-alias', 'providerID': 'saved'},
        'prompt': 'fixture input',
      });
      expect(
        request.auth,
        'Basic ${base64Encode(utf8.encode('opencode:$_password'))}',
      );
    },
  );

  test('the bundled server falls back to its older route once', () async {
    final server = await _Server.start([
      (status: 404, body: null),
      _text('old route'),
      _text('same route again'),
    ]);

    expect(await server.generate('first'), 'old route');
    expect(await server.generate('second'), 'same route again');
    expect(server.paths, [_textRoute, _originalRoute, _originalRoute]);
    expect(
      server.requests.map((request) => request.body['model']),
      everyElement(_model.toJson()),
    );
  });

  test('older beta servers use their own registered route', () async {
    final server = await _Server.start([
      _text('beta'),
    ], dialect: Api2Dialect.beta);
    expect(await server.generate('fixture input'), 'beta');
    expect(server.paths, ['/api/generate']);
  });

  test('a missing model does not retry with another route or model', () async {
    final server = await _Server.start([
      (status: 404, body: {'_tag': 'ModelNotFoundError'}),
    ]);
    await expectLater(
      server.generate('fixture input'),
      throwsA(
        isA<Api2Error>().having((e) => e.tag, 'tag', 'ModelNotFoundError'),
      ),
    );
    expect(server.paths, [_textRoute]);
  });

  test(
    'the manager executes its local tools and remembers what the chat saw',
    () async {
      final server = await _Server.start([
        _text(
          '{"calls":[{"name":"submit_task","arguments":{"text":"run tests"}}]}',
        ),
        _text(
          '```json\n{"calls":[{"name":"send_message","arguments":{"text":"submitted"}}]}\n```',
        ),
        _text(_emptyPlan),
        _text(_emptyPlan),
      ]);
      final host = _Host();
      final manager = ChannelManagerAgent(
        client: OpenCodeManagerModel(generate: server.generate),
      );

      final outcome = await host.run(manager, 'please run tests');
      expect(outcome.spoke, isTrue);
      expect(outcome.steps, 3);
      expect(host.submitted, ['run tests']);
      expect(host.sent, ['submitted']);
      expect(server.paths, [_textRoute, _textRoute, _textRoute]);
      expect(server.requests[1].body['prompt'], contains('fixture-task'));

      await host.run(manager, 'any updates?');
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
      final outcome = await host.run(ChannelManagerAgent(client: client), 'hi');

      expect(outcome.spoke, isFalse);
      expect(outcome.reason, contains('工具计划'));
      expect(host.sent, isEmpty);
      expect(host.submitted, isEmpty);
    });
  }

  test('ignores an in-flight plan from a replaced selection', () async {
    final reply = Completer<String>();
    final client = OpenCodeManagerModel(generate: (_) => reply.future);
    final host = _Host();
    final work = host.run(ChannelManagerAgent(client: client), 'hi');
    client.close();
    reply.complete(
      '{"calls":[{"name":"send_message","arguments":{"text":"old plan"}}]}',
    );

    expect((await work).spoke, isFalse);
    expect(host.sent, isEmpty);
  });

  test(
    'stops after a deliberate silence or reaching the configured step limit',
    () async {
      final server = await _Server.start([
        _text('{"calls":[{"name":"stay_silent","arguments":{}}]}'),
        _text('{"calls":[{"name":"list_tasks","arguments":{}}]}'),
      ]);
      final client = OpenCodeManagerModel(generate: server.generate);
      final host = _Host();
      final silence = await host.run(
        ChannelManagerAgent(client: client),
        'duplicate',
      );
      expect(silence.silentByChoice, isTrue);
      expect(server.requests, hasLength(1));

      final capped = await host.run(
        ChannelManagerAgent(client: client, maxSteps: 1),
        'list',
      );
      expect(capped.steps, 1);
      expect(server.requests, hasLength(2));
      expect(host.sent, isEmpty);
    },
  );
}
