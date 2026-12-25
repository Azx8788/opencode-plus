import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/builtin/setup/setup_scripts.dart';

void main() {
  group('setup download crash fallback', skip: !Platform.isLinux, () {
    late Directory home;
    late Directory bin;
    late File payloadFile;
    late List<int> payload;
    late String sha;

    Map<String, String> environment({int ackPolls = 100}) => {
      'HOME': home.path,
      'PATH': '${bin.path}:/usr/bin:/bin',
      'OC_POLL_SECONDS': '0.02',
      'OC_RETRY_SECONDS': '0',
      'OC_ACK_POLLS': '$ackPolls',
      'CURL_LOG': '${home.path}/curl.log',
      'WGET_LOG': '${home.path}/wget.log',
      'PAYLOAD': payloadFile.path,
    };

    void writeTool(String name, String body) {
      final file = File('${bin.path}/$name')..writeAsStringSync(body);
      Process.runSync('chmod', ['755', file.path]);
    }

    setUp(() async {
      home = await Directory.systemTemp.createTemp('oc-download-fallback-');
      bin = await Directory('${home.path}/bin').create();
      payload = utf8.encode('fallback downloader fixture content');
      sha = sha256.convert(payload).toString();
      payloadFile = File('${home.path}/payload')..writeAsBytesSync(payload);
      writeTool('curl', '''#!/bin/sh
echo "\$@" >> "\$CURL_LOG"
kill -SEGV \$\$
''');
      writeTool('wget', '''#!/bin/sh
echo "\$@" >> "\$WGET_LOG"
out=
while [ \$# -gt 0 ]; do
  case \$1 in
    -O) shift; out=\$1 ;;
  esac
  shift
done
cp "\$PAYLOAD" "\$out"
''');
      addTearDown(() => home.delete(recursive: true));
    });

    Future<({int code, String out, String err})> download({
      required String url,
      required String output,
      required int ackPolls,
      void Function(String line)? onLine,
    }) async {
      final process = await Process.start(
        '/bin/sh',
        [
          '-c',
          '$setupPrelude\nset -eu\n${r'oc_download "$@"'}\n',
          'fixture',
          url,
          output,
          sha,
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

    test('a signal-killed curl hands the file to the app fetch path', () async {
      final output = '${home.path}/artifact';
      var fetched = 0;
      final result = await download(
        url: 'https://example.test/node.tar.gz',
        output: output,
        ackPolls: 100,
        onLine: (line) {
          if (!line.startsWith('::oc fetch ')) return;
          fetched++;
          final parts = line.substring('::oc fetch '.length).split(' ');
          expect(parts, ['https://example.test/node.tar.gz', output, sha]);
          File('${parts[1]}.oc-fetch-ack').writeAsStringSync('1');
          File(parts[1]).writeAsBytesSync(payload);
          File('${parts[1]}.oc-fetch-done').writeAsStringSync('ok');
        },
      );
      expect(result.code, 0, reason: result.err);
      expect(fetched, 1);
      expect(await File(output).readAsBytes(), payload);
      expect(result.out, contains('The download tool crashed (signal 11)'));
      expect(result.out, isNot(contains('Download failed')));
    });

    test('when the app declines it retries curl --http1.1 then wget', () async {
      final output = '${home.path}/artifact';
      final result = await download(
        url: 'https://example.test/node.tar.gz',
        output: output,
        ackPolls: 2,
      );
      expect(result.code, 0, reason: result.err);
      expect(await File(output).readAsBytes(), payload);
      final curlLog = await File('${home.path}/curl.log').readAsString();
      expect(curlLog, contains('--http1.1'));
      final wgetLog = await File('${home.path}/wget.log').readAsString();
      expect(wgetLog, contains('-c'));
      expect(result.out, contains('The app did not take over the download.'));
      expect(result.out, contains('The download tool crashed (signal 11)'));
    });

    test(
      'all downloaders crashing reports the crash and keeps no bad file',
      () async {
        writeTool('wget', '''#!/bin/sh
echo "\$@" >> "\$WGET_LOG"
kill -SEGV \$\$
''');
        final output = '${home.path}/artifact';
        final result = await download(
          url: 'https://example.test/node.tar.gz',
          output: output,
          ackPolls: 2,
        );
        expect(result.code, 139);
        expect(File(output).existsSync(), isFalse);
        expect(
          result.err,
          contains(
            'the download tool crashed (signal 11) and the other ways did not work',
          ),
        );
      },
    );

    test(
      'a corrupt app fetch result is deleted and reported as checksum',
      () async {
        final output = '${home.path}/artifact';
        final result = await download(
          url: 'https://example.test/node.tar.gz',
          output: output,
          ackPolls: 100,
          onLine: (line) {
            if (!line.startsWith('::oc fetch ')) return;
            final dest = line.substring('::oc fetch '.length).split(' ')[1];
            File('$dest.oc-fetch-ack').writeAsStringSync('1');
            File(dest).writeAsBytesSync(List.filled(payload.length, 0));
            File('$dest.oc-fetch-done').writeAsStringSync('ok');
          },
        );
        expect(result.code, 1);
        expect(File(output).existsSync(), isFalse);
        expect(result.err, contains('did not match its checksum'));
      },
    );
  });
}
