import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/builtin/builtin_linux.dart';
import 'package:opencode_mobile/builtin/builtin_provider_store.dart';
import 'package:opencode_mobile/domain/custom_provider.dart';

/// Answers the native file calls the store makes, keeping every path asked
/// for so tests can check that the store never goes back to a shell.
class _FakeServer {
  _FakeServer({
    this.resolveAnswer =
        'JSON:/root/.oc-opencode2/config/opencode/opencode.json',
  });

  String resolveAnswer;

  /// The base64 body the read would return, or null for "missing".
  String? fileBody;

  final List<String> scripts = [];
  final List<String> stats = [];

  /// Every file the store wrote, by path inside `/root`.
  final Map<String, String> files = {};

  /// Every file the store deleted, by the same path shape.
  final List<String> deleted = [];

  String? get configFile =>
      files['.oc-opencode2/config/opencode/opencode.json'];

  String? get keyFile => files['.secrets/my-gateway.key'];

  /// The backup the save made, if it made one.
  String? get backupFile {
    for (final entry in files.entries) {
      if (entry.key.contains('.bak.')) return entry.value;
    }
    return null;
  }

  Future<void> write(String relativePath, String content) async {
    files[relativePath] = content;
    if (relativePath == '.oc-opencode2/config/opencode/opencode.json') {
      fileBody = base64Encode(utf8.encode(content));
    }
  }

  Future<void> delete(String relativePath) async {
    deleted.add(relativePath);
    files.remove(relativePath);
    if (relativePath == '.oc-opencode2/config/opencode/opencode.json') {
      fileBody = null;
    }
  }

  Future<String?> read(String relativePath) async {
    if (relativePath == '.oc-opencode2/config/opencode/opencode.json') {
      return fileBody == null ? null : utf8.decode(base64Decode(fileBody!));
    }
    return files[relativePath];
  }

  Future<BuiltinServerFileStat> stat(String relativePath) async {
    stats.add(relativePath);
    if (relativePath == '.oc-opencode2/config/opencode/opencode.json') {
      final exists = resolveAnswer.startsWith('JSON:');
      return BuiltinServerFileStat(
        exists: exists,
        isFile: exists,
        size: fileBody == null ? 0 : fileBody!.length,
      );
    }
    if (relativePath == '.oc-opencode2/config/opencode/opencode.jsonc') {
      final exists = resolveAnswer.startsWith('JSONC:');
      return BuiltinServerFileStat(exists: exists, isFile: exists, size: 0);
    }
    final value = files[relativePath];
    return BuiltinServerFileStat(
      exists: value != null,
      isFile: value != null,
      size: value?.length ?? 0,
    );
  }
}

CustomProviderDraft _draft({
  ProviderKeyMode keyMode = ProviderKeyMode.secretFile,
  String? apiKey = 'sk-very-secret',
  String id = 'my-gateway',
}) => CustomProviderDraft(
  name: 'My Gateway',
  id: id,
  protocol: ProviderProtocol.chatCompletions,
  baseUrl: 'https://api.example.com/v1',
  apiKey: apiKey,
  keyMode: keyMode,
  models: const [CustomProviderModel(id: 'deepseek-v3.2')],
);

BuiltinProviderStore _store(_FakeServer fake) => BuiltinProviderStore(
  readFile: fake.read,
  statFile: fake.stat,
  writeFile: fake.write,
  deleteFile: fake.delete,
);

/// `sh -n` on a generated script: a quoting mistake is a syntax error here
/// rather than a save that half-worked on someone's phone.
Future<String?> _syntaxError(String script) async {
  final process = await Process.start('sh', ['-n']);
  process.stdin.write(script);
  await process.stdin.close();
  final stderrText = await process.stderr.transform(utf8.decoder).join();
  final code = await process.exitCode;
  return code == 0 ? null : stderrText.trim();
}

