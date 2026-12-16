// A backup a person takes on purpose (backup-export, 2026-11-23): settings,
// credentials and the conversations of the last N days, in one zip, written
// through the same Storage Access Framework path the project export uses.
//
// Why a window instead of everything: a conversation archive grows without
// bound, and a backup people actually take is one small enough to mail to
// themselves once a month. The window is the only thing that makes the size
// predictable before the file is written.
//
// This file is the part that decides what goes in and what the archive looks
// like; it touches no platform API, so the rules are unit-tested without a
// phone. The controller next to it does the reading and the writing.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../builtin/project_export.dart' show ProjectExportEntry;
import 'backup_server_files.dart';

/// Must match the native importer's uncompressed ZIP limit.
const maxBackupBytes = 512 * 1024 * 1024;

/// What a backup carries, and how far back.
class BackupOptions {
  const BackupOptions({
    this.days = 30,
    this.includeSecrets = true,
    this.includeChat = true,
    this.textOnly = false,
    this.customStart,
    this.customEnd,
    this.includeSessionIDs = const {},
    this.excludeSessionIDs = const {},
  });

  /// The windows the page offers, in days; 0 means every conversation.
  static const dayChoices = <int>[7, 30, 90, 0];

  /// How many days of conversation to keep; 0 keeps all of them.
  final int days;

  /// Credentials: bot tokens, provider keys, saved sign-ins. Plain text in
  /// the archive, because the point is to still have them after the phone is
  /// gone — the page and the archive both say so.
  final bool includeSecrets;

  /// Conversations at all.
  final bool includeChat;

  /// Keep only what was said: tool calls, their outputs and attachments are
  /// dropped. Roughly an order of magnitude smaller on agent-heavy sessions.
  final bool textOnly;

  /// Inclusive local calendar-day bounds when a custom window is selected.
  final DateTime? customStart;
  final DateTime? customEnd;

  /// Sessions included even when they fall outside the selected window.
  final Set<String> includeSessionIDs;

  /// Sessions excluded even when they fall inside the selected window.
  final Set<String> excludeSessionIDs;

  /// The oldest moment inside the window; null when every conversation is in.
  DateTime? cutoff(DateTime now) =>
      customStart != null || customEnd != null || days <= 0
      ? null
      : now.subtract(Duration(days: days));

  BackupOptions copyWith({
    int? days,
    bool? includeSecrets,
    bool? includeChat,
    bool? textOnly,
    DateTime? customStart,
    DateTime? customEnd,
    Set<String>? includeSessionIDs,
    Set<String>? excludeSessionIDs,
    bool clearCustomRange = false,
  }) => BackupOptions(
    days: days ?? this.days,
    includeSecrets: includeSecrets ?? this.includeSecrets,
    includeChat: includeChat ?? this.includeChat,
    textOnly: textOnly ?? this.textOnly,
    customStart: clearCustomRange ? null : customStart ?? this.customStart,
    customEnd: clearCustomRange ? null : customEnd ?? this.customEnd,
    includeSessionIDs: includeSessionIDs ?? this.includeSessionIDs,
    excludeSessionIDs: excludeSessionIDs ?? this.excludeSessionIDs,
  );

  Map<String, Object?> toJson() => {
    'days': days,
    'secrets': includeSecrets,
    'chat': includeChat,
    'textOnly': textOnly,
    if (customStart != null) 'customStart': customStart!.toIso8601String(),
    if (customEnd != null) 'customEnd': customEnd!.toIso8601String(),
    'includeSessions': includeSessionIDs.toList()..sort(),
    'excludeSessions': excludeSessionIDs.toList()..sort(),
  };
}

class BackupChatSummary {
  const BackupChatSummary({
    required this.id,
    this.title,
    this.created,
    this.updated,
  });

  final String id;
  final String? title;
  final int? created;
  final int? updated;

  int? get activity => updated ?? created;
}

/// One conversation on its way into the archive. [messages] are the server's
/// own JSON, already trimmed when the person asked for text only.
class BackupChat {
  const BackupChat({
    required this.id,
    required this.messages,
    this.title,
    this.updated,
    this.transferJson,
  });

