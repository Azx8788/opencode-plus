import '../domain/models.dart';
import 'server_gateway.dart';

/// V2's newest raw pages can consist entirely of staged-away rows. Skip
/// through those pages to the visible boundary without inventing a cursor.
/// Retain the raw boundary page so clear can rehydrate the complete transcript.
Future<ServerPage<MessageWithParts>> readHistoryAtStagedBoundary(
  ServerGateway api,
  String sessionID, {
  String? boundary,
  String? cursor,
  required bool Function() isCurrent,
}) async {
  final cursors = <String>{};
  while (true) {
    final page = await api.messagePage(sessionID, cursor: cursor);
    if (!isCurrent()) {
      throw const ProductException(
        'The session changed while loading history.',
      );
    }
    if (boundary == null ||
        page.items.any((message) => message.info.id.compareTo(boundary) < 0) ||
        !page.hasMore) {
      return page;
    }
    final next = page.nextCursor!;
    if (next == cursor || !cursors.add(next)) {
      throw const ProductException(
        'The history cursor expired. Reload the session.',
      );
    }
    cursor = next;
  }
}

/// Collects the first page and every older page for a complete readable
/// transcript. Cursor tokens are opaque; repeated cursors fail closed rather
/// than looping or silently exporting a partial conversation.
Future<List<MessageWithParts>> collectSessionHistoryPages({
  required ServerPage<MessageWithParts> firstPage,
  required Future<ServerPage<MessageWithParts>> Function(String? cursor)
  readPage,
  required bool Function() isCurrent,
  String? boundary,
}) async {
  final pages = <ServerPage<MessageWithParts>>[firstPage];
  final cursors = <String>{};
  var page = firstPage;

  while (true) {
    if (!isCurrent()) {
      throw const ProductException(
        'The session changed while loading history.',
      );
    }
    if (!page.hasMore) break;

    final cursor = page.nextCursor!;
    if (!cursors.add(cursor)) {
      throw const ProductException(
        'The history cursor expired. Reload the session.',
      );
    }
    page = await readPage(cursor);
    pages.add(page);
  }

  // The initial page ends at the newest message; each later page is older.
  // Restore chronological order while preferring the newest copy if two
  // pages overlap at a cursor boundary.
  final newestByID = <String, MessageWithParts>{};
  for (final page in pages) {
    for (final message in page.items) {
      if (boundary == null || message.info.id.compareTo(boundary) < 0) {
        newestByID.putIfAbsent(message.info.id, () => message);
      }
    }
  }
  final seen = <String>{};
  final messages = <MessageWithParts>[];
  for (final page in pages.reversed) {
    for (final message in page.items) {
      final id = message.info.id;
      final preferred = newestByID[id];
      if (preferred != null && seen.add(id)) messages.add(preferred);
    }
  }
  return List.unmodifiable(messages);
}
