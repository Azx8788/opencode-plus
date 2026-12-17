import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/backup/app_backup.dart';
import 'package:opencode_mobile/backup/app_restore.dart';
import 'package:opencode_mobile/backup/backup_restore_controller.dart';
import 'package:opencode_mobile/backup/backup_server_files.dart';
import 'package:opencode_mobile/builtin/project_export.dart';

void main() {
  group('which files may travel in a backup', () {
    test('provider config, OpenCode auth and managed keys are allowed', () {
      for (final path in serverProviderConfigPaths) {
        expect(isServerFileAllowed(path), isTrue, reason: path);
      }
      for (final path in serverAuthPaths) {
        expect(isServerFileAllowed(path), isTrue, reason: path);
      }
      expect(
        isServerFileAllowed('.secrets/opencode-plus/custom/abc.key'),
        isTrue,
      );
      expect(
        isServerFileAllowed('.secrets/opencode-plus/my.provider/k-1.key'),
        isTrue,
      );
    });

    test('other server files stay out', () {
      for (final path in [
        'config/opencode/opencode.json',
        '../.secrets/opencode-plus/x/a.key',
        '.secrets/opencode-plus/x/a.txt',
        '/root/.secrets/opencode-plus/x/a.key',
        '.secrets/opencode-plus/x/../../a.key',
        '.ssh/id_rsa',
        'projects/app/.env',
      ]) {
        expect(isServerFileAllowed(path), isFalse, reason: path);
      }
    });
  });

  group('the archive document', () {
    test('round-trips exact bytes and sorts paths', () {
      final config = ServerFile(
        path: serverProviderConfigPaths.first,
        bytes: Uint8List.fromList(utf8.encode('{"providers":{}}')),
      );
      final key = ServerFile(
        path: '.secrets/opencode-plus/custom/a.key',
        bytes: Uint8List.fromList([0, 1, 2, 255]),
      );
      // Given out of order, to prove the reader sorts by path.
      final decoded = decodeServerFiles(encodeServerFiles([key, config]));
      expect(decoded, hasLength(2));
      expect(decoded.map((file) => file.path), [config.path, key.path]);
      expect(decoded.first.sameAs(config), isTrue);
      expect(decoded.last.sameAs(key), isTrue);
    });

    test('a path outside the allowlist makes the archive damaged', () {
      final raw = jsonEncode({
        'format': serverFilesFormat,
        'formatVersion': 1,
        'files': [
          {'path': '../x', 'base64': ''},
        ],
      });
      expect(() => decodeServerFiles(raw), throwsFormatException);
    });

    test('a duplicated path is refused', () {
      final path = '.secrets/opencode-plus/custom/a.key';
      final raw = jsonEncode({
        'format': serverFilesFormat,
        'formatVersion': 1,
        'files': [
          {'path': path, 'base64': ''},
          {'path': path, 'base64': ''},
        ],
      });
      expect(() => decodeServerFiles(raw), throwsFormatException);
    });

    test('a body that is not base64 is refused', () {
      final raw = jsonEncode({
        'format': serverFilesFormat,
        'formatVersion': 1,
        'files': [
          {'path': '.secrets/opencode-plus/custom/a.key', 'base64': '***'},
        ],
      });
      expect(() => decodeServerFiles(raw), throwsFormatException);
    });
  });

  group('backup and restore carry provider files', () {
    late Directory root;
    late Directory staging;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('provider-files-');
      staging = Directory('${root.path}/staging');
    });

    tearDown(() async {
      if (root.existsSync()) await root.delete(recursive: true);
    });

    final configPath = serverProviderConfigPaths.first;
    final keyPath = '.secrets/opencode-plus/custom/a.key';

    Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));

    Future<Directory> archiveWith(List<ServerFile> files) async {
      final dir = Directory('${root.path}/archive');
      await dir.create(recursive: true);
      await writeBackup(
        staging: dir,
        options: const BackupOptions(),
        settings: const {},
        secrets: const {},
        chats: const [],
        serverFiles: files,
        now: DateTime(2026, 11, 23, 12),
      );
      return dir;
    }

    test('writing includes them and counts them', () async {
      final bundle = await writeBackup(
        staging: staging,
        options: const BackupOptions(),
        settings: const {},
        secrets: const {},
        chats: const [],
        serverFiles: [
          ServerFile(path: configPath, bytes: bytes('{"providers":{}}')),
          ServerFile(path: keyPath, bytes: bytes('sk-custom')),
        ],
        now: DateTime(2026, 11, 23, 12),
      );
      expect(bundle.serverFiles, 2);
      expect(
        bundle.entries.map((entry) => entry.name),
        contains('config/server-files.json'),
      );
      final manifest = jsonDecode(
        File('${staging.path}/manifest.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect((manifest['counts'] as Map)['serverFiles'], 2);
    });

    test('without credentials they are left out', () async {
      final bundle = await writeBackup(
        staging: staging,
        options: const BackupOptions(includeSecrets: false),
        settings: const {},
        secrets: const {},
        chats: const [],
        serverFiles: [ServerFile(path: keyPath, bytes: bytes('sk-custom'))],
        now: DateTime(2026, 11, 23, 12),
      );
      expect(bundle.serverFiles, 0);
      expect(
        bundle.entries.map((entry) => entry.name),
        isNot(contains('config/server-files.json')),
      );
    });

    test('reading back gives the same bytes', () async {
      final archive = await readBackupArchive(
        await archiveWith([
          ServerFile(path: configPath, bytes: bytes('{"providers":{}}')),
          ServerFile(path: keyPath, bytes: bytes('sk-custom')),
        ]),
      );
      expect(archive.hasServerFiles, isTrue);
      expect(archive.serverFiles, hasLength(2));
      final key = archive.serverFiles.firstWhere(
        (file) => file.path == keyPath,
      );
      expect(utf8.decode(key.bytes), 'sk-custom');
    });

    test('a count that disagrees with the files is damaged', () async {
      final dir = await archiveWith([
        ServerFile(path: keyPath, bytes: bytes('sk-custom')),
      ]);
      final manifestFile = File('${dir.path}/manifest.json');
      final manifest =
          jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
      (manifest['counts'] as Map<String, dynamic>)['serverFiles'] = 2;
      await manifestFile.writeAsString(jsonEncode(manifest));
      await expectLater(
        readBackupArchive(dir),
        throwsA(
          isA<BackupFormatException>().having(
            (error) => error.failure,
            'failure',
            BackupReadFailure.damaged,
          ),
        ),
      );
    });

    test('new providers merge without replacing local config', () async {
      final local = ServerFile(
        path: configPath,
        bytes: bytes(
          jsonEncode({
            'providers': {
              'local': {'name': 'Local', 'models': {}},
            },
            'mcp': {
              'local-server': {'type': 'local'},
            },
          }),
        ),
      );
      final backup = ServerFile(
        path: configPath,
        bytes: bytes(
          jsonEncode({
            'providers': {
              'archive': {'name': 'Archive', 'models': {}},
            },
            'mcp': {
              'archive-server': {'type': 'remote'},
            },
          }),
        ),
      );

      expect(serverFileHasConflict(local, backup), isFalse);
      final merged = mergeServerProviderConfig(current: local, backup: backup);
      expect(merged, isNotNull);
      final config = jsonDecode(utf8.decode(merged!.bytes)) as Map;
      expect(
        (config['providers'] as Map).keys,
        containsAll(['local', 'archive']),
      );
      expect(config['mcp'], {
        'local-server': {'type': 'local'},
      });
      expect(merged.changed, isTrue);
    });

    test('does not merge backup-only top-level settings', () async {
      final local = ServerFile(
        path: configPath,
        bytes: bytes(jsonEncode({
          'providers': {
            'local': {'name': 'Local'},
          },
          'model': 'local/model',
        })),
      );
      final backup = ServerFile(
        path: configPath,
        bytes: bytes(jsonEncode({
          'providers': {
            'archive': {'name': 'Archive'},
          },
          'mcp': {
            'archive-server': {'type': 'remote'},
          },
          'model': 'archive/model',
        })),
      );

      final merged = mergeServerProviderConfig(
        current: local,
        backup: backup,
      );
      final config = jsonDecode(utf8.decode(merged!.bytes)) as Map;
      expect(config.containsKey('mcp'), isFalse);
      expect(config['model'], 'local/model');
      expect((config['providers'] as Map).keys, containsAll(['local', 'archive']));
    });

    test('only colliding provider definitions require a choice', () async {
      final local = ServerFile(
        path: configPath,
        bytes: bytes(
          jsonEncode({
            'providers': {
              'shared': {'name': 'Local'},
              'local-only': {'name': 'Local only'},
            },
          }),
        ),
      );
      final backup = ServerFile(
        path: configPath,
        bytes: bytes(
          jsonEncode({
            'providers': {
              'shared': {'name': 'Archive'},
              'archive-only': {'name': 'Archive only'},
            },
          }),
        ),
      );

      expect(serverFileHasConflict(local, backup), isTrue);
      final keepLocal = mergeServerProviderConfig(
        current: local,
        backup: backup,
      );
      final localConfig = jsonDecode(utf8.decode(keepLocal!.bytes)) as Map;
      expect((localConfig['providers'] as Map)['shared']['name'], 'Local');
      expect((localConfig['providers'] as Map).keys, contains('archive-only'));

      final useBackup = mergeServerProviderConfig(
        current: local,
        backup: backup,
        useBackupForConflicts: true,
      );
      final backupConfig = jsonDecode(utf8.decode(useBackup!.bytes)) as Map;
      expect((backupConfig['providers'] as Map)['shared']['name'], 'Archive');
      expect((backupConfig['providers'] as Map).keys, contains('local-only'));
    });

    test('supports the v1 singular provider key', () async {
      final local = ServerFile(
        path: configPath,
        bytes: bytes(jsonEncode({
          'provider': {
            'local': {'npm': '@ai-sdk/openai'},
          },
        })),
      );
      final backup = ServerFile(
        path: configPath,
        bytes: bytes(jsonEncode({
          'provider': {
            'archive': {'npm': '@ai-sdk/anthropic'},
          },
        })),
      );

      final merged = mergeServerProviderConfig(
        current: local,
        backup: backup,
      );
      expect(merged, isNotNull);
      final config = jsonDecode(utf8.decode(merged!.bytes)) as Map;
      expect((config['provider'] as Map).keys, containsAll(['local', 'archive']));
    });

    test('rejects JSONC, malformed JSON and non-map provider fields', () async {
      final cases = [
        '{providers:{}}',
        '{"providers":',
        '{"providers":[]}',
      ];
      for (final raw in cases) {
        final merge = mergeServerProviderConfig(
          current: ServerFile(path: configPath, bytes: bytes(raw)),
          backup: ServerFile(
            path: configPath,
            bytes: bytes('{"providers":{}}'),
          ),
        );
        expect(merge, isNull, reason: raw);
      }
    });

    test('semantic JSON equality ignores formatting and key order', () async {
      final local = ServerFile(
        path: configPath,
        bytes: bytes('{\n  "providers": {"a": {"name": "A"}},\n  "mcp": {}\n}'),
      );
      final backup = ServerFile(
        path: configPath,
        bytes: bytes('{"mcp":{},"providers":{"a":{"name":"A"}}}'),
      );

      final merged = mergeServerProviderConfig(
        current: local,
        backup: backup,
      );
      expect(merged, isNotNull);
      expect(merged!.changed, isFalse);
      expect(identical(merged.bytes, local.bytes), isTrue);
    });

    test('a path outside the allowlist is damaged, not imported', () async {
      final dir = Directory('${root.path}/bad');
      await Directory('${dir.path}/config').create(recursive: true);
      await File('${dir.path}/config/server-files.json').writeAsString(
        jsonEncode({
          'format': serverFilesFormat,
          'formatVersion': 1,
          'files': [
            {'path': '../.ssh/id_rsa', 'base64': ''},
          ],
        }),
      );
      await File('${dir.path}/manifest.json').writeAsString(
        jsonEncode({
          'format': backupArchiveFormat,
          'formatVersion': 2,
          'counts': {
            'settings': 0,
            'secrets': 0,
            'serverFiles': 1,
            'sessions': 0,
            'messages': 0,
          },
        }),
      );
      await expectLater(
        readBackupArchive(dir),
        throwsA(
          isA<BackupFormatException>().having(
            (error) => error.failure,
            'failure',
            BackupReadFailure.damaged,
          ),
        ),
      );
    });
  });

  group('restoring provider files', () {
    late Directory root;
    late Directory staging;
    late _FakeServerFiles gateway;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('provider-restore-');
      staging = Directory('${root.path}/staging');
      gateway = _FakeServerFiles();
    });

    tearDown(() async {
      if (root.existsSync()) await root.delete(recursive: true);
    });

    final keyPath = '.secrets/opencode-plus/custom/a.key';

    Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));

    Future<Directory> archiveWith(List<ServerFile> files) async {
      final dir = Directory('${root.path}/archive');
      await dir.create(recursive: true);
      await writeBackup(
        staging: dir,
        options: const BackupOptions(),
        settings: const {},
        secrets: const {},
        chats: const [],
        serverFiles: files,
        now: DateTime(2026, 11, 23, 12),
      );
      return dir;
    }

    RestoreController controller(
      _FakeSource source, {
      bool withServerFiles = true,
    }) => RestoreController(
      platform: source,
      stagingDirectory: () async => staging,
      readSettings: () async => {'oc.keep': 1},
      writeSettings: (_) async {},
      readSecrets: () async => const {},
      writeSecrets: (_) async {},
      restoredChatsDirectory: () async => Directory('${root.path}/shelf'),
      serverFiles: withServerFiles ? gateway : null,
      now: () => DateTime(2026, 11, 23, 13),
    );

    test('missing files are written and read back', () async {
      final source = _FakeSource(
        uri: 'content://x/b.zip',
        from: await archiveWith([
          ServerFile(
            path: '.oc-opencode2/config/opencode/opencode.json',
            bytes: bytes('{"providers":{"custom":{}}}'),
          ),
          ServerFile(path: keyPath, bytes: bytes('sk-custom')),
        ]),
      );
      final restore = controller(source);

      await restore.choose();
      expect(restore.includeSecrets, isTrue);
      expect(restore.serverFileConflicts, isEmpty);
      await restore.restore();

      expect(restore.phase, RestorePhase.done);
      expect(restore.serverFilesWritten, 2);
      expect(restore.restoredParts, contains(RestorePart.providerFiles));
      expect(utf8.decode(gateway.files[keyPath]!), 'sk-custom');
      expect(gateway.writes, 2);
      expect(gateway.writeOrder.last, serverProviderConfigPaths.first);
      restore.dispose();
    });

    test('a differing file is kept unless the backup file is chosen', () async {
      gateway.files[keyPath] = bytes('sk-old');
      final source = _FakeSource(
        uri: 'content://x/b.zip',
        from: await archiveWith([
          ServerFile(path: keyPath, bytes: bytes('sk-new')),
        ]),
      );
      final restore = controller(source);

      await restore.choose();
      expect(restore.serverFileConflicts, [keyPath]);
      // The seeded default (keep this phone's copy) counts as a resolved
      // choice, the same way settings and credential conflicts do.
      expect(restore.canRestore, isTrue);

      restore.chooseServerFileConflict(keyPath, false);
      await restore.restore();

      expect(restore.phase, RestorePhase.done);
      expect(restore.serverFilesKept, 1);
      expect(restore.serverFilesWritten, 0);
      expect(utf8.decode(gateway.files[keyPath]!), 'sk-old');
      restore.dispose();
    });

    test('choosing the backup file overwrites it', () async {
      gateway.files[keyPath] = bytes('sk-old');
      final source = _FakeSource(
        uri: 'content://x/b.zip',
        from: await archiveWith([
          ServerFile(path: keyPath, bytes: bytes('sk-new')),
        ]),
      );
      final restore = controller(source);

      await restore.choose();
      restore.chooseServerFileConflict(keyPath, true);
      await restore.restore();

      expect(restore.phase, RestorePhase.done);
      expect(restore.serverFilesWritten, 1);
      expect(utf8.decode(gateway.files[keyPath]!), 'sk-new');
      restore.dispose();
    });

    test('a missing file is added next to a conflict kept local', () async {
      final added = '.secrets/opencode-plus/other/b.key';
      gateway.files[keyPath] = bytes('sk-old');
      final source = _FakeSource(
        uri: 'content://x/b.zip',
        from: await archiveWith([
          ServerFile(path: keyPath, bytes: bytes('sk-new')),
          ServerFile(path: added, bytes: bytes('sk-added')),
        ]),
      );
      final restore = controller(source);

      await restore.choose();
      restore.chooseServerFileConflict(keyPath, false);
      await restore.restore();

      expect(restore.serverFilesKept, 1);
      expect(restore.serverFilesWritten, 1);
      expect(utf8.decode(gateway.files[keyPath]!), 'sk-old');
      expect(utf8.decode(gateway.files[added]!), 'sk-added');
      restore.dispose();
    });

    test(
      'restore merges providers instead of treating config as all or none',
      () async {
        final archivedConfig = ServerFile(
          path: serverProviderConfigPaths.first,
          bytes: bytes(
            jsonEncode({
              'providers': {
                'archive': {'name': 'Archive', 'models': {}},
              },
              'mcp': {
                'archive-server': {'type': 'remote'},
              },
            }),
          ),
        );
        gateway.files[serverProviderConfigPaths.first] = bytes(
          jsonEncode({
            'providers': {
              'local': {'name': 'Local', 'models': {}},
            },
            'mcp': {
              'local-server': {'type': 'local'},
            },
          }),
        );
        final source = _FakeSource(
          uri: 'content://x/b.zip',
          from: await archiveWith([archivedConfig]),
        );
        final restore = controller(source);

        await restore.choose();
        expect(restore.serverFileConflicts, isEmpty);
        await restore.restore();

        expect(restore.phase, RestorePhase.done);
        final saved = jsonDecode(
          utf8.decode(gateway.files[serverProviderConfigPaths.first]!),
        ) as Map;
        expect(
          (saved['providers'] as Map).keys,
          containsAll(['local', 'archive']),
        );
        expect(saved['mcp'], {
          'local-server': {'type': 'local'},
        });
        expect(restore.serverFilesWritten, 1);
        restore.dispose();
      },
    );

    test(
      'a conflicting provider can be kept while other providers merge',
      () async {
        final archivedConfig = ServerFile(
          path: serverProviderConfigPaths.first,
          bytes: bytes(
            jsonEncode({
              'providers': {
                'shared': {'name': 'Archive'},
                'archive-only': {'name': 'Archive only'},
              },
            }),
          ),
        );
        gateway.files[serverProviderConfigPaths.first] = bytes(
          jsonEncode({
            'providers': {
              'shared': {'name': 'Local'},
              'local-only': {'name': 'Local only'},
            },
          }),
        );
        final source = _FakeSource(
          uri: 'content://x/b.zip',
          from: await archiveWith([archivedConfig]),
        );
        final restore = controller(source);

        await restore.choose();
        expect(restore.serverFileConflicts, [serverProviderConfigPaths.first]);
        restore.chooseServerFileConflict(
          serverProviderConfigPaths.first,
          false,
        );
        await restore.restore();

        final saved = jsonDecode(
          utf8.decode(gateway.files[serverProviderConfigPaths.first]!),
        ) as Map;
        final providers = saved['providers'] as Map;
        expect(providers['shared']['name'], 'Local');
        expect(providers.keys, containsAll(['local-only', 'archive-only']));
        expect(restore.serverFilesKept, 0);
        expect(restore.serverProviderConflictsKept, 1);
        expect(restore.serverFilesWritten, 1);
        restore.dispose();
      },
    );

    test('choosing backup replaces only the colliding provider', () async {
      final archivedConfig = ServerFile(
        path: serverProviderConfigPaths.first,
        bytes: bytes(
          jsonEncode({
            'providers': {
              'shared': {'name': 'Archive'},
            },
          }),
        ),
      );
      gateway.files[serverProviderConfigPaths.first] = bytes(
        jsonEncode({
          'providers': {
            'shared': {'name': 'Local'},
            'local-only': {'name': 'Local only'},
          },
          'mcp': {
            'local-server': {'type': 'local'},
          },
        }),
      );
      final source = _FakeSource(
        uri: 'content://x/b.zip',
        from: await archiveWith([archivedConfig]),
      );
      final restore = controller(source);

      await restore.choose();
      restore.chooseServerFileConflict(serverProviderConfigPaths.first, true);
      await restore.restore();

      final saved = jsonDecode(
        utf8.decode(gateway.files[serverProviderConfigPaths.first]!),
      ) as Map;
      final providers = saved['providers'] as Map;
      expect(providers['shared']['name'], 'Archive');
      expect(providers.keys, contains('local-only'));
      expect(saved['mcp'], {
        'local-server': {'type': 'local'},
      });
      restore.dispose();
    });

    test('a write that does not persist is reported, not claimed', () async {
      gateway.persist = false;
      final source = _FakeSource(
        uri: 'content://x/b.zip',
        from: await archiveWith([
          ServerFile(path: keyPath, bytes: bytes('sk-new')),
        ]),
      );
      final restore = controller(source);

      await restore.choose();
      await restore.restore();

      expect(restore.phase, RestorePhase.failed);
      expect(restore.restoreErrors.keys, contains(RestorePart.providerFiles));
      expect(restore.restoredParts, isNot(contains(RestorePart.providerFiles)));
      restore.dispose();
    });

    test('no bridge fails the part instead of dropping the files', () async {
      final source = _FakeSource(
        uri: 'content://x/b.zip',
        from: await archiveWith([
          ServerFile(path: keyPath, bytes: bytes('sk-new')),
        ]),
      );
      final restore = controller(source, withServerFiles: false);

      await restore.choose();
      expect(restore.serverFilesReadError, isNotNull);
      await restore.restore();

      expect(restore.phase, RestorePhase.failed);
      expect(restore.restoreErrors.keys, contains(RestorePart.providerFiles));
      restore.dispose();
    });
  });
}

class _FakeServerFiles implements ServerFileGateway {
  final Map<String, Uint8List> files = {};
  final List<String> writeOrder = [];
  int writes = 0;
  bool persist = true;

  @override
  Future<bool> get available async => true;

  @override
  Future<List<ServerFile>> read([Iterable<String>? paths]) async {
    final wanted = paths == null ? files.keys.toList() : paths.toList();
    return [
      for (final path in wanted)
        if (files[path] case final bytes?) ServerFile(path: path, bytes: bytes),
    ];
  }

  @override
  Future<void> write(List<ServerFile> values) async {
    writes += values.length;
    writeOrder.addAll(values.map((file) => file.path));
    if (!persist) return;
    for (final file in values) {
      files[file.path] = file.bytes;
    }
  }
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
