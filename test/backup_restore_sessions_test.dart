import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/backup/app_restore.dart';
import 'package:opencode_mobile/backup/backup_restore_controller.dart';
import 'package:opencode_mobile/builtin/project_export.dart';
import 'package:opencode_mobile/domain/models.dart' show Session;
import 'package:opencode_mobile/domain/session_import.dart';

void main() {
  late Directory root;
  late Directory staging;
  late Directory shelf;
  var unpackedCount = 0;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('restore-sessions-');
    staging = Directory('${root.path}/staging');
    shelf = Directory('${root.path}/shelf');
    unpackedCount = 0;
  });

  tearDown(() async {
    if (root.existsSync()) await root.delete(recursive: true);
  });

  /// A server-native session export, the shape `/session/:id/export` returns.
  Map<String, dynamic> exportDoc(
    String id, {
    String? parentID,
    String text = 'hi',
  }) => {
    'info': {
      'id': id,
      'projectID': 'prj_1',
      if (parentID != null) 'parentID': parentID,
      'title': 'Chat $id',
      'cost': 0,
      'tokens': {
        'input': 0,
        'output': 0,
        'reasoning': 0,
        'cache': {'read': 0, 'write': 0},
      },
      'time': {'created': 1, 'updated': 2},
      'location': {'directory': '/projects/app'},
    },
    'messages': [
      {
        'id': 'msg_1',
        'type': 'user',
        'time': {'created': 1},
        'text': text,
      },
    ],
  };

  /// An unpacked v2 archive, laid out as the native ZIP reader leaves it.
  Future<Directory> unpacked(
    List<({String name, Map<String, dynamic> document})> chats, {
    Map<String, Object?> settings = const {'oc.keep': 1},
    Map<String, String> secrets = const {},
  }) async {
    final dir = Directory('${root.path}/unpacked-${unpackedCount++}');
    await Directory('${dir.path}/chat').create(recursive: true);
    await Directory('${dir.path}/config').create(recursive: true);
    await File(
      '${dir.path}/config/settings.json',
    ).writeAsString(jsonEncode(settings));
    if (secrets.isNotEmpty) {
      await File(
        '${dir.path}/config/secrets.json',
      ).writeAsString(jsonEncode(secrets));
    }
    var messages = 0;
    for (final chat in chats) {
      await File(
        '${dir.path}/chat/${chat.name}',
      ).writeAsString(jsonEncode(chat.document));
      messages += (chat.document['messages'] as List).length;
    }
    await File('${dir.path}/manifest.json').writeAsString(
      jsonEncode({
        'format': backupArchiveFormat,
        'formatVersion': 2,
        'createdAt': DateTime.utc(2026, 11, 23, 12).toIso8601String(),
        'counts': {
          'settings': settings.length,
          'secrets': secrets.length,
          'sessions': chats.length,
          'messages': messages,
        },
      }),
    );
    return dir;
  }

  RestoreController controller(
    _FakeSource source, {
    Map<String, Object?> settings = const {'oc.keep': 1},
    Map<String, String> secrets = const {},
    bool persistSecrets = true,
    SessionImportDestination? destination,
    Future<Session> Function(
      SessionImportDocument document,
      SessionImportDestination destination,
    )?
    importSession,
    Future<void> Function()? onSessionsImported,
  }) {
    final storedSettings = <String, Object?>{...settings};
    final storedSecrets = <String, String>{...secrets};
    return RestoreController(
      platform: source,
      stagingDirectory: () async => staging,
      readSettings: () async => Map<String, Object?>.of(storedSettings),
      writeSettings: (values) async => storedSettings.addAll(values),
      readSecrets: () async => Map<String, String>.of(storedSecrets),
      writeSecrets: (values) async {
        if (persistSecrets) storedSecrets.addAll(values);
      },
      restoredChatsDirectory: () async => shelf,
      initialDestination: destination,
      importSession: importSession,
      onSessionsImported: onSessionsImported,
      now: () => DateTime(2026, 11, 23, 13),
    );
  }

  const destination = SessionImportDestination(directory: '/projects/app');

  Future<Session> successfulImport(
    SessionImportDocument document,
    SessionImportDestination destination,
  ) async => Session(
    id: document.id,
    directory: destination.directory,
    workspaceID: destination.workspaceID,
  );

  test(
    'native session exports are imported into the current project',
    () async {
      final imported = <String>[];
      var refreshed = 0;
      final source = _FakeSource(
        uri: 'content://x/b.zip',
        from: await unpacked([
          (
            name: 'a-child.json',
            document: exportDoc('ses_child', parentID: 'ses_parent'),
          ),
          (name: 'b-parent.json', document: exportDoc('ses_parent')),
        ]),
      );
      final restore = controller(
        source,
        destination: destination,
        importSession: (document, target) {
          imported.add(document.id);
          return successfulImport(document, target);
        },
        onSessionsImported: () async => refreshed++,
      );

      await restore.choose();
      await restore.restore();

      expect(restore.phase, RestorePhase.done);
      // The parent is created first, whatever order the files were read in.
      expect(imported, ['ses_parent', 'ses_child']);
      expect(restore.chatsImported, 2);
      expect(restore.chatsReadOnly, 0);
      expect(restore.restoredParts, contains(RestorePart.conversations));
      expect(refreshed, 1);
      expect(shelf.existsSync(), isFalse);
      restore.dispose();
    },
  );

  test('a server without session import keeps read-only copies', () async {
    final source = _FakeSource(
      uri: 'content://x/b.zip',
      from: await unpacked([
        (name: 'a.json', document: exportDoc('ses_1')),
        (name: 'b.json', document: exportDoc('ses_2')),
      ]),
    );
    final restore = controller(
      source,
      destination: destination,
      importSession: (document, target) async =>
          throw const SessionImportUnsupported(),
    );

    await restore.choose();
    await restore.restore();

    expect(restore.chatsImported, 0);
    expect(restore.chatsReadOnly, 2);
    // The route being absent is reported; the copy is still a success.
    expect(restore.restoreWarnings, contains('session-import-unsupported'));
    expect(restore.phase, RestorePhase.done);
    expect(restore.restored.single.chats, 2);
    final chats = await readRestoredArchive(restore.restored.single.path);
    expect(chats, hasLength(2));
    restore.dispose();
  });

  test('one failed import keeps the rest and says so', () async {
    final source = _FakeSource(
      uri: 'content://x/b.zip',
      from: await unpacked([
        (name: 'a.json', document: exportDoc('ses_1')),
        (name: 'b.json', document: exportDoc('ses_2')),
      ]),
    );
    final restore = controller(
      source,
      destination: destination,
      importSession: (document, target) async {
        if (document.id == 'ses_2') throw StateError('server refused');
        return successfulImport(document, target);
      },
    );

    await restore.choose();
    await restore.restore();

    expect(restore.chatsImported, 1);
    expect(restore.chatsReadOnly, 1);
    expect(restore.phase, RestorePhase.partial);
    expect(restore.restoreErrors.keys, contains(RestorePart.conversations));
    expect(restore.restoreWarnings, contains('session-import-failed'));
    expect(restore.restored.single.chats, 1);
    restore.dispose();
  });

  test('a file that is not a restorable export stays a transcript', () async {
    final dir = Directory('${root.path}/transcript');
    await Directory('${dir.path}/chat').create(recursive: true);
    await Directory('${dir.path}/config').create(recursive: true);
    await File('${dir.path}/config/settings.json').writeAsString('{}');
    await File('${dir.path}/chat/a.json').writeAsString(
      jsonEncode({
        'kind': 'transcript',
        'id': 'ses_1',
        'title': 'Old chat',
        'updated': 1,
        'messages': [
          {
            'id': 'm1',
            'type': 'user',
            'time': {'created': 1},
            'text': 'hi',
          },
        ],
      }),
    );
    await File('${dir.path}/manifest.json').writeAsString(
      jsonEncode({
        'format': backupArchiveFormat,
        'formatVersion': 2,
        'counts': {'settings': 0, 'secrets': 0, 'sessions': 1, 'messages': 1},
      }),
    );
    var importCalls = 0;
    final restore = controller(
      _FakeSource(uri: 'content://x/b.zip', from: dir),
      destination: destination,
      importSession: (document, target) {
        importCalls++;
        return successfulImport(document, target);
      },
    );

    await restore.choose();
    await restore.restore();

    expect(importCalls, 0);
    expect(restore.chatsImported, 0);
    expect(restore.chatsReadOnly, 1);
    expect(restore.phase, RestorePhase.done);
    restore.dispose();
  });

  test('a credential that does not persist is reported, not claimed', () async {
    final source = _FakeSource(
      uri: 'content://x/b.zip',
      from: await unpacked(const [], secrets: const {'oc.key': 'sk-new'}),
    );
    final restore = controller(
      source,
      secrets: const {'oc.key': 'sk-old'},
      // The write reports success but the value never lands: the re-read
      // check is what catches it.
      persistSecrets: false,
      destination: destination,
    );

    await restore.choose();
    restore.chooseSecretConflict('oc.key', true);
    await restore.restore();

    expect(restore.phase, RestorePhase.partial);
    expect(restore.restoreErrors.keys, contains(RestorePart.credentials));
    expect(restore.restoredParts, isNot(contains(RestorePart.credentials)));
    expect(restore.restoredParts, contains(RestorePart.settings));
    restore.dispose();
  });

  test('a failed session refresh is a warning, not a failed restore', () async {
    final source = _FakeSource(
      uri: 'content://x/b.zip',
      from: await unpacked([(name: 'a.json', document: exportDoc('ses_1'))]),
    );
    final restore = controller(
      source,
      destination: destination,
      importSession: successfulImport,
      onSessionsImported: () async => throw StateError('list unavailable'),
    );

    await restore.choose();
    await restore.restore();

    expect(restore.phase, RestorePhase.done);
    expect(restore.chatsImported, 1);
    expect(restore.restoreWarnings, contains('session-list-refresh-failed'));
    restore.dispose();
  });
}

/// Stands in for the native half: "unpacks" a prepared folder.
class _FakeSource implements ProjectImportPlatform {
  _FakeSource({required this.uri, required this.from});

  final String? uri;
  final Directory from;

  @override
  Future<String?> pickSource() async => uri;

  @override
  Future<ProjectExportResult> extract({
    required String uri,
    required String directory,
    required void Function(int bytesDone) onProgress,
  }) async {
    final target = Directory(directory);
    await target.create(recursive: true);
    var bytes = 0;
    for (final entity in from.listSync(recursive: true)) {
      if (entity is! File) continue;
      final relative = entity.path.substring(from.path.length + 1);
      final copy = File('${target.path}/$relative');
      await copy.parent.create(recursive: true);
      await entity.copy(copy.path);
      bytes += await copy.length();
      onProgress(bytes);
    }
    return ProjectExportResult.done(bytes: bytes, files: 3);
  }

  @override
  Future<void> cancel() async {}
}