  final String id;
  final String? title;

  /// Epoch millis of the last activity, when the server reported one.
  final int? updated;
  final List<Map<String, dynamic>> messages;

  /// Exact server-generated `/session/:id/export` document, when available.
  final Uint8List? transferJson;
}

/// What one archive holds, once it is written.
class BackupBundle {
  const BackupBundle({
    required this.entries,
    required this.sessions,
    required this.messages,
    required this.settings,
    required this.secrets,
    this.serverFiles = 0,
  });

  final List<ProjectExportEntry> entries;
  final int sessions;
  final int messages;
  final int settings;
  final int secrets;

  /// Provider configurations, auth files and provider key files.
  final int serverFiles;

  int get bytes => entries.fold(0, (sum, entry) => sum + entry.bytes);

  bool get isEmpty =>
      settings == 0 && secrets == 0 && sessions == 0 && serverFiles == 0;
}

/// Whether a conversation falls inside the window. A session started before
/// the window but used inside it belongs in the archive: its recent messages
/// are the reason the person still cares about it.
bool chatInWindow(BackupChat chat, DateTime? cutoff) {
  if (cutoff == null) return true;
  final moments = [chat.updated];
  for (final message in chat.messages) {
    final time = message['time'];
    if (time is Map) {
      final created = time['created'];
      if (created is num) moments.add(created.toInt());
    }
  }
  var known = false;
  for (final moment in moments) {
    if (moment == null) continue;
    known = true;
    if (!DateTime.fromMillisecondsSinceEpoch(moment).isBefore(cutoff)) {
      return true;
    }
  }
  // Nothing says when it happened: keeping it costs a file, dropping it
  // loses a conversation nobody can get back.
  return !known;
}

bool sessionSelectedInWindow(
  BackupChatSummary session,
  BackupOptions options,
  DateTime now,
) {
  if (options.excludeSessionIDs.contains(session.id)) return false;
  if (options.includeSessionIDs.contains(session.id)) return true;

  final timestamp = session.activity;
  if (timestamp == null) return true;
  final activity = DateTime.fromMillisecondsSinceEpoch(timestamp);
  if (options.customStart != null) {
    final start = DateTime(
      options.customStart!.year,
      options.customStart!.month,
      options.customStart!.day,
    );
    if (activity.isBefore(start)) return false;
  } else if (options.customEnd == null) {
    final cutoff = options.cutoff(now);
    if (cutoff != null && activity.isBefore(cutoff)) return false;
  }
  if (options.customEnd != null) {
    final endExclusive = DateTime(
      options.customEnd!.year,
      options.customEnd!.month,
      options.customEnd!.day + 1,
    );
    if (!activity.isBefore(endExclusive)) return false;
  }
  return true;
}

/// One message with everything but its words removed: tool calls, their
/// output, file parts and snapshots. Text parts keep their order, so the
/// transcript still reads like the conversation did.
Map<String, dynamic> textOnlyMessage(Map<String, dynamic> raw) {
  final message = Map<String, dynamic>.from(raw);
  message.remove('files');
  message.remove('snapshot');
  message.remove('patch');
  for (final field in ['content', 'parts']) {
    final items = message[field];
    if (items is List) {
      message[field] = [
        for (final part in items)
          if (part is Map && part['type'] == 'text') part,
      ];
    }
  }
  return message;
}

/// "opencode-plus-backup-2026-11-23-30d.zip". The window is in the name so
/// two backups of the same day cannot be mistaken for each other, and the
/// file says what it is before it is opened.
String suggestedBackupName(DateTime now, BackupOptions options) {
  String two(int n) => n.toString().padLeft(2, '0');
  final day = '${now.year}-${two(now.month)}-${two(now.day)}';
  final window = options.days <= 0 ? 'all' : '${options.days}d';
  final secrets = options.includeSecrets ? '-private' : '';
  return 'opencode-plus-backup-$day-$window$secrets.zip';
}

