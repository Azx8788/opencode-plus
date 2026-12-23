import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/api2/client.dart';
import 'package:opencode_mobile/api2/dialect.dart';
import 'package:opencode_mobile/api2/gateway_mappers.dart';
import 'package:opencode_mobile/api2/models.dart';
import 'package:opencode_mobile/api2/transport.dart';
import 'package:opencode_mobile/domain/models.dart';

void main() {
  group('tool output sharing', () {
    test('a single text result reuses the original string', () {
      final text = 'line ' * 4096;
      final state = Api2ToolState.fromJson({
        'status': 'completed',
        'input': {},
        'content': [
          {'type': 'text', 'text': text},
        ],
      });
      expect(identical(state.textOutput, text), isTrue);
      expect(state.textOutput, text);

      final json = v1ToolStateJson(state);
      final tool = ToolState.fromJson(json);
      expect(tool.output, text);
      expect(tool.segments, hasLength(1));
      expect(identical(tool.output, tool.segments.single.text), isTrue);
    });

    test('multiple text items still join with newlines and keep files', () {
      final state = Api2ToolState.fromJson({
        'status': 'completed',
        'input': {},
        'content': [
          {'type': 'text', 'text': 'head'},
          {'type': 'file', 'uri': 'file:///a.png'},
          {'type': 'text', 'text': 'tail'},
        ],
      });
      expect(state.textOutput, 'head\ntail');
      final tool = ToolState.fromJson(v1ToolStateJson(state));
      expect(tool.output, 'head\ntail');
      expect(tool.segments.map((s) => s.text).toList(), ['head', 'tail']);
      expect(tool.segments[1].file?.url, 'file:///a.png');
      expect(tool.outputFiles, isNotEmpty);
      expect(v1ToolStateJson(state)['contentSegments'], hasLength(3));
    });

    test('empty content has no output', () {
      final state = Api2ToolState.fromJson({
        'status': 'completed',
        'input': {},
        'content': [],
      });
      expect(state.textOutput, '');
      expect(ToolState.fromJson(v1ToolStateJson(state)).output, '');
    });
  });

  group('message raw retention', () {
    Map<String, dynamic> userJson() => {
      'id': 'm1',
      'type': 'user',
      'text': 'hello',
      'time': {'created': 1},
    };

    test('normal parsing does not keep the whole decoded message', () {
      final message = Api2Message.fromJson(userJson())!;
      expect(message, isA<Api2UserMessage>());
      expect(message.type, 'user');
      expect(message.raw, isEmpty);
      expect((message as Api2UserMessage).text, 'hello');
    });

    test('backup parsing can opt in to the original map', () {
      final json = userJson();
      final message = Api2Message.fromJson(json, keepRaw: true)!;
      expect(identical(message.raw, json), isTrue);
    });
  });

  group('bounded JSON transport', () {
    test(
      'reads a declared-length body and rejects an over-limit one',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final sub = server.listen((request) async {
          if (request.uri.path.endsWith('/small')) {
            final body = utf8.encode('{"ok":true}');
            request.response.contentLength = body.length;
            request.response.add(body);
            await request.response.close();
          } else if (request.uri.path.endsWith('/chunked')) {
            request.response.write('{"chunked":true}');
            await request.response.close();
          } else {
            final body = utf8.encode('{"tooLarge":true}');
            request.response.contentLength = body.length;
            try {
              request.response.add(body);
              await request.response.close();
            } catch (_) {
              // The client cancels over-limit bodies before reading them.
            }
          }
        });
        final transport = Api2Transport(
          baseUrl: 'http://127.0.0.1:${server.port}',
          password: 'test',
        );
        addTearDown(() async {
          transport.close();
          await sub.cancel();
          await server.close(force: true);
        });
        final small = await transport.getJsonBounded('/small');
        expect((small as Map)['ok'], isTrue);
        final chunked = await transport.getJsonBounded('/chunked');
        expect((chunked as Map)['chunked'], isTrue);
        await expectLater(
          transport.getJsonBounded('/large', byteLimit: 4),
          throwsA(isA<Api2RequestError>()),
        );
      },
    );

    test(
      'messages sends limit with cursor and keeps raw only on request',
      () async {
        final queries = <Map<String, String>>[];
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final sub = server.listen((request) async {
          queries.add(request.uri.queryParameters);
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'data': [
                {
                  'id': 'm1',
                  'type': 'user',
                  'text': 'hello',
                  'time': {'created': 1},
                },
              ],
              'cursor': {'next': 'older'},
            }),
          );
          await request.response.close();
        });
        final client = Api2Client.connect(
          baseUrl: 'http://127.0.0.1:${server.port}',
          password: 'test',
        );
        client.transport.settleDialect(Api2Dialect.stable);
        addTearDown(() async {
          client.close();
          await sub.cancel();
          await server.close(force: true);
        });
        final page = await client.messages(
          's',
          cursor: 'cursor-1',
          limit: 50,
          order: 'desc',
        );
        expect(queries.single['cursor'], 'cursor-1');
        expect(queries.single['limit'], '50');
        expect(queries.single['order'], 'desc');
        expect(page.data.single.raw, isEmpty);
        final rawPage = await client.messages(
          's',
          cursor: 'cursor-1',
          limit: 50,
          order: 'desc',
          keepRaw: true,
        );
        expect(rawPage.data.single.raw['id'], 'm1');
      },
    );
  });
}
