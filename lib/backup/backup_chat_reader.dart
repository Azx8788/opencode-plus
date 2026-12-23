// Reads session inventory for the selector, then exports the server's native
// session-transfer document wherever the connected server supports it.
import 'dart:typed_data';

import '../api2/client.dart';
import '../api2/gateway.dart';
import '../api2/models.dart';
import '../domain/server_gateway/interfaces.dart';
import '../domain/session_export.dart';
import '../domain/session_import.dart';
import 'app_backup.dart';

class BackupChatCatalog {
  const BackupChatCatalog({
    this.sessions = const [],
    this.unsupported = false,
    this.truncated = false,
    this.error,
  });

  final List<BackupChatSummary> sessions;
  final bool unsupported;
  final bool truncated;
  final String? error;
}

class BackupChatRead {
  const BackupChatRead({
    this.chats = const [],
    this.skipped = 0,
    this.transcriptOnly = 0,
    this.unsupported = false,
    this.error,
  });

  final List<BackupChat> chats;
  final int skipped;
  final int transcriptOnly;
  final bool unsupported;
  final String? error;

  bool get ok => error == null;
}

typedef BackupChatProgress = void Function(int done, int total);

class BackupChatReader {
  const BackupChatReader({
    this.sessionPageSize = 100,
    this.messagePageSize = 200,
    this.maxSessions = 5000,
  });

  final int sessionPageSize;
  final int messagePageSize;
  final int maxSessions;

  Future<BackupChatCatalog> listSessions(ServerGateway? api) async {
    if (api is! Api2Gateway) {
      return const BackupChatCatalog(unsupported: true);
    }
    final sessions = <Api2Session>[];
    String? cursor;
    try {
      var hasMore = true;
      while (hasMore && sessions.length < maxSessions) {
        final page = await api.client.sessions(
          limit: sessionPageSize,
          cursor: cursor,
        );
        sessions.addAll(page.data.take(maxSessions - sessions.length));
        hasMore = page.hasNext;
        cursor = page.nextCursor;
        if (cursor == null) hasMore = false;
      }
      sessions.sort(
        (a, b) => (b.time.updated ?? b.time.created ?? 0).compareTo(
          a.time.updated ?? a.time.created ?? 0,
        ),
      );
      return BackupChatCatalog(
        sessions: [
          for (final session in sessions)
            BackupChatSummary(
              id: session.id,
              title: session.title,
              created: session.time.created,
              updated: session.time.updated,
            ),
        ],
        truncated: hasMore,
      );
    } on Object catch (error) {
      return BackupChatCatalog(error: '$error');
    }
  }

  Future<BackupChatRead> read(
    ServerGateway? api, {
    SessionExportGateway? exportGateway,
    required BackupOptions options,
    required DateTime now,
    BackupChatProgress? onProgress,
    bool Function()? stopped,
    List<BackupChatSummary>? inventory,
  }) async {
    if (api is! Api2Gateway) {
      return const BackupChatRead(unsupported: true);
    }
    final List<Api2Session> currentSessions;
    try {
      currentSessions = await _allSessions(api.client);
    } on Object catch (error) {
      return BackupChatRead(error: '$error');
    }
    final summaries = inventory ?? [
      for (final session in currentSessions)
        BackupChatSummary(
          id: session.id,
          title: session.title,
          created: session.time.created,
          updated: session.time.updated,
        ),
    ];
    final sessionsById = {for (final session in currentSessions) session.id: session};

    final selected = summaries
        .where((item) => sessionSelectedInWindow(item, options, now))
        .map((item) => sessionsById[item.id])
        .whereType<Api2Session>()
        .toList()
      ..sort(
        (a, b) => (b.time.updated ?? b.time.created ?? 0).compareTo(
          a.time.updated ?? a.time.created ?? 0,
        ),
      );

    final chats = <BackupChat>[];
    var skipped = 0;
    var transcriptOnly = 0;
    onProgress?.call(0, selected.length);
    for (var index = 0; index < selected.length; index++) {
      if (stopped?.call() ?? false) break;
      final session = selected[index];
      try {
        final transfer = await _transfer(exportGateway, session.id);
        if (transfer != null) {
          try {
            final document = await SessionImportDocument.read(
              Stream<List<int>>.value(transfer),
            );
            if (document.id != session.id) {
              throw const SessionImportInvalid();
            }
            chats.add(
              BackupChat(
                id: session.id,
                title: document.title ?? session.title,
                updated: document.updated ?? session.time.updated,
                messages: [
                  for (final message in document.messages)
                    Map<String, dynamic>.from(message),
                ],
                transferJson: transfer,
              ),
            );
          } on Object {
            // A server may expose an export shape this client cannot restore.
            // Keep the readable transcript instead of losing the session.
            transcriptOnly++;
            chats.add(
              BackupChat(
                id: session.id,
                title: session.title,
                updated: session.time.updated,
                messages: await _messages(api.client, session.id),
              ),
            );
          }
        } else {
          transcriptOnly++;
          chats.add(
            BackupChat(
              id: session.id,
              title: session.title,
              updated: session.time.updated,
              messages: await _messages(api.client, session.id),
            ),
          );
        }
      } on Object {
        skipped++;
      }
      onProgress?.call(index + 1, selected.length);
    }
    return BackupChatRead(
      chats: chats,
      skipped: skipped,
      transcriptOnly: transcriptOnly,
    );
  }

  Future<Uint8List?> _transfer(
    SessionExportGateway? gateway,
    String sessionID,
  ) async {
    if (gateway == null || !gateway.sessionExportSupported) return null;
    try {
      return await gateway.exportSession(sessionID, sanitize: false);
    } on SessionExportUnsupported {
      return null;
    }
  }

  Future<List<Api2Session>> _allSessions(Api2Client client) async {
    final sessions = <Api2Session>[];
    String? cursor;
    while (sessions.length < maxSessions) {
      final page = await client.sessions(limit: sessionPageSize, cursor: cursor);
      sessions.addAll(page.data.take(maxSessions - sessions.length));
      if (!page.hasNext || page.nextCursor == null) break;
      cursor = page.nextCursor;
    }
    return sessions;
  }

  Future<List<Map<String, dynamic>>> _messages(
    Api2Client client,
    String sessionID,
  ) async {
    final messages = <Map<String, dynamic>>[];
    String? cursor;
    do {
      final page = await client.messages(
        sessionID,
        limit: messagePageSize,
        cursor: cursor,
        keepRaw: true,
      );
      for (final message in page.data) {
        if (message.raw.isNotEmpty) messages.add(message.raw);
      }
      cursor = page.hasNext ? page.nextCursor : null;
    } while (cursor != null);
    messages.sort((a, b) => _createdAt(a).compareTo(_createdAt(b)));
    return messages;
  }

  static int _createdAt(Map<String, dynamic> message) {
    final time = message['time'];
    if (time is Map && time['created'] is num) {
      return (time['created'] as num).toInt();
    }
    return 0;
  }
}