/// A file name a person can read, from a conversation title: no separators,
/// no quotes, no run of spaces, and short enough to leave the date and the id
/// visible in a file list.
///
/// The conversation id comes from the server, so it is not trusted either:
/// the whole label is filtered to letters, digits, `.`, `_` and `-` at the
/// end, and a label that would still name a directory (`..`) becomes a plain
/// word. Without that, an id like `../../../../shared_prefs/x` wrote the
/// server's own text outside the backup's staging directory.
String chatFileLabel(String? title, String id) {
  final cleaned = (title ?? '')
      .replaceAll(RegExp(r'[/\\:*?"<>|\s]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final short = cleaned.length > 40 ? cleaned.substring(0, 40) : cleaned;
  final safeID = id.replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '-');
  return plainFileLabel(short.isEmpty ? safeID : '$short-$safeID');
}

/// [value] as one path segment: letters, digits, `.`, `_` and `-` only, no
/// leading or trailing dots or dashes, and never empty. Used for every name
/// that comes from outside this app (a server's conversation id).
String plainFileLabel(String value, {int limit = 120}) {
  final filtered = value
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^[.-]+|[.-]+$'), '');
  final capped = filtered.length > limit
      ? filtered.substring(0, limit)
      : filtered;
  return capped.isEmpty ? 'chat' : capped;
}

/// Writes the archive's files under [staging] and returns them as export
/// entries. The caller hands the entries to the native half, which streams
/// them into the zip the person chose.
Future<BackupBundle> writeBackup({
  required Directory staging,
  required BackupOptions options,
  required Map<String, Object?> settings,
  required Map<String, String> secrets,
  required List<BackupChat> chats,
  required DateTime now,
  List<ServerFile> serverFiles = const [],
  String? appVersion,
  String? server,
}) async {
  final config = Directory('${staging.path}/config');
  final chatDir = Directory('${staging.path}/chat');
  await config.create(recursive: true);
  await chatDir.create(recursive: true);

  final entries = <ProjectExportEntry>[];

  Future<void> put(String name, File file) async {
    final length = await file.length();
    entries.add(
      ProjectExportEntry(name: name, source: file.path, bytes: length),
    );
  }

  final settingsFile = File('${config.path}/settings.json');
  await settingsFile.writeAsString(
    const JsonEncoder.withIndent('  ').convert(_sorted(settings)),
  );
  await put('config/settings.json', settingsFile);

  if (options.includeSecrets) {
    final secretsFile = File('${config.path}/secrets.json');
    await secretsFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(_sorted(secrets)),
    );
    await put('config/secrets.json', secretsFile);
    if (serverFiles.isNotEmpty) {
      final serverFile = File('${config.path}/server-files.json');
      await serverFile.writeAsString(encodeServerFiles(serverFiles));
      await put('config/server-files.json', serverFile);
    }
  }

  var messageCount = 0;
  if (options.includeChat) {
    for (final chat in chats) {
      final messages = [
        for (final message in chat.messages)
          options.textOnly ? textOnlyMessage(message) : message,
      ];
      messageCount += messages.length;
      final stamp = DateTime.fromMillisecondsSinceEpoch(
        chat.updated ?? now.millisecondsSinceEpoch,
      );
      String two(int n) => n.toString().padLeft(2, '0');
      final day = '${stamp.year}-${two(stamp.month)}-${two(stamp.day)}';
      final file = File(
        '${chatDir.path}/$day-${chatFileLabel(chat.title, chat.id)}.json',
      );
      // The name is built from server text; the write must stay inside the
      // staging directory even if that ever regresses.
      if (!file.absolute.path.startsWith('${chatDir.absolute.path}/')) {
        throw StateError('A conversation name left the backup directory');
      }
      final transfer = chat.transferJson;
      if (transfer != null) {
        await file.writeAsBytes(
          options.textOnly ? _trimTransfer(transfer) : transfer,
        );
      } else {
        await file.writeAsString(
          const JsonEncoder.withIndent('  ').convert({
            'kind': 'transcript',
            'id': chat.id,
            'title': chat.title,
            'updated': chat.updated,
            'messages': messages,
          }),
        );
      }
      await put('chat/${file.uri.pathSegments.last}', file);
    }
  }

  final manifest = File('${staging.path}/manifest.json');
  await manifest.writeAsString(
    const JsonEncoder.withIndent('  ').convert({
      'format': 'opencode-plus-backup',
      'formatVersion': 2,
      'createdAt': now.toUtc().toIso8601String(),
      'app': ?appVersion,
      'server': ?server,
      'selection': options.toJson(),
      'counts': {
        'settings': settings.length,
        'secrets': options.includeSecrets ? secrets.length : 0,
        'sessions': options.includeChat ? chats.length : 0,
        'messages': messageCount,
        'serverFiles': options.includeSecrets ? serverFiles.length : 0,
      },
    }),
  );
  await put('manifest.json', manifest);

  final readme = File('${staging.path}/README.txt');
  await readme.writeAsString(
    _readme(
      options: options,
      chats: chats,
      messageCount: messageCount,
      serverFiles: serverFiles,
      now: now,
    ),
  );
  await put('README.txt', readme);

  entries.sort((a, b) => a.name.compareTo(b.name));
  return BackupBundle(
    entries: entries,
    sessions: options.includeChat ? chats.length : 0,
    messages: messageCount,
    settings: settings.length,
    secrets: options.includeSecrets ? secrets.length : 0,
    serverFiles: options.includeSecrets ? serverFiles.length : 0,
  );
}

