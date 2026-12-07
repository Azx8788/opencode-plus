import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  final source = File('.github/workflows/build.yml').readAsStringSync();
  final workflow = loadYaml(source) as YamlMap;
  final jobs = workflow['jobs'] as YamlMap;

  YamlMap step(String job, String name) => (jobs[job]['steps'] as YamlList)
      .cast<YamlMap>()
      .singleWhere((step) => step['name'] == name);

  test('every test stage gates both builds before release', () {
    const testJobs = ['verify', 'native', 'verify-compaction'];
    const buildJobs = ['package', 'package-compaction'];
    expect(jobs.keys, unorderedEquals([...testJobs, ...buildJobs, 'release']));
    expect(jobs['native']['needs'], ['verify']);
    for (final job in buildJobs) {
      expect(jobs[job]['needs'], unorderedEquals(testJobs), reason: job);
    }
    expect(jobs['verify']['strategy']['fail-fast'], isFalse);
    expect(
      (jobs['verify']['strategy']['matrix']['shard'] as YamlList).length,
      greaterThan(1),
    );
    expect(jobs['package']['strategy']['fail-fast'], isFalse);
    expect(
      (jobs['package']['strategy']['matrix']['target'] as YamlList).length,
      greaterThanOrEqualTo(1),
    );
    expect(jobs['release']['needs'], unorderedEquals(buildJobs));
    for (final job in [...testJobs, ...buildJobs]) {
      expect(jobs[job]['if'], isNull);
      expect(jobs[job]['continue-on-error'], isNull);
      for (final entry in jobs[job]['steps'] as YamlList) {
        expect(entry['continue-on-error'], isNull);
      }
    }
    expect(source, isNot(contains('package_only')));
    expect(step('verify', 'Analyze')['run'], 'flutter analyze');
    expect(
      step('verify', 'Flutter smoke and regression tests')['run'],
      contains('--total-shards'),
    );
    expect(
      step(
        'native',
        'Native storage, engine and credential regression tests',
      )['run'],
      contains('UnitTest'),
    );
    final serverChecks = step(
      'verify-compaction',
      'Check the protocol, core and HTTP server',
    );
    expect(serverChecks['if'], isNull);
    expect(
      serverChecks['run'],
      contains('bun run --cwd packages/core typecheck'),
    );
    expect(serverChecks['run'], contains('./test/plus-compaction.test.ts'));
  });

  test(
    'only main and version tags publish an official release of the built SHA',
    () {
      expect(
        jobs['release']['if'],
        r"${{ github.ref == 'refs/heads/main' || startsWith(github.ref, 'refs/tags/v') }}",
      );
      expect(workflow['permissions']['contents'], 'read');
      expect(jobs['release']['permissions']['contents'], 'write');
      final publish = step('release', 'Publish the release')['with'];
      expect(publish['tag_name'], r'v${{ needs.package.outputs.version }}');
      expect(publish['target_commitish'], r'${{ github.sha }}');
      expect(publish['draft'], isFalse);
      expect(publish['prerelease'], isFalse);
      expect(publish['make_latest'], isTrue);
      expect(publish['files'], contains('dist/*.apk'));
      expect(publish['files'], contains('dist/SHA256SUMS'));
      expect(
        step('release', 'Download the packaged APK')['with']['name'],
        r'${{ needs.package.outputs.artifact }}',
      );
    },
  );

  group('release version preflight', () {
    late Directory temporary;

    setUp(() async {
      temporary = Directory.systemTemp.createTempSync('oc-ci-release-');
      File(
        '${temporary.path}/pubspec.yaml',
      ).writeAsStringSync('version: 1.2.3+4\n');
      final init = await Process.run('git', [
        'init',
        '--quiet',
        temporary.path,
      ]);
      expect(init.exitCode, 0, reason: '${init.stderr}');
    });
    tearDown(() => temporary.deleteSync(recursive: true));

    Future<ProcessResult> check(String ref, {String? name}) => Process.run(
      'bash',
      [
        '-c',
        step('verify', 'Check release version before testing')['run'] as String,
      ],
      workingDirectory: temporary.path,
      environment: {
        'GITHUB_REF': ref,
        'GITHUB_REF_NAME': name ?? ref.split('/').last,
      },
    );

    test(
      'accepts a new main version and a tag matching the complete version',
      () async {
        expect((await check('refs/heads/main')).exitCode, 0);
        expect((await check('refs/tags/v1.2.3+4')).exitCode, 0);
        expect((await check('refs/heads/fix/example')).exitCode, 0);
      },
    );

    test('rejects malformed versions and mismatched tags', () async {
      expect((await check('refs/tags/v1.2.3')).exitCode, isNot(0));
      File(
        '${temporary.path}/pubspec.yaml',
      ).writeAsStringSync('version: invalid\n');
      expect((await check('refs/heads/main')).exitCode, isNot(0));
    });

    test(
      'rejects an already tagged main version without overwriting it',
      () async {
        final commit = await Process.run('git', [
          '-c',
          'user.name=CI test',
          '-c',
          'user.email=ci@example.invalid',
          '-c',
          'commit.gpgsign=false',
          'commit',
          '--allow-empty',
          '-m',
          'fixture',
        ], workingDirectory: temporary.path);
        expect(commit.exitCode, 0, reason: '${commit.stderr}');
        final tag = await Process.run('git', [
          '-c',
          'tag.gpgsign=false',
          'tag',
          'v1.2.3+4',
        ], workingDirectory: temporary.path);
        expect(tag.exitCode, 0, reason: '${tag.stderr}');
        expect((await check('refs/heads/main')).exitCode, isNot(0));
        expect((await check('refs/tags/v1.2.3+4')).exitCode, 0);
      },
    );
  });

  test('official releases fail closed without signing secrets', () async {
    final signing = step('package', 'Write the release signing key');
    expect(signing['env']['PUBLISH_RELEASE'], jobs['release']['if']);
    Future<ProcessResult> run(bool official, {String key = ''}) => Process.run(
      'bash',
      ['-c', signing['run'] as String],
      environment: {
        'PUBLISH_RELEASE': '$official',
        'KEYSTORE_B64': key,
        'STORE_PASSWORD': '',
        'KEY_ALIAS': '',
        'KEY_PASSWORD': '',
      },
    );
    expect((await run(true)).exitCode, isNot(0));
    expect((await run(true, key: 'fixture')).exitCode, isNot(0));
    expect((await run(false)).exitCode, 0);
  });

  test('branch and PR APKs install beside the official app', () async {
    final version = step('package', 'Read the app version')['run'] as String;
    final build = step('package', 'Build arm64 release APK');
    final verify = step('package', 'Verify and package the APK');
    const mockFlutter = r'''flutter() { printf '%s\n' "$@"; }''';
    expect(build['env']['OC_PREVIEW'], r'${{ steps.app.outputs.preview }}');
    expect(
      verify['env']['EXPECTED_APP_ID'],
      r'${{ steps.app.outputs.application_id }}',
    );

    for (final (ref, preview) in [
      ('refs/pull/6/merge', true),
      ('refs/heads/feature/example', true),
      ('refs/heads/main', false),
      ('refs/tags/v1.2.3+4', false),
    ]) {
      final metadata = await Process.run(
        'bash',
        ['-c', version],
        environment: {
          'GITHUB_REF': ref,
          'GITHUB_SHA': '0123456789abcdef',
          'GITHUB_OUTPUT': '/dev/stdout',
          'TARGET_NAME': 'android-arm64',
        },
      );
      expect(metadata.exitCode, 0, reason: '$ref: ${metadata.stderr}');
      final outputs = (metadata.stdout as String).split('\n');
      expect(outputs, contains('preview=$preview'), reason: ref);
      expect(
        outputs,
        contains(
          'application_id=com.azx8788.opencode.mini${preview ? '.preview' : ''}',
        ),
        reason: ref,
      );

      final apk = await Process.run(
        'bash',
        ['-c', '$mockFlutter\n${build['run']}'],
        environment: {
          'OC_PREVIEW': '$preview',
          'TARGET_PLATFORM': 'android-arm64',
        },
      );
      expect(apk.exitCode, 0, reason: '$ref: ${apk.stderr}');
      expect((apk.stdout as String).trim().split('\n'), [
        'build',
        'apk',
        '--release',
        '--target-platform',
        'android-arm64',
        if (preview) '--android-project-arg=ocPreview=true',
      ], reason: ref);
    }
  });
}
