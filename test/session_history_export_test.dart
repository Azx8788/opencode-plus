import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/domain/models.dart';
import 'package:opencode_mobile/domain/server_gateway.dart';
import 'package:opencode_mobile/domain/session_history.dart';

MessageWithParts message(String id) => MessageWithParts(
  info: MessageInfo(id: id, sessionID: 'session', role: 'assistant'),
);

void main() {
  test(
    'collects all pages in order and removes overlapping messages',
    () async {
      final pages = <String?, ServerPage<MessageWithParts>>{
        'older-1': ServerPage(items: [message('m1'), message('m2')]),
      };

      final result = await collectSessionHistoryPages(
        firstPage: ServerPage(
          items: [message('m2'), message('m3')],
          nextCursor: 'older-1',
        ),
        readPage: (cursor) async => pages[cursor]!,
        isCurrent: () => true,
      );

      expect(result.map((entry) => entry.info.id), ['m1', 'm2', 'm3']);
    },
  );

  test('honors the staged boundary across every page', () async {
    final result = await collectSessionHistoryPages(
      firstPage: ServerPage(
        items: [message('m1'), message('m3')],
        nextCursor: 'older',
      ),
      readPage: (_) async => ServerPage(items: [message('m0')]),
      isCurrent: () => true,
      boundary: 'm2',
    );

    expect(result.map((entry) => entry.info.id), ['m0', 'm1']);
  });

  test('rejects a repeated history cursor instead of truncating silently', () {
    expect(
      collectSessionHistoryPages(
        firstPage: ServerPage(items: [message('m1')], nextCursor: 'same'),
        readPage: (_) async =>
            ServerPage(items: [message('m0')], nextCursor: 'same'),
        isCurrent: () => true,
      ),
      throwsA(isA<ProductException>()),
    );
  });
}