Uint8List _trimTransfer(Uint8List bytes) {
  final decoded = jsonDecode(utf8.decode(bytes));
  if (decoded is! Map) throw const FormatException('invalid session export');
  final envelope = Map<String, dynamic>.from(decoded);
  final data = envelope['data'];
  final document = data is Map ? Map<String, dynamic>.from(data) : envelope;
  final rawMessages = document['messages'];
  if (rawMessages is! List) {
    throw const FormatException('session export has no messages');
  }
  document['messages'] = [
    for (final message in rawMessages)
      if (message is Map) textOnlyMessage(Map<String, dynamic>.from(message)),
  ];
  if (data is Map) envelope['data'] = document;
  return Uint8List.fromList(utf8.encode(const JsonEncoder().convert(envelope)));
}

String _readme({
  required BackupOptions options,
  required List<BackupChat> chats,
  required int messageCount,
  required List<ServerFile> serverFiles,
  required DateTime now,
}) {
  final window = options.days <= 0
      ? 'every conversation'
      : 'conversations with activity in the last ${options.days} days';
  final buffer = StringBuffer()
    ..writeln('OpenCode Plus backup')
    ..writeln('Taken: ${now.toIso8601String()}')
    ..writeln()
    ..writeln('Contents')
    ..writeln(
      '  manifest.json          what this archive holds and how it was made',
    )
    ..writeln('  config/settings.json   the app settings')
    ..writeln(
      options.includeSecrets
          ? '  config/secrets.json    credentials, in plain text'
          : '  (credentials were left out of this archive)',
    )
    ..writeln('  chat/                  $window')
    ..writeln(
      '                         ${chats.length} conversations, $messageCount messages',
    )
    ..writeln();
  if (options.includeSecrets) {
    buffer
      ..writeln(
        'This archive holds credentials in plain text: anyone who opens it',
      )
      ..writeln(
        'can use them. Keep it somewhere you would keep a password, and do',
      )
      ..writeln('not send it through a chat app.');
    if (serverFiles.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(
          'It also holds the server’s provider configuration and the API key',
        )
        ..writeln(
          'files it points at, including keys for providers you added yourself.',
        );
    }
    buffer.writeln();
  }
  buffer
    ..writeln('Restoring')
    ..writeln(
      '  In the app, open Settings > This app > Backup and restore, then',
    )
    ..writeln(
      '  choose this file. Settings and credentials are restored individually;',
    )
    ..writeln(
      '  conversations return to the current project when the server supports',
    )
    ..writeln('  import. Otherwise, a read-only copy is kept in the app.')
    ..writeln()
    ..writeln('Text only: ${options.textOnly ? 'yes' : 'no'}');
  return buffer.toString();
}

/// Keys in a stable order, so two backups of the same settings differ only
/// where the settings do.
Map<String, Object?> _sorted(Map<String, Object?> values) {
  final keys = values.keys.toList()..sort();
  return {for (final key in keys) key: values[key]};
}
