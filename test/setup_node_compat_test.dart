import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/builtin/setup/setup_scripts.dart';

void main() {
  group('setup Node.js compatibility retry', skip: !Platform.isLinux, () {
    late Directory home;
    late Directory bin;
    late File node;
    late File npm;
    late File mode;
    late File calls;

    Map<String, String> environment() => {
      'HOME': home.path,
      'PATH': '${bin.path}:/usr/bin:/bin',
      'OC_NODE_BIN': node.path,
      'OC_NPM_BIN': npm.path,
      'OC_NODE_MODE_FILE': mode.path,
      'CALL_LOG': calls.path,
    };

    void chmod(File file) {
      Process.runSync('chmod', ['755', file.path]);
    }

    String fakeTool(
      String name, {
      bool normalWorks = false,
      bool safeWorks = false,
      bool compatWorks = false,
    }) {
      final String check;
      if (normalWorks) {
        check = 'true';
      } else if (compatWorks) {
        check = r'''[ "${OPENSSL_armcap:-}" = 0 ] &&
  [ "${UV_THREADPOOL_SIZE:-}" = 1 ] &&
  [ "${NODE_OPTIONS:-}" != "${NODE_OPTIONS#*--v8-pool-size=1}" ]''';
      } else if (safeWorks) {
        check = r'''[ "${OPENSSL_armcap:-}" = 0 ] &&
  [ "${NODE_OPTIONS:-}" != "${NODE_OPTIONS#*--v8-pool-size=1}" ]''';
      } else {
        check = 'false';
      }
      final show = name == 'node'
          ? r'''  if [ "$1" = "--show-env" ]; then
    printf '%s|%s|%s\n' "${OPENSSL_armcap:-}" "${NODE_OPTIONS:-}" "${UV_THREADPOOL_SIZE:-}"
  fi
'''
          : '';
      return '''#!/bin/sh
echo "$name:\$*" >> "\${CALL_LOG:-/dev/null}"
if $check; then
$show  exit 0
fi
kill -SEGV \$\$
''';
    }

    void writeFakeTools({
      bool normalWorks = false,
      bool safeWorks = false,
      bool compatWorks = false,
    }) {
      node.writeAsStringSync(
        fakeTool(
          'node',
          normalWorks: normalWorks,
          safeWorks: safeWorks,
          compatWorks: compatWorks,
        ),
      );
      npm.writeAsStringSync(
        fakeTool(
          'npm',
          normalWorks: normalWorks,
          safeWorks: safeWorks,
          compatWorks: compatWorks,
        ),
      );
      chmod(node);
      chmod(npm);
    }

    Future<({int code, String out, String err})> adapt() async {
      final result = await Process.run(
        '/bin/sh',
        ['-c', '$setupPrelude\nset -eu\noc_node_adapt\n'],
        workingDirectory: home.path,
        environment: environment(),
        includeParentEnvironment: false,
      );
      return (
        code: result.exitCode,
        out: result.stdout.toString(),
        err: result.stderr.toString(),
      );
    }

    setUp(() async {
      home = await Directory.systemTemp.createTemp('oc-node-compat-');
      bin = await Directory('${home.path}/bin').create();
      node = File('${bin.path}/node');
      npm = File('${bin.path}/npm');
      mode = File('${home.path}/etc/node-compat');
      calls = File('${home.path}/calls.log');
      addTearDown(() => home.delete(recursive: true));
    });

    test('normal startup does not write a mode or retry', () async {
      writeFakeTools(normalWorks: true);
      final result = await adapt();
      expect(result.code, 0, reason: result.err);
      expect(mode.existsSync(), isFalse);
      expect(result.out, isNot(contains('Trying safe mode')));
      expect(await calls.readAsLines(), ['node:--version', 'npm:--version']);
    });

    test('safe mode is saved and wrapped when only it starts', () async {
      writeFakeTools(safeWorks: true);
      final result = await adapt();
      expect(result.code, 0, reason: result.err);
      expect(result.out, contains('Node.js did not start. Trying safe mode.'));
      expect(result.out, contains('Node.js started in safe mode.'));
      expect(mode.readAsStringSync().trim(), 'safe');
      expect(File('${node.path}.real').existsSync(), isTrue);
      expect(await calls.readAsLines(), [
        'node:--version',
        'node:--version',
        'npm:--version',
      ]);
      final wrapped = await Process.run(
        node.path,
        ['--show-env'],
        environment: {'PATH': '/usr/bin:/bin'},
        includeParentEnvironment: false,
      );
      expect(wrapped.exitCode, 0, reason: wrapped.stderr.toString());
      expect(wrapped.stdout.toString().trim(), '0|--v8-pool-size=1|');
    });

    test(
      'compat mode is saved and lowers concurrency when safe fails',
      () async {
        writeFakeTools(compatWorks: true);
        final result = await adapt();
        expect(result.code, 0, reason: result.err);
        expect(result.out, contains('Trying safe mode.'));
        expect(result.out, contains('Trying compatibility mode.'));
        expect(result.out, contains('Node.js started in compatibility mode.'));
        expect(mode.readAsStringSync().trim(), 'compat');
        final wrapped = await Process.run(
          node.path,
          ['--show-env'],
          environment: {'PATH': '/usr/bin:/bin'},
          includeParentEnvironment: false,
        );
        expect(wrapped.exitCode, 0, reason: wrapped.stderr.toString());
        expect(wrapped.stdout.toString().trim(), '0|--v8-pool-size=1|1');
      },
    );

    test('all modes failing ends at once with retry guidance', () async {
      writeFakeTools();
      final result = await adapt();
      expect(result.code, 1);
      expect(result.out, contains('Trying safe mode.'));
      expect(result.out, contains('Trying compatibility mode.'));
      expect(result.err, contains('Node.js could not start on this phone'));
      expect(result.err, contains('retry setup'));
      expect(mode.existsSync(), isFalse);
      expect(await calls.readAsLines(), [
        'node:--version',
        'node:--version',
        'node:--version',
      ]);
    });
  });
}
