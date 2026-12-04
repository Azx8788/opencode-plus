import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:opencode_mobile/demo/demo_gateway.dart';
import 'package:opencode_mobile/demo/demo_store.dart';
import 'package:opencode_mobile/domain/compaction.dart';
import 'package:opencode_mobile/domain/compaction_backup.dart';
import 'package:opencode_mobile/domain/product_repository.dart';
import 'package:opencode_mobile/domain/server_gateway.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/state/connection.dart';
import 'package:opencode_mobile/state/profiles.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/kit/style/kit_style_theme.dart';
import 'package:opencode_mobile/ui/widgets/compaction_sheet.dart';

const _primary = DemoGateway.sessionID;
const _boundary = 'msg_12';

class _BackupGateway extends DemoGateway implements CompactionGateway {
  Object? forkError;
  Object? compactError;
  String boundary = _boundary;
  bool linked = true;
  final order = <String>[];

  @override
  Future<String> forkSession(String id, {String? messageID}) async {
    order.add('fork');
    if (forkError != null) throw forkError!;
    return 'ses_copy';
  }

  @override
  Future<Session> getSessionDetails(String id) async {
    order.add('read');
    return Session(
      id: id,
      forkedFromID: linked ? _primary : 'ses_other',
      forkBoundaryMessageID: boundary,
      forkBoundaryType: 'through',
    );
  }

  @override
  Future<void> compactSession(
    String id, {
    required String providerID,
    required String modelID,
    CompactionOptions? options,
  }) async {
    order.add('compact');
    if (compactError != null) throw ProductException(compactError!);
  }

  @override
  Future<CompactionState> loadCompactionState(String sessionID) async =>
      const CompactionState(maxRetainTurns: 100, compactionID: null);
}

class _SheetConnection extends ConnectionController {
  _SheetConnection(super.store, _BackupGateway gateway)
    : super(isSideBackend: true) {
    api = gateway;
    repository = gateway;
    sessionsById = {_primary: DemoGateway.sampleSession};
  }

  @override
  ServerProfile? get profile => store.profiles.first;

  @override
  bool get serverOwnsSessionSelection => true;

  void setBusy(bool busy) {
    busySessions = {if (busy) _primary};
    notifyListeners();
  }
}

Future<_SheetConnection> _mount(
  WidgetTester tester,
  _BackupGateway gateway,
) async {
  final store = DemoProfileStore();
  final controller = _SheetConnection(store, gateway);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => kitStyleTheme(child: child!),
      home: Scaffold(
        body: Builder(
          builder: (context) => KitButton.primary(
            label: 'Open compaction',
            onPressed: () async {
              try {
                await showSessionCompaction(
                  context,
                  controller: controller,
                  sessionID: _primary,
                  knownTurns: 12,
                  historyComplete: true,
                  lastMessageID: () => _boundary,
                );
              } on Object {
                // The caller shows the reason in the app; the tests below
                // assert that no copy or compaction was written.
              }
            },
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open compaction'));
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _start(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('compaction-start')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('compaction saves and verifies a copy before admitting', (
    tester,
  ) async {
    final gateway = _BackupGateway();
    final controller = await _mount(tester, gateway);

    await _start(tester);

    expect(gateway.order, ['fork', 'read', 'compact']);
    final record = controller.compactionBackups.latestFor(
      controller.profile!.id,
      _primary,
    );
    expect(record, isNotNull);
    expect(record!.backupID, 'ses_copy');
    expect(record.boundaryMessageID, _boundary);
    expect(record.status, CompactionBackupStatus.submitted);
    expect(find.byKey(const ValueKey('compaction-start')), findsNothing);
  });

  testWidgets('a failed fork stops before compaction and says why', (
    tester,
  ) async {
    final gateway = _BackupGateway()..forkError = StateError('fork failed');
    final controller = await _mount(tester, gateway);

    await _start(tester);

    expect(gateway.order, ['fork']);
    expect(
      find.text(
        'Could not save a copy of this conversation, so nothing was compacted.',
      ),
      findsOneWidget,
    );
    expect(
      controller.compactionBackups.records(controller.profile!.id),
      isEmpty,
    );
  });

  testWidgets('a copy that is not a full linked fork stops compaction', (
    tester,
  ) async {
    final gateway = _BackupGateway()..linked = false;
    final controller = await _mount(tester, gateway);

    await _start(tester);

    expect(gateway.order, ['fork', 'read']);
    expect(
      find.text('The copy could not be verified, so nothing was compacted.'),
      findsOneWidget,
    );
    expect(
      controller.compactionBackups.records(controller.profile!.id),
      isEmpty,
    );
  });

  testWidgets('a conversation that moved while copying stops compaction', (
    tester,
  ) async {
    final gateway = _BackupGateway()..boundary = 'msg_11';
    final controller = await _mount(tester, gateway);

    await _start(tester);

    expect(gateway.order, ['fork', 'read']);
    expect(
      find.text(
        'The conversation changed while its copy was being saved, so nothing was compacted. Try again.',
      ),
      findsOneWidget,
    );
    expect(
      controller.compactionBackups.records(controller.profile!.id),
      isEmpty,
    );
  });

  testWidgets('a conversation that becomes busy is not copied or compacted', (
    tester,
  ) async {
    final gateway = _BackupGateway();
    final controller = await _mount(tester, gateway);
    controller.setBusy(true);

    await _start(tester);

    expect(gateway.order, isEmpty);
    expect(
      find.text('Wait until the conversation is idle and its queue is empty.'),
      findsOneWidget,
    );
  });

  testWidgets('the compaction sheet promises the copy before it starts', (
    tester,
  ) async {
    await _mount(tester, _BackupGateway());

    expect(
      find.textContaining('A copy of this conversation is saved first.'),
      findsOneWidget,
    );
  });
}