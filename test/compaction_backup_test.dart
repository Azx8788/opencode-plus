import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:opencode_mobile/domain/compaction_backup.dart';
import 'package:opencode_mobile/domain/server_gateway.dart';

class _BackupRepository implements ServerOperationsGateway {
  _BackupRepository({this.backup, this.forkError});

  final Session? backup;
  final Object? forkError;
  final forks = <String>[];
  final reads = <String>[];

  @override
  Future<String> forkSession(String id, {String? messageID}) async {
    forks.add('$id|${messageID ?? ''}');
    if (forkError != null) throw forkError!;
    return 'ses_copy';
  }

  @override
  Future<Session> getSessionDetails(String id) async {
    reads.add(id);
    return backup!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Session _copy({
  String id = 'ses_copy',
  String from = 'ses_main',
  String boundary = 'msg_12',
  String type = 'through',
}) => Session(
  id: id,
  forkedFromID: from,
  forkBoundaryMessageID: boundary,
  forkBoundaryType: type,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences preferences;
  late CompactionBackupStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    store = CompactionBackupStore(preferences);
  });

  test('the copy is cut through the newest message and recorded first', () async {
    final repository = _BackupRepository(backup: _copy());
    final copied = await createCompactionBackup(
      repository: repository,
      store: store,
      profileID: 'profile-a',
      sessionID: 'ses_main',
      expectedBoundaryMessageID: 'msg_12',
      requestID: 'msg_request',
      retainTurns: 2,
      now: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );

    expect(repository.forks, ['ses_main|']);
    expect(repository.reads, ['ses_copy']);
    expect(copied.primaryID, 'ses_main');
    expect(copied.backupID, 'ses_copy');
    expect(copied.boundaryMessageID, 'msg_12');
    expect(copied.requestID, 'msg_request');
    expect(copied.retainTurns, 2);
    expect(copied.status, CompactionBackupStatus.prepared);

    final saved = store.latestFor('profile-a', 'ses_main');
    expect(saved, isNotNull);
    expect(saved!.backupID, 'ses_copy');
    expect(saved.requestID, 'msg_request');
  });

  test('a failed fork saves no record', () async {
    final repository = _BackupRepository(forkError: StateError('fork failed'));
    await expectLater(
      createCompactionBackup(
        repository: repository,
        store: store,
        profileID: 'profile-a',
        sessionID: 'ses_main',
      ),
      throwsA(
        isA<CompactionBackupException>().having(
          (error) => error.reason,
          'reason',
          CompactionBackupFailure.forkFailed,
        ),
      ),
    );
    expect(store.records('profile-a'), isEmpty);
  });

  test('an unlinked or partial fork is refused', () async {
    for (final backup in [
      _copy(from: 'ses_other'),
      _copy(type: 'before'),
      _copy(boundary: ''),
    ]) {
      final repository = _BackupRepository(backup: backup);
      await expectLater(
        createCompactionBackup(
          repository: repository,
          store: store,
          profileID: 'profile-a',
          sessionID: 'ses_main',
        ),
        throwsA(
          isA<CompactionBackupException>().having(
            (error) => error.reason,
            'reason',
            CompactionBackupFailure.notLinked,
          ),
        ),
      );
      expect(store.records('profile-a'), isEmpty);
    }
  });

  test('a conversation that moved while copying is refused', () async {
    final repository = _BackupRepository(backup: _copy());
    await expectLater(
      createCompactionBackup(
        repository: repository,
        store: store,
        profileID: 'profile-a',
        sessionID: 'ses_main',
        expectedBoundaryMessageID: 'msg_11',
      ),
      throwsA(
        isA<CompactionBackupException>().having(
          (error) => error.reason,
          'reason',
          CompactionBackupFailure.changed,
        ),
      ),
    );
    expect(store.records('profile-a'), isEmpty);
  });

  test('records persist across store instances and resolve both ways', () async {
    final first = CompactionBackup(
      primaryID: 'ses_a',
      backupID: 'ses_b',
      boundaryMessageID: 'msg_a1',
      createdAt: 100,
      requestID: 'msg_first',
    );
    final second = CompactionBackup(
      primaryID: 'ses_a',
      backupID: 'ses_c',
      boundaryMessageID: 'msg_a2',
      createdAt: 200,
      requestID: 'msg_second',
    );
    final otherProfile = CompactionBackup(
      primaryID: 'ses_a',
      backupID: 'ses_other',
      boundaryMessageID: 'msg_a3',
      createdAt: 300,
    );
    await store.save('profile-a', first);
    await store.save('profile-a', second);
    await store.save('profile-b', otherProfile);

    final reread = CompactionBackupStore(preferences);
    expect(reread.latestFor('profile-a', 'ses_a')!.backupID, 'ses_c');
    expect(reread.recordForBackup('profile-a', 'ses_b')!.primaryID, 'ses_a');
    expect(reread.latestFor('profile-b', 'ses_a')!.backupID, 'ses_other');
    expect(reread.latestFor('profile-b', 'ses_b'), isNull);

    await reread.markSubmitted('profile-a', 'ses_c');
    await reread.markFailed('profile-a', 'ses_b');
    expect(
      reread.latestFor('profile-a', 'ses_a')!.status,
      CompactionBackupStatus.submitted,
    );
    expect(
      reread.recordForBackup('profile-a', 'ses_b')!.status,
      CompactionBackupStatus.failed,
    );

    await reread.markRolledBack('profile-a', 'ses_c');
    expect(
      reread.latestFor('profile-a', 'ses_a')!.status,
      CompactionBackupStatus.rolledBack,
    );
    final afterRestart = CompactionBackupStore(preferences);
    expect(
      afterRestart.latestFor('profile-a', 'ses_a')!.status,
      CompactionBackupStatus.rolledBack,
    );
  });

  test('a corrupt list is ignored instead of breaking the chat', () async {
    await preferences.setString(
      'oc.compactionBackups.v1.profile-a',
      '{not json',
    );
    final corrupt = CompactionBackupStore(preferences);
    expect(corrupt.records('profile-a'), isEmpty);
  });
}