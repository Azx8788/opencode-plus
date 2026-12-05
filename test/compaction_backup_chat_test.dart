import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/api2/gateway_mappers.dart';
import 'package:opencode_mobile/api2/models.dart';
import 'package:opencode_mobile/demo/demo_gateway.dart';
import 'package:opencode_mobile/demo/demo_store.dart';
import 'package:opencode_mobile/domain/compaction_backup.dart';
import 'package:opencode_mobile/domain/models.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/state/connection.dart';
import 'package:opencode_mobile/state/profiles.dart';
import 'package:opencode_mobile/state/review_handoff.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/kit/style/kit_style_theme.dart';
import 'package:opencode_mobile/ui/screens/chat_screen.dart' as chat;

const _primary = DemoGateway.sessionID;
const _copy = 'ses_copy';

MessageWithParts _message(String id, int created, String role, String text) =>
    mapApi2Message(
      _primary,
      Api2Message.fromJson({
        'id': id,
        'time': {'created': created},
        'type': role,
        'text': text,
      })!,
    );

class _ChatGateway extends DemoGateway {
  final reads = <String>[];

  @override
  Future<List<MessageWithParts>> messages(String id) async => [
    _message('msg_1', 1, 'user', 'Before compaction'),
    _message('msg_2', 2, 'assistant', 'Reply before compaction'),
  ];

  @override
  Future<Session> session(String id) async {
    if (id == _copy) return _copySession();
    return super.session(id);
  }

  @override
  Future<Session> getSessionDetails(String id) async {
    reads.add(id);
    if (id != _copy) return super.getSessionDetails(id);
    return _copySession();
  }

  Session _copySession() => Session(
    id: _copy,
    title: 'Copy of Primary',
    forkedFromID: _primary,
    forkBoundaryMessageID: 'msg_2',
    forkBoundaryType: 'through',
  );
}

class _ChatConnection extends ConnectionController {
  _ChatConnection(super.store, _ChatGateway gateway)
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

Future<void> _mount(
  WidgetTester tester,
  _ChatGateway gateway,
  DemoProfileStore store, {
  Size size = const Size(420, 860),
  bool busy = false,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final controller = _ChatConnection(store, gateway)..setBusy(busy);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        connProvider.overrideWithValue(controller),
        bootstrapProvider.overrideWithValue(AppBootstrap(store)),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => KitEffectsScope(
          effects: KitEffects.defaults.copyWith(
            motion: KitMotionLevel.off,
            haptics: false,
          ),
          child: kitStyleTheme(child: child!),
        ),
        home: chat.ChatScreen(
          sessionID: _primary,
          handoffStore: ReviewHandoffStore(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the copy is offered on the conversation it protects', (
    tester,
  ) async {
    final store = DemoProfileStore();
    await CompactionBackupStore(store.prefs).save(
      'offline-demo',
      const CompactionBackup(
        primaryID: _primary,
        backupID: _copy,
        boundaryMessageID: 'msg_2',
        createdAt: 1,
      ),
    );
    final gateway = _ChatGateway();
    await _mount(tester, gateway, store);

    expect(
      find.text('A copy from before this compaction is saved'),
      findsOneWidget,
    );
    expect(find.text('Continue from the copy'), findsOneWidget);
  });

  testWidgets('continuing asks first, then opens the verified copy', (
    tester,
  ) async {
    final store = DemoProfileStore();
    await CompactionBackupStore(store.prefs).save(
      'offline-demo',
      const CompactionBackup(
        primaryID: _primary,
        backupID: _copy,
        boundaryMessageID: 'msg_2',
        createdAt: 1,
      ),
    );
    final gateway = _ChatGateway();
    await _mount(tester, gateway, store, size: const Size(900, 900));

    await tester.tap(find.text('Continue from the copy'));
    await tester.pumpAndSettle();
    expect(
      find.text('Continue from the copy made before compaction?'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(gateway.reads, isEmpty);
    expect(gateway.reads, isNot(contains(_copy)));

    await tester.tap(find.text('Continue from the copy'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('compaction-backup-resume-confirm')),
    );
    await tester.pumpAndSettle();
    expect(gateway.reads, contains(_copy));
    expect(find.text('Copy of Primary'), findsWidgets);
  });

  testWidgets('a busy conversation menu explains why the copy cannot open', (
    tester,
  ) async {
    final store = DemoProfileStore();
    await CompactionBackupStore(store.prefs).save(
      'offline-demo',
      const CompactionBackup(
        primaryID: _primary,
        backupID: _copy,
        boundaryMessageID: 'msg_2',
        createdAt: 1,
      ),
    );
    final gateway = _ChatGateway();
    await _mount(tester, gateway, store, busy: true);

    await tester.tap(find.byKey(const ValueKey('session-actions-button')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('chat-compaction-backup-menu')),
      findsOneWidget,
    );
    expect(
      find.text('The copy opens when the current turn ends.'),
      findsWidgets,
    );
  });
}