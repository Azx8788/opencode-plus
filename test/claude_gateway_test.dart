import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/domain/claude_gateway.dart';
import 'package:opencode_mobile/domain/custom_provider.dart';

void main() {
  group('address derivation', () {
    const cases = <String, List<String>>{
      'https://x.com/v1': ['https://x.com'],
      'https://x.com/api/v1': ['https://x.com/api', 'https://x.com'],
      'https://x.com/api/v1/': ['https://x.com/api', 'https://x.com'],
      'https://x.com/v1/chat/completions/': ['https://x.com'],
      'https://x.com/v1/responses': ['https://x.com'],
      'https://x.com/v1/messages': ['https://x.com'],
      'https://x.com/paas/v4': [
        'https://x.com/paas/v4',
        'https://x.com/paas',
        'https://x.com',
      ],
      'https://x.com:8443/api/v1': [
        'https://x.com:8443/api',
        'https://x.com:8443',
      ],
      'x.com/api/v1': ['https://x.com/api', 'https://x.com'],
    };
    for (final entry in cases.entries) {
      test(entry.key, () {
        expect(ClaudeGatewayAddresses.candidates(entry.key), entry.value);
        expect(ClaudeGatewayAddresses.derived(entry.key), entry.value.first);
      });
    }

    test('official platform preset is small, exact-host and first', () {
      expect(ClaudeGatewayAddresses.candidates('https://api.deepseek.com/v1'), [
        'https://api.deepseek.com/anthropic',
        'https://api.deepseek.com',
      ]);
      expect(
        ClaudeGatewayAddresses.candidates(
          'https://api.deepseek.com.evil.test/v1',
        ),
        ['https://api.deepseek.com.evil.test'],
      );
    });

    test('rejects credentials, query and fragment', () {
      for (final value in [
        'https://user:pass@x.com/v1',
        'https://x.com/v1?key=secret',
        'https://x.com/v1#secret',
      ]) {
        expect(
          () => ClaudeGatewayAddresses.candidates(value),
          throwsFormatException,
        );
      }
    });
  });

  group('explicit probe', () {
    for (final protocol in [
      ProviderProtocol.chatCompletions,
      ProviderProtocol.responses,
    ]) {
      test(
        'test sends ${protocol.name} to the unchanged OpenAI root',
        () async {
          final responses = protocol == ProviderProtocol.responses;
          final result = await ClaudeGatewayProbe.run(
            'https://x.com/relay/v1',
            apiKey: 'fixture-key',
            model: 'site/model',
            openAiProtocol: protocol,
            providerHeaders: const {'X-Route': 'fixture'},
            post: (url, headers, body, _) async {
              expect(url.path, '/relay/v1${protocol.chatPath}');
              expect(headers['authorization'], 'Bearer fixture-key');
              expect(headers['X-Route'], 'fixture');
              expect(headers['anthropic-version'], isNull);
              final payload = jsonDecode(body) as Map;
              expect(payload['model'], 'site/model');
              expect(payload[responses ? 'input' : 'messages'], isNotNull);
              expect(payload['stream'], false);
              return ClaudeGatewayResponse(
                statusCode: 200,
                body: responses ? '{"output":[]}' : '{"choices":[]}',
              );
            },
          );
          expect(result.success, isTrue);
          expect(result.translated, isTrue);
          expect(result.modelDiscovery, isFalse);
        },
      );
    }

    test(
      'an HTTP 200 HTML page is not proof of native Anthropic support',
      () async {
        final result = await ClaudeGatewayProbe.run(
          'https://x.com/v1',
          apiKey: 'fixture-key',
          model: 'fixture-model',
          post: (_, _, _, _) async => const ClaudeGatewayResponse(
            statusCode: 200,
            body: '<html>Welcome</html>',
          ),
        );
        expect(result.success, isFalse);
      },
    );

    test('fake server proves 404 -> 401 -> 200 and request shape', () async {
      final requests = <Map<String, Object?>>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        requests.add({
          'path': request.uri.path,
          'auth': request.headers.value('authorization') != null
              ? 'bearer'
              : 'x-api-key',
          'version': request.headers.value('anthropic-version'),
          'body': body.isEmpty ? null : jsonDecode(body),
        });
        if (request.uri.path.endsWith('/v1/models')) {
          request.response.headers.contentType = ContentType.json;
          request.response.write('{"data":[{"id":"claude-sonnet-4-6"}]}');
        } else {
          final count = requests
              .where(
                (item) => (item['path'] as String).endsWith('/v1/messages'),
              )
              .length;
          request.response.statusCode = count == 1
              ? 404
              : count == 2
              ? 401
              : 200;
          request.response.write('{"id":"msg_test","content":[]}');
        }
        await request.response.close();
      });

      final base = 'http://${server.address.host}:${server.port}/api/v1';
      final result = await ClaudeGatewayProbe.run(
        base,
        apiKey: 'sk-secret',
        model: 'site-real-model',
      );
      expect(
        result.success,
        isTrue,
        reason: result.attempts
            .map(
              (item) =>
                  '${item.baseUrl} ${item.auth.name}: ${item.statusCode} ${item.summary}',
            )
            .join('\n'),
      );
      expect(result.baseUrl, 'http://${server.address.host}:${server.port}');
      expect(result.auth, ClaudeGatewayAuth.apiKey);
      expect(result.modelDiscovery, isTrue);
      expect(result.attempts.map((item) => item.statusCode), [404, 401, 200]);
      final messages = requests
          .where((item) => (item['path'] as String).endsWith('/v1/messages'))
          .toList();
      expect(messages.map((item) => item['path']), [
        '/api/v1/messages',
        '/v1/messages',
        '/v1/messages',
      ]);
      expect(messages.map((item) => item['auth']), [
        'bearer',
        'bearer',
        'x-api-key',
      ]);
      expect(messages.every((item) => item['version'] == '2023-06-01'), isTrue);
      final body = messages.last['body'] as Map<String, Object?>;
      expect(body['model'], 'site-real-model');
      expect(body['max_tokens'], 1);
      expect(body['stream'], false);
    });

    test('OpenAI model lists keep discovery off', () async {
      final result = await ClaudeGatewayProbe.run(
        'https://x.com/api/v1',
        apiKey: 'sk-secret',
        model: 'gpt-5',
        post: (_, _, _, _) async => const ClaudeGatewayResponse(
          statusCode: 200,
          body: '{"content":[]}',
        ),
        get: (_, _, _) async => const ClaudeGatewayResponse(
          statusCode: 200,
          body: '{"object":"list","data":[{"id":"gpt-5"}]}',
        ),
      );
      expect(result.success, isTrue);
      expect(result.modelDiscovery, isFalse);
    });

    test('OpenAI object lists stay off even with Claude aliases', () {
      expect(
        ClaudeGatewayProbe.isAnthropicModelDiscovery(
          '{"object":"list","data":[{"id":"claude-sonnet-4-6"}]}',
        ),
        isFalse,
      );
      expect(
        ClaudeGatewayProbe.isAnthropicModelDiscovery(
          '{"data":[{"id":"anthropic/claude-sonnet-4-6"}]}',
        ),
        isTrue,
      );
    });

    test('all failures are listed and the key is redacted', () async {
      final result = await ClaudeGatewayProbe.run(
        'https://x.com/api/v1',
        apiKey: 'sk-secret',
        model: 'model',
        post: (_, headers, _, _) async => ClaudeGatewayResponse(
          statusCode: 401,
          body: 'refused ${headers['authorization']}',
        ),
      );
      expect(result.success, isFalse);
      expect(result.noAnthropicEntrance, isFalse);
      expect(result.attempts, hasLength(4));
      expect(
        result.attempts.every((item) => !item.summary.contains('sk-secret')),
        isTrue,
      );
      expect(result.attempts.first.summary, contains('[redacted]'));
    });

    test('only 404 candidates report no Anthropic entrance', () async {
      final result = await ClaudeGatewayProbe.run(
        'https://x.com/api/v1',
        apiKey: 'sk-secret',
        model: 'model',
        post: (_, _, _, _) async =>
            const ClaudeGatewayResponse(statusCode: 404, body: 'not found'),
      );
      expect(result.noAnthropicEntrance, isTrue);
      expect(result.attempts, hasLength(2));
    });
  });
}
