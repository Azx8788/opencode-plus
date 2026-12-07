import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/domain/agent_endpoint.dart';
import 'package:opencode_mobile/domain/models.dart';
import 'package:opencode_mobile/paseo/gateway.dart';
import 'package:opencode_mobile/paseo/transport.dart';

const _directory = '/root/projects/fixture';
const _first = 'site/model-one';
const _second = 'site/model-two';
const _notOffered = 'claude-built-in';

class _Socket implements PaseoSocket {
  final frames = StreamController<Object?>();
  final requests = <Map<String, dynamic>>[];
  int seq = 0;

  @override
  Stream<Object?> get messages => frames.stream;
  @override
  int? get closeCode => null;
  @override
  Future<void> close() => frames.close();

  void frame(String type, Map<String, Object?> payload) => frames.add(
    jsonEncode({
      'type': 'session',
      'message': {'type': type, 'payload': payload},
    }),
  );

  void stream(Map<String, Object?> event) => frame('agent_stream', {
    'agentId': 'agent-fixture',
    'epoch': 'fixture-epoch',
    'seq': ++seq,
    'event': {'provider': 'claude', ...event},
  });

  @override
  void send(String message) {
    final packet = jsonDecode(message) as Map<String, dynamic>;
    if (packet['type'] == 'hello') {
      frame('status', {'status': 'server_info', 'version': '0.11.2'});
      return;
    }
    if (packet['type'] != 'session') return;
    final request = packet['message'] as Map<String, dynamic>;
    requests.add(request);
    final id = request['requestId'];
    switch (request['type']) {
      case 'get_providers_snapshot_request':
        frame('get_providers_snapshot_response', {
          'requestId': id,
          'entries': [
            {
              'provider': 'claude',
              'enabled': true,
              'status': 'ready',
              'models': [
                {'id': _notOffered},
              ],
            },
          ],
        });
      case 'create_agent_request':
        frame('create_agent_response', {
          'requestId': id,
          'agent': {
            'id': 'agent-fixture',
            'cwd': _directory,
            'provider': 'claude',
            'model': request['config']['model'],
            'status': 'idle',
            'activeTurn': null,
          },
        });
      case 'set_agent_model_request':
      case 'send_agent_message_request':
        frame(
          (request['type'] as String).replaceFirst('_request', '_response'),
          {'requestId': id, 'accepted': true},
        );
      default:
        throw StateError('Unexpected test request type');
    }
  }
}

PaseoGateway _gateway(_Socket socket, {bool native = false}) => PaseoGateway(
  transport: PaseoTransport(
    endpoint: 'ws://127.0.0.1:4099/ws',
    password: '',
    socketFactory: (_, _) async => socket,
  ),
  directory: _directory,
  claudeModels: native
      ? null
      : () async => ClaudeEndpointModels(
          ids: [_first, _second],
          defaultModel: _first,
          providerName: 'Active site',
        ),
);

void main() {
  test(
    'phone model picker uses the active provider, not the daemon defaults',
    () async {
      final gateway = _gateway(_Socket());
      addTearDown(gateway.close);
      final response = await gateway.providers();
      expect(response.providers.single.modelIDs, [_first, _second]);
      expect(response.providers.single.name, 'Active site');
      expect(response.defaultModelID, _first);
    },
  );

  test('normal Claude sign-in still gets the daemon catalog', () async {
    final gateway = _gateway(_Socket(), native: true);
    addTearDown(gateway.close);
    expect((await gateway.providers()).providers.single.modelIDs, [
      _notOffered,
    ]);
  });

  test(
    'an allowed choice reaches create and switch, a foreign model does not',
    () async {
      final socket = _Socket();
      final gateway = _gateway(socket);
      addTearDown(gateway.close);
      final chosen = ModelRef(providerID: 'claude', modelID: _second);
      final draft = await gateway.createSelectedSession(
        SessionSelection(model: chosen),
      );
      await gateway.promptAsync(draft.id, text: 'fixture');
      final create = socket.requests.singleWhere(
        (m) => m['type'] == 'create_agent_request',
      );
      expect(create['config']['model'], _second);
      await gateway.setSessionModel(
        draft.id,
        ModelRef(providerID: 'claude', modelID: _first),
        '',
      );
      await expectLater(
        gateway.setSessionModel(
          draft.id,
          ModelRef(providerID: 'claude', modelID: _notOffered),
          '',
        ),
        throwsA(isA<PaseoFailure>()),
      );
      final switchRequest = socket.requests.singleWhere(
        (m) => m['type'] == 'set_agent_model_request',
      );
      expect(switchRequest['modelId'], _first);
    },
  );

  test(
    'adjacent tiny reply chunks coalesce, with the last chunk before turn completion',
    () async {
      final socket = _Socket();
      final gateway = _gateway(socket);
      addTearDown(gateway.close);
      final draft = await gateway.createSelectedSession(
        SessionSelection(
          model: ModelRef(providerID: 'claude', modelID: _first),
        ),
      );
      await gateway.promptAsync(draft.id, text: 'fixture');
      final events = <EventEnvelope>[];
      final arrived = Completer<void>();
      final channel = gateway.openEventChannel(
        onStatus: (_) {},
        onEvent: (event) {
          events.add(event);
          if (event.type == 'session.idle' && !arrived.isCompleted) {
            arrived.complete();
          }
        },
      );
      addTearDown(channel.dispose);

      for (var i = 0; i < 51; i++) {
        socket.stream({
          'type': 'timeline',
          'item': {
            'type': 'assistant_message',
            'messageId': 'message',
            'text': '$i;',
          },
        });
      }
      socket.stream({'type': 'turn_completed'});
      await arrived.future.timeout(const Duration(seconds: 4));
      final deltas = events
          .where((event) => event.type == 'message.part.delta')
          .toList();
      expect(deltas.length, lessThan(10));
      expect(
        deltas.map((event) => event.properties['delta']).join(),
        List.generate(50, (i) => '${i + 1};').join(),
      );
      expect(
        events.indexOf(deltas.last),
        lessThan(events.indexWhere((event) => event.type == 'session.idle')),
      );
    },
  );
}
