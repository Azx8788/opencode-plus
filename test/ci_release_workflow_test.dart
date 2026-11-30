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

  test('tests gate one job that builds and publishes the same APK', () {
    expect(jobs.keys, unorderedEquals(['verify', 'native', 'release']));
    expect(jobs['native']['needs'], ['verify']);
    expect(jobs['release']['needs'], unorderedEquals(['verify', 'native']));
    for (final job in ['verify', 'native', 'release']) {
      expect(jobs[job]['if'], isNull);
      expect(jobs[job]['continue-on-error'], isNull);
      for (final entry in jobs[job]['steps'] as YamlList) {
        expect(entry['continue-on-error'], isNull);
      }
    }
    expect(source, isNot(contains('package_only')));
    expect(source, isNot(contains('actions/download-artifact')));
    expect(source, isNot(contains('needs.package')));
    final steps = jobs['release']['steps'] as YamlList;
    int index(String name) => steps.indexOf(step('release', name));
    expect(
      index('Build arm64 release APK'),
      lessThan(index('Verify and package the APK')),
    );
    expect(index('Verify and package the APK'), lessThan(index('Upload APK')));
    expect(index('Upload APK'), lessThan(index('Publish the release')));
    expect(
      step('release', 'Build arm64 release APK')['run'],
      'flutter build apk --release --target-platform android-arm64',
    );
    expect(
      step('release', 'Upload APK')['with']['name'],
      r'${{ steps.app.outputs.artifact }}',
    );
    expect(step('verify', 'Analyze')['run'], 'flutter analyze');
    expect(
      step('verify', 'Flutter smoke and regression tests')['run'],
      contains('flutter test'),
    );
    expect(
      step(
        'native',
        'Native storage, engine and credential regression tests',
      )['run'],
      contains('UnitTest'),
    );
  });

  test(
    'only main and version tags publish an official release of the built SHA',
    () {
      const official =
          r"${{ github.ref == 'refs/heads/main' || startsWith(github.ref, 'refs/tags/v') }}";
      expect(step('release', 'Write the release notes')['if'], official);
      expect(step('release', 'Publish the release')['if'], official);
      expect(workflow['permissions']['contents'], 'read');
      expect(jobs['release']['permissions']['contents'], 'write');
      final publish = step('release', 'Publish the release')['with'];
      expect(publish['tag_name'], r'v${{ steps.app.outputs.version }}');
      expect(publish['target_commitish'], r'${{ github.sha }}');
      expect(publish['draft'], isFalse);
      expect(publish['prerelease'], isFalse);
      expect(publish['make_latest'], isTrue);
      expect(publish['files'], contains('dist/*.apk'));
      expect(publish['files'], contains('dist/SHA256SUMS'));
    },
  );

  test('new runs wait without cancelling the previous run on the same ref', () {
    expect(
      workflow['concurrency']['group'],
      r'android-arm64-${{ github.ref }}',
    );
    expect(workflow['concurrency']['cancel-in-progress'], isFalse);
  });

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
    final signing = step('release', 'Write the release signing key');
    expect(
      signing['env']['PUBLISH_RELEASE'],
      step('release', 'Publish the release')['if'],
    );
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
}
