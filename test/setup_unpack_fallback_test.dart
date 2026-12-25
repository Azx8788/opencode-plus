import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/builtin/setup/setup_scripts.dart';

void main() {
  group('setup unpack crash fallback', skip: !Platform.isLinux, () {
    late Directory home;
    late Directory bin;
    late File tarLog;

    Map<String, String> environment({int ackPolls = 100}) => {
      'HOME': home.path,
      'PATH': '${bin.path}:/usr/bin:/bin',
      'OC_POLL_SECONDS': '0.02',
      'OC_RETRY_SECONDS': '0',
      'OC_ACK_POLLS': '$ackPolls',
      'TAR_LOG': tarLog.path,
    };

    void writeTar(String body) {
      final file = File('${bin.path}/tar')..writeAsStringSync(body);
      Process.runSync('chmod', ['755', file.path]);
    }

    setUp(() async {
      home = await Directory.systemTemp.createTemp('oc-unpack-fallback-');
      bin = await Directory('${home.path}/bin').create();
      tarLog = File('${home.path}/tar.log');
      writeTar('''#!/bin/sh
echo "\$@" >> "\$TAR_LOG"
kill -SEGV \$\$
''');
      addTearDown(() => home.delete(recursive: true));
    });

    Future<({int code, String out, String err})> untar({
      required List<String> args,
      required int ackPolls,
      void Function(String line)? onLine,
    }) async {
      final process = await Process.start(
        '/bin/sh',
        [
          '-c',
          '$setupPrelude\nset -eu\n${r'oc_untar "$@"'}\n',
          'fixture',
          ...args,
        ],
        workingDirectory: home.path,
        environment: environment(ackPolls: ackPolls),
        includeParentEnvironment: false,
      );
      final lines = <String>[];
      final reader = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            lines.add(line);
            onLine?.call(line);
          });
      final errors = process.stderr.transform(utf8.decoder).join();
      final code = await process.exitCode.timeout(const Duration(seconds: 15));
      await reader.cancel();
      return (code: code, out: lines.join('\n'), err: await errors);
    }

    test(
      'a signal-killed tar hands the archive to the app unpack path',
      () async {
        final archive = File('${home.path}/node.tar.gz')
          ..writeAsBytesSync([1, 2, 3]);
        final dest = Directory('${home.path}/opt/node.new')
          ..createSync(recursive: true);
        var asked = 0;
        final result = await untar(
          args: [archive.path, dest.path, '1'],
          ackPolls: 100,
          onLine: (line) {
            if (!line.startsWith('::oc unpack ')) return;
            asked++;
            final parts = line.substring('::oc unpack '.length).split(' ');
            expect(parts, [archive.path, dest.path, '1', '-']);
            File('${parts[0]}.oc-unpack-ack').writeAsStringSync('1');
            File('${parts[0]}.oc-unpack-done').writeAsStringSync('ok');
          },
        );
        expect(result.code, 0, reason: result.err);
        expect(asked, 1);
        expect(result.out, contains('The unpacking tool crashed (signal 11)'));
        expect(result.out, isNot(contains('Unpacking failed')));
      },
    );

    test('a named member is passed through to the app unpacker', () async {
      final archive = File('${home.path}/opencode.tgz')
        ..writeAsBytesSync([1, 2, 3]);
      final dest = Directory('${home.path}/opt/opencode2.new')
        ..createSync(recursive: true);
      var asked = 0;
      final result = await untar(
        args: [archive.path, dest.path, '0', 'package/bin/opencode'],
        ackPolls: 100,
        onLine: (line) {
          if (!line.startsWith('::oc unpack ')) return;
          asked++;
          final parts = line.substring('::oc unpack '.length).split(' ');
          expect(parts, [archive.path, dest.path, '0', 'package/bin/opencode']);
          File('${parts[0]}.oc-unpack-ack').writeAsStringSync('1');
          File('${parts[0]}.oc-unpack-done').writeAsStringSync('ok');
        },
      );
      expect(result.code, 0, reason: result.err);
      expect(asked, 1);
    });

    test('when the app declines it reports the unpacking tool crash', () async {
      final archive = File('${home.path}/node.tar.gz')
        ..writeAsBytesSync([1, 2, 3]);
      final dest = Directory('${home.path}/opt/node.new')
        ..createSync(recursive: true);
      final result = await untar(
        args: [archive.path, dest.path, '1'],
        ackPolls: 2,
      );
      expect(result.code, 139);
      expect(result.out, contains('The app did not take over the unpacking.'));
      expect(
        result.err,
        contains(
          'Unpacking failed: the unpacking tool crashed and the app could not do it',
        ),
      );
    });

    test('normal tar success does not ask the app', () async {
      writeTar('''#!/bin/sh
echo "\$@" >> "\$TAR_LOG"
exit 0
''');
      final archive = File('${home.path}/node.tar.gz')
        ..writeAsBytesSync([1, 2, 3]);
      final dest = Directory('${home.path}/opt/node.new')
        ..createSync(recursive: true);
      final result = await untar(
        args: [archive.path, dest.path, '1'],
        ackPolls: 2,
      );
      expect(result.code, 0, reason: result.err);
      expect(result.out, isNot(contains('::oc unpack')));
      expect(await tarLog.readAsString(), contains('--strip-components=1'));
    });
  });
}