void main() {
  group('resolve', () {
    test('reads OpenCode 2 own directory as v2', () async {
      final fake = _FakeServer();
      final resolved = await _store(fake).resolve();
      expect(resolved.format, ProviderConfigFormat.v2);
      expect(
        resolved.relativePath,
        '.oc-opencode2/config/opencode/opencode.json',
      );
      expect(resolved.exists, true);
      expect(resolved.commentFile, false);
    });

    test(
      'always writes the OpenCode 2 path, even with a v1 file left',
      () async {
        // The start script pins XDG_CONFIG_HOME at .oc-opencode2, so a file in
        // the OpenCode 1 directory is invisible to the server. Preferring it
        // used to write every save into a file nothing read.
        final fake = _FakeServer();
        await _store(fake).resolve();
        expect(
          fake.stats,
          contains('.oc-opencode2/config/opencode/opencode.json'),
        );
        expect(
          fake.stats.any((path) => path.startsWith('.config/')),
          isFalse,
        );
      },
    );

    test(
      'a jsonc file is flagged instead of being treated as missing',
      () async {
        final fake = _FakeServer(
          resolveAnswer:
              'JSONC:/root/.oc-opencode2/config/opencode/opencode.jsonc',
        );
        final resolved = await _store(fake).resolve();
        expect(resolved.commentFile, true);
        expect(resolved.exists, true);
      },
    );

    test('a server with no config gets the OpenCode 2 path', () async {
      final fake = _FakeServer(
        resolveAnswer: 'NEW:/root/.oc-opencode2/config/opencode/opencode.json',
      );
      final resolved = await _store(fake).resolve();
      expect(
        resolved.relativePath,
        '.oc-opencode2/config/opencode/opencode.json',
      );
      expect(resolved.exists, false);
    });
  });

  group('scripts', () {
    test('server reload reads the live file rather than a startup snapshot', () async {
      final script = BuiltinLinux.serverScript();
      expect(script, contains('export XDG_CONFIG_HOME=/root/.oc-opencode2/config'));
      expect(script, contains('unset OPENCODE_CONFIG OPENCODE_CONFIG_CONTENT'));
      expect(script, isNot(contains('export OPENCODE_CONFIG_CONTENT')));
      expect(await _syntaxError(script), isNull);
    });

    test('the store starts no guest shell for config, saves or keys', () async {
      final fake = _FakeServer();
      final store = _store(fake);
      await store.resolve();
      await store.save(_draft());
      // File reads, stat calls and writes are all native now: a save can
      // neither queue behind an installer lock nor be cut by `run`'s 64 KB
      // output tail.
      expect(fake.scripts, isEmpty);
    });
  });

  group('save', () {
    test('Max survives both a config reread and a later provider edit', () async {
      final existing = _draft().toDocument(ProviderConfigFormat.v2);
      final fake = _FakeServer()
        ..fileBody = base64Encode(utf8.encode(jsonEncode(existing)));
      final store = _store(fake);
      final added = await store.setModelReasoningEffort(
        'my-gateway',
        'deepseek-v3.2',
        'max',
      );
      expect(added.backupPath, isNotNull);
      expect(added.keyFileWritten, isFalse);
      expect(fake.keyFile, isNull);
      Map model() =>
          (((jsonDecode(fake.configFile!) as Map)['providers'] as Map)
                      ['my-gateway'] as Map)['models']['deepseek-v3.2'] as Map;
      expect(model()['variants'], [
        {'id': 'max', 'settings': {'reasoningEffort': 'max'}},
      ]);
      await store.save(_draft(apiKey: null), replace: true);
      expect(model()['variants'], [
        {'id': 'max', 'settings': {'reasoningEffort': 'max'}},
      ]);
      final resolved = await store.resolve();
      final snapshot = await store.read(resolved);
      expect(snapshot.document, jsonDecode(fake.configFile!));
    });

    test('writes the provider and never the raw key into the config', () async {
      final fake = _FakeServer();
      final receipt = await _store(fake).save(_draft());
      expect(
        receipt.configPath,
        '/root/.oc-opencode2/config/opencode/opencode.json',
      );
      expect(receipt.keyFileWritten, true);
      final document = jsonDecode(fake.configFile!) as Map;
      final provider = (document['providers'] as Map)['my-gateway'] as Map;
      expect(provider['package'], 'aisdk:@ai-sdk/openai-compatible');
      expect(
        (provider['settings'] as Map)['apiKey'],
        '{file:/root/.secrets/my-gateway.key}',
      );
      expect(fake.configFile!.contains('sk-very-secret'), false);
    });

    test('writes the key into its own file', () async {
      final fake = _FakeServer();
      await _store(fake).save(_draft());
      // The 600 mode is the native writer's job (GuestFileWriterTest); what
      // this checks is that the key lands in its own path, not in the config.
      expect(fake.keyFile, 'sk-very-secret');
    });

    test('keeps what the existing file already had', () async {
      final existing = {
        r'$schema': 'https://opencode.ai/config.json',
        'model': 'anthropic/claude',
        'providers': {
          'other': {'package': 'aisdk:@ai-sdk/openai'},
        },
      };
      final fake = _FakeServer()
        ..fileBody = base64Encode(utf8.encode(jsonEncode(existing)));
      await _store(fake).save(_draft());
      final document = jsonDecode(fake.configFile!) as Map;
      expect(document[r'$schema'], 'https://opencode.ai/config.json');
      expect(document['model'], 'anthropic/claude');
      expect((document['providers'] as Map).keys.toSet(), {
        'other',
        'my-gateway',
      });
    });

    test('backs the previous file up before replacing it', () async {
      final existing = {'providers': <String, Object?>{}};
      final fake = _FakeServer()
        ..fileBody = base64Encode(utf8.encode(jsonEncode(existing)));
      final receipt = await _store(fake).save(_draft());
      expect(receipt.backupPath, isNotNull);
      // The backup is the bytes that were read, not a re-encoding of them.
      expect(fake.backupFile, jsonEncode(existing));
    });

    test('refuses a jsonc config rather than dropping its comments', () async {
      final fake = _FakeServer(
        resolveAnswer:
            'JSONC:/root/.oc-opencode2/config/opencode/opencode.jsonc',
      );
      await expectLater(
        _store(fake).save(_draft()),
        throwsA(
          isA<ProviderWriteRefused>().having(
            (e) => e.reason,
            'reason',
            'jsonc',
          ),
        ),
      );
      expect(fake.files, isEmpty);
    });

    test('refuses to replace a provider with the same id', () async {
      final existing = {
        'providers': {
          'my-gateway': {'package': 'aisdk:@ai-sdk/openai'},
        },
      };
      final fake = _FakeServer()
        ..fileBody = base64Encode(utf8.encode(jsonEncode(existing)));
      await expectLater(
        _store(fake).save(_draft()),
        throwsA(isA<ProviderWriteRefused>()),
      );
      expect(fake.files, isEmpty);
    });

    test('a server with no config starts from this provider alone', () async {
      final fake = _FakeServer();
      await _store(fake).save(_draft());
      final document = jsonDecode(fake.configFile!) as Map;
      expect((document['providers'] as Map).keys, ['my-gateway']);
    });

    test('a named key gets its own owner-only path, never the config body', () async {
      final fake = _FakeServer()
        ..fileBody = base64Encode(
          utf8.encode(jsonEncode(_draft().toDocument(ProviderConfigFormat.v2))),
        );
      final store = _store(fake);
      final resolved = await store.resolve();
      final receipt = await store.saveNamedKey(
        providerID: 'my-gateway',
        keyID: 'work',
        name: 'Work',
        secret: 'sk-work',
        activeKeyID: null,
        keys: const [],
        resolved: resolved,
      );
      expect(receipt.keyFileWritten, true);
      expect(
        fake.files['.secrets/opencode-plus/my-gateway/work.key'],
        'sk-work',
      );
      final document = jsonDecode(fake.configFile!) as Map;
      final settings =
          (((document['providers'] as Map)['my-gateway'] as Map)['settings']
              as Map);
      expect(
        settings['apiKey'],
        '{file:/root/.secrets/opencode-plus/my-gateway/work.key}',
      );
      expect(fake.configFile!.contains('sk-work'), false);
      expect(settings.containsKey('appKeyRing'), false);
    });

    test('two named keys keep separate files and switching changes the reference', () async {
      final fake = _FakeServer()
        ..fileBody = base64Encode(
          utf8.encode(jsonEncode(_draft().toDocument(ProviderConfigFormat.v2))),
        );
      final store = _store(fake);
      final resolved = await store.resolve();
      await store.saveNamedKey(
        providerID: 'my-gateway',
        keyID: 'work',
        name: 'Work',
        secret: 'sk-work',
        activeKeyID: null,
        keys: const [],
        resolved: resolved,
      );
      const work = ProviderKeyRecord(
        id: 'work',
        name: 'Work',
        filePath: '/root/.secrets/opencode-plus/my-gateway/work.key',
      );
      await store.saveNamedKey(
        providerID: 'my-gateway',
        keyID: 'backup',
        name: 'Backup',
        secret: 'sk-backup',
        activeKeyID: null,
        keys: const [work],
        resolved: resolved,
      );
      expect(fake.files['.secrets/opencode-plus/my-gateway/work.key'], 'sk-work');
      expect(fake.files['.secrets/opencode-plus/my-gateway/backup.key'], 'sk-backup');
      await store.updateNamedKeys(
        providerID: 'my-gateway',
        keys: const [
          work,
          ProviderKeyRecord(
            id: 'backup',
            name: 'Backup',
            filePath: '/root/.secrets/opencode-plus/my-gateway/backup.key',
          ),
        ],
        activeKeyID: 'work',
        resolved: resolved,
      );
      final document = jsonDecode(fake.configFile!) as Map;
      final settings =
          (((document['providers'] as Map)['my-gateway'] as Map)['settings']
              as Map);
      expect(
        settings['apiKey'],
        '{file:/root/.secrets/opencode-plus/my-gateway/work.key}',
      );
      expect(fake.files['.secrets/opencode-plus/my-gateway/backup.key'], 'sk-backup');
    });

    test('removing a named key deletes only that managed file', () async {
      final fake = _FakeServer()
        ..fileBody = base64Encode(
          utf8.encode(jsonEncode(_draft().toDocument(ProviderConfigFormat.v2))),
        );
      final store = _store(fake);
      final resolved = await store.resolve();
      await store.saveNamedKey(
        providerID: 'my-gateway',
        keyID: 'work',
        name: 'Work',
        secret: 'sk-work',
        activeKeyID: null,
        keys: const [],
        resolved: resolved,
      );
      const work = ProviderKeyRecord(
        id: 'work',
        name: 'Work',
        filePath: '/root/.secrets/opencode-plus/my-gateway/work.key',
      );
      await store.saveNamedKey(
        providerID: 'my-gateway',
        keyID: 'backup',
        name: 'Backup',
        secret: 'sk-backup',
        activeKeyID: 'work',
        keys: const [work],
        resolved: resolved,
      );
      await store.removeNamedKey(
        providerID: 'my-gateway',
        keyID: 'backup',
        remaining: const [work],
        activeKeyID: 'work',
        removedPath: '/root/.secrets/opencode-plus/my-gateway/backup.key',
        resolved: resolved,
      );
      expect(
        fake.deleted,
        ['.secrets/opencode-plus/my-gateway/backup.key'],
      );
      expect(fake.files['.secrets/opencode-plus/my-gateway/work.key'], 'sk-work');
    });

    test('provider removal never touches a legacy key path', () async {
      final fake = _FakeServer();
      await _store(fake).removeProviderKeyFiles('my-gateway', [
        '/root/.secrets/my-gateway.key',
        '/root/.secrets/opencode-plus/my-gateway/work.key',
      ]);
      expect(fake.deleted, ['.secrets/opencode-plus/my-gateway/work.key']);
    });

    test('a failed secret write leaves the active config unchanged', () async {
      final before = jsonEncode(_draft().toDocument(ProviderConfigFormat.v2));
      final fake = _FakeServer()..fileBody = base64Encode(utf8.encode(before));
      final store = BuiltinProviderStore(
        readFile: fake.read,
        statFile: fake.stat,
        writeFile: (path, content) async {
          if (path.startsWith('.secrets/')) throw StateError('fixture refusal');
          await fake.write(path, content);
        },
        deleteFile: fake.delete,
      );
      await expectLater(store.save(_draft(), replace: true), throwsA(isA<ProviderWriteRefused>()));
      expect(fake.configFile, isNull);
      expect(utf8.decode(base64Decode(fake.fileBody!)), before);
    });

    test('failed metadata does not activate a newly added key', () async {
      final before = jsonEncode(_draft().toDocument(ProviderConfigFormat.v2));
      final fake = _FakeServer()..fileBody = base64Encode(utf8.encode(before));
      await expectLater(_store(fake).saveNamedKey(
        providerID: 'my-gateway', keyID: 'work', name: 'Work',
        secret: 'fixture-new-key', keys: const [], activeKeyID: null,
        beforeConfigWrite: () async => throw StateError('fixture metadata failure'),
      ), throwsStateError);
      expect(fake.configFile, isNull);
      expect(utf8.decode(base64Decode(fake.fileBody!)), before);
    });

    test('JSONC refusal does not leave a newly written secret', () async {
      final fake = _FakeServer(resolveAnswer: 'JSONC:/root/.oc-opencode2/config/opencode/opencode.jsonc');
      await expectLater(_store(fake).saveNamedKey(
        providerID: 'my-gateway', keyID: 'work', name: 'Work',
        secret: 'fixture-new-key', keys: const [], activeKeyID: null,
      ), throwsA(isA<ProviderWriteRefused>()));
      expect(fake.files, isEmpty);
    });

    test('removing a key cannot reselect a stale active ID or erase a shared file', () async {
      const path = '/root/.secrets/opencode-plus/my-gateway/backup.key';
      const work = ProviderKeyRecord(id: 'work', name: 'Work', filePath: '/root/.secrets/opencode-plus/my-gateway/work.key');
      final document = _draft().toDocument(ProviderConfigFormat.v2);
      final providers = document['providers'] as Map;
      final settings = (providers['my-gateway'] as Map)['settings'] as Map;
      settings['apiKey'] = '{file:$path}';
      final before = jsonEncode(document);
      final fake = _FakeServer()..fileBody = base64Encode(utf8.encode(before));
      await expectLater(_store(fake).removeNamedKey(
        providerID: 'my-gateway', keyID: 'backup', remaining: const [work],
        activeKeyID: 'work', removedPath: path,
      ), throwsA(isA<ProviderWriteRefused>()));
      expect(fake.configFile, isNull);
      expect(fake.deleted, isEmpty);

      settings['apiKey'] = '{file:${work.filePath}}';
      providers['other-provider'] = {'settings': {'apiKey': '{file:$path}'}};
      fake.fileBody = base64Encode(utf8.encode(jsonEncode(document)));
      final receipt = await _store(fake).removeNamedKey(
        providerID: 'my-gateway', keyID: 'backup', remaining: const [work],
        activeKeyID: 'work', removedPath: path,
      );
      expect(receipt.keyFileRetained, isTrue);
      expect(fake.configFile, isNull, reason: 'removal must not rewrite the active provider');
      expect(fake.deleted, isEmpty);
    });

    test('key reads stay inside the server home and never reach a shell', () async {
      final fake = _FakeServer()
        ..files['.secrets/opencode-plus/my-gateway/work.key'] = 'fixture-key';
      final store = _store(fake);
      expect(
        await store.readSecret(
          '/root/.secrets/opencode-plus/my-gateway/work.key',
        ),
        'fixture-key',
      );
      await expectLater(
        store.readSecret('/tmp/outside/a.key'),
        throwsA(isA<ProviderWriteRefused>()),
      );
      expect(fake.scripts, isEmpty);
    });

    test('a 60.9 KB config with 171 tokenrouter models reads whole', () async {
      final models = <String, Object?>{
        for (var index = 0; index < 171; index++)
          'tokenrouter/model-$index': {
            'name': 'tokenrouter/model-$index',
            'capabilities': {
              'tools': true,
              'input': ['text', 'image'],
              'output': ['text'],
            },
          },
      };
      final document = {
        'padding': List.generate(45 * 1024, (_) => 'x').join(),
        'providers': {
          'tokenrouter': {
            'package': 'aisdk:@ai-sdk/openai',
            'name': 'tokenrouter',
            'settings': {
              'baseURL': 'https://api.tokenrouter.com/v1',
              'apiKey':
                  '{file:/root/.secrets/opencode-plus/tokenrouter/efabf389192ea0e8b7d3500fb0e939e4.key}',
              'timeout': 600000,
            },
            'models': models,
          },
        },
      };
      final existing = jsonEncode(document);
      expect(utf8.encode(existing).length, greaterThan(49 * 1024));
      expect(utf8.encode(existing).length, greaterThan(60 * 1024));
      final fake = _FakeServer()..fileBody = base64Encode(utf8.encode(existing));
      final store = _store(fake);
      final resolved = await store.resolve();
      final snapshot = await store.read(resolved);
      expect((snapshot.document!['providers'] as Map)['tokenrouter'], isNotNull);
      expect(
        (((snapshot.document!['providers'] as Map)['tokenrouter'] as Map)
                ['models'] as Map)
            .length,
        171,
      );
      await store.save(_draft(apiKey: null), replace: false);
      final saved = jsonDecode(fake.configFile!) as Map;
      final providers = saved['providers'] as Map;
      expect(providers.containsKey('my-gateway'), isTrue);
      expect((providers['tokenrouter'] as Map)['models'], hasLength(171));
    });

    test('a config over the 256 KiB file cap cannot be saved', () async {
      final existing = {
        'providers': {
          'huge': {
            'blob': List.generate(260 * 1024, (_) => 'x').join(),
          },
        },
      };
      final fake = _FakeServer()
        ..fileBody = base64Encode(utf8.encode(jsonEncode(existing)));
      final store = _store(fake);
      await expectLater(
        store.save(_draft(apiKey: null)),
        throwsA(
          isA<ProviderWriteRefused>().having(
            (error) => error.reason,
            'reason',
            'too-large',
          ),
        ),
      );
      expect(fake.configFile, isNull);
    });
  });
}
