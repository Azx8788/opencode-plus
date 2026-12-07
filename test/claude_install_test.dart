import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/builtin/agents/agent_scripts.dart';
import 'package:opencode_mobile/builtin/setup/setup_engine.dart';
import 'package:opencode_mobile/builtin/setup/setup_scripts.dart';
import 'package:opencode_mobile/domain/agent_catalog.dart';
import 'package:opencode_mobile/l10n/app_localizations_en.dart';

void main() {
  group('Claude installer shell', skip: !Platform.isLinux, () {
    late Directory home;
    final agent = AgentCatalog.builtIn.byId('claude')!;
    Map<String, String> environment() => {
      'HOME': home.path,
      'PATH': '/usr/bin:/bin',
      'OC_POLL_SECONDS': '0.03',
      'OC_RETRY_SECONDS': '0',
    };
    String sandbox(String script) => script
        .replaceAll('/home/oc', home.path)
        .replaceFirst(r'"$(id -u)" = 1000', r'"$(id -u)" = "$(id -u)"');

    setUp(() async {
      home = await Directory.systemTemp.createTemp('oc-claude-install-');
      addTearDown(() => home.delete(recursive: true));
    });

    Future<ProcessResult> run(String script, [List<String> args = const []]) =>
        Process.run(
          '/bin/sh',
          ['-c', script, 'fixture', ...args],
          workingDirectory: home.path,
          environment: environment(),
          includeParentEnvironment: false,
        );

    test('a killed installer releases the shared lock without cleanup', () async {
      final source = sandbox(
        withSetupPrelude(AgentPhoneScripts.install(agent)),
      );
      expect(
        source,
        contains(
          r'oc_download "$oc_url" "$oc_artifact" "$oc_sha" "$oc_bytes" restart-on-range',
        ),
      );
      final beforeCurl = source.indexOf('\noc_download "');
      expect(beforeCurl, greaterThan(0));
      final prefix = source.substring(0, beforeCurl);
      // Keep the lock in this process without leaving a child behind on kill.
      final owner = await Process.start(
        '/bin/sh',
        ['-c', '$prefix\nexec cat\n'],
        workingDirectory: home.path,
        environment: environment(),
        includeParentEnvironment: false,
      );
      var exited = false;
      final exit = owner.exitCode.then((code) {
        exited = true;
        return code;
      });
      addTearDown(() async {
        if (!exited) owner.kill(ProcessSignal.sigkill);
        await exit;
        await owner.stdin.close();
      });
      await owner.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .firstWhere((line) => line == '::oc stage Downloading agent')
          .timeout(const Duration(seconds: 5));

      expect((await run(prefix)).exitCode, 75);
      expect((await run(sandbox(AgentPhoneScripts.check(agent)))).exitCode, 75);
      expect(
        (await run(sandbox(AgentPhoneScripts.previousVersion(agent)))).exitCode,
        75,
      );
      expect(owner.kill(ProcessSignal.sigkill), isTrue);
      expect(await exit, isNegative);

      final retry = await run(prefix);
      expect(retry.exitCode, 0, reason: '${retry.stderr}');
      expect(retry.stdout, contains('::oc stage Downloading agent'));

      // Older app builds' directory locks still belong to native recovery.
      final legacy = await Directory(
        '${home.path}/.local/share/oc-agents/.lock-claude',
      ).create();
      expect((await run(prefix)).exitCode, 75);
      expect(legacy.existsSync(), isTrue);
    });

    final package = utf8.encode('pinned Claude installer fixture content');
    final partial = package.sublist(0, 8);

    Future<({ProcessResult result, List<String?> requests, File output})>
    download({
      int? refuseWith,
      bool failFresh = false,
      bool invalidFresh = false,
      bool restartOnRange = true,
      bool verifiedCandidate = false,
    }) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String?>[];
      server.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        requests.add(range);
        final response = request.response;
        if (range != null && refuseWith == 416) {
          response.statusCode = 416;
          response.headers.set('Content-Range', 'bytes */${package.length}');
        } else if (range != null && refuseWith == null) {
          response.statusCode = HttpStatus.partialContent;
          response.headers.set(
            'Content-Range',
            'bytes ${partial.length}-${package.length - 1}/${package.length}',
          );
          response.contentLength = package.length - partial.length;
          response.add(package.sublist(partial.length));
        } else if (range == null && failFresh) {
          response.statusCode = HttpStatus.serviceUnavailable;
        } else {
          final bytes = range == null && invalidFresh
              ? List.filled(package.length, 0)
              : package;
          response.contentLength = bytes.length;
          response.add(bytes);
        }
        await response.close();
      });
      final output = File('${home.path}/artifact')..writeAsBytesSync(partial);
      if (verifiedCandidate) {
        File('${output.path}.oc-fresh').writeAsBytesSync(package);
      }
      final result =
          await run('$setupPrelude\nset -eu\n${r'oc_download "$@"'}\n', [
            'http://127.0.0.1:${server.port}/fixture',
            output.path,
            '${sha256.convert(package)}',
            '${package.length}',
            if (restartOnRange) 'restart-on-range',
          ]);
      return (result: result, requests: requests, output: output);
    }

    test('a supported resume does not restart', () async {
      final fixture = await download();
      expect(fixture.result.exitCode, 0, reason: '${fixture.result.stderr}');
      expect(fixture.requests, ['bytes=${partial.length}-']);
      expect(await fixture.output.readAsBytes(), package);
    });

    for (final status in [200, 416]) {
      test(
        'HTTP $status on resume triggers one verified fresh download',
        () async {
          final fixture = await download(refuseWith: status);
          expect(
            fixture.result.exitCode,
            0,
            reason: '${fixture.result.stderr}',
          );
          expect(fixture.requests, ['bytes=${partial.length}-', null]);
          expect(
            fixture.result.stdout,
            contains('::oc stage Restarting agent download'),
          );
          expect(await fixture.output.readAsBytes(), package);
        },
      );
    }

    for (final failedRequest in [true, false]) {
      test(
        'a ${failedRequest ? 'failed' : 'corrupt'} fresh download preserves the partial',
        () async {
          final fixture = await download(
            refuseWith: 200,
            failFresh: failedRequest,
            invalidFresh: !failedRequest,
          );
          expect(fixture.result.exitCode, 76);
          expect(fixture.requests, ['bytes=${partial.length}-', null]);
          expect(await fixture.output.readAsBytes(), partial);
          expect(File('${fixture.output.path}.oc-fresh').existsSync(), isFalse);
        },
      );
    }

    test(
      'a verified candidate survives interruption before publication',
      () async {
        final fixture = await download(verifiedCandidate: true);
        expect(fixture.result.exitCode, 0, reason: '${fixture.result.stderr}');
        expect(fixture.requests, isEmpty);
        expect(await fixture.output.readAsBytes(), package);
      },
    );

    test('the shared downloader does not restart without opt-in', () async {
      final fixture = await download(refuseWith: 200, restartOnRange: false);
      expect(fixture.result.exitCode, 33);
      expect(fixture.requests, ['bytes=${partial.length}-']);
      expect(await fixture.output.readAsBytes(), partial);
    });
  });

  test('setup progress projects only known installer failures', () {
    SetupFailureKind? projected(String code, {String state = 'failed'}) {
      final record = SetupJobRecord.parse(
        jsonEncode({
          'jobId': 'setup-fixture',
          'state': state,
          'errorCode': code,
        }),
      )!;
      return progressFromRecord(
        record,
        [],
        AppLocalizationsEn(),
        now: DateTime(2026),
      ).failureKind;
    }

    expect(
      projected('agent_install_start'),
      SetupFailureKind.agentInstallStart,
    );
    expect(
      projected('agent_install_locked'),
      SetupFailureKind.agentInstallLocked,
    );
    expect(
      projected('agent_install_download'),
      SetupFailureKind.agentInstallDownload,
    );
    expect(
      projected('agent_install_restart'),
      SetupFailureKind.agentInstallRestart,
    );
    expect(projected('agent_install_restart', state: 'cancelled'), isNull);
    expect(projected('private shell output'), isNull);
  });
}
