import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/api2/gateway_mappers.dart';
import 'package:opencode_mobile/api2/models.dart';
import 'package:opencode_mobile/demo/demo_gateway.dart';
import 'package:opencode_mobile/demo/demo_store.dart';
import 'package:opencode_mobile/domain/models.dart';
import 'package:opencode_mobile/domain/server_gateway.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/state/connection.dart';
import 'package:opencode_mobile/state/review_handoff.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/kit/style/kit_style_theme.dart';
import 'package:opencode_mobile/ui/screens/chat_screen.dart' as chat;

Part _compaction({String kind = 'completed', String text = 'Summary.'}) => Part(
  id: 'v2-0',
  messageID: 'm1',
  type: 'v2:compaction',
  toolName: kind,
  text: text,
);

const _copyKey = ValueKey('compaction-copy');
const _undoKey = ValueKey('compaction-revert');
const _undoLabel = 'Undo this compaction';

Future<void> _mountApp(
  WidgetTester tester,
  Widget home, {
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => KitEffectsScope(
        effects: KitEffects.defaults.copyWith(
          motion: KitMotionLevel.off,
          haptics: false,
        ),
        child: kitStyleTheme(child: child!),
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _mount(
  WidgetTester tester,
  Part part, {
  VoidCallback? onRevert,
  Locale locale = const Locale('en'),
}) => _mountApp(
  tester,
  Scaffold(
    body: Center(
      child: SizedBox(
        width: 390,
        child: chat.V2TranscriptRow(
          part: part,
          messageId: 'm1',
          onRevertCompaction: onRevert,
        ),
      ),
    ),
  ),
  locale: locale,
);

const _sessionID = DemoGateway.sessionID;
const _latestID = 'msg_latest';

MessageWithParts _v2Message(String id, int created, Map<String, Object> data) =>
    mapApi2Message(
      _sessionID,
      Api2Message.fromJson({
        'id': id,
        'time': {'created': created},
        ...data,
      })!,
    );

class _HistoryGateway extends DemoGateway implements CompactionGateway {
  final history = [
    _v2Message('msg_before', 1, {'type': 'user', 'text': 'Before compaction'}),
    for (final (id, created) in [('msg_older', 2), (_latestID, 3)])
      _v2Message(id, created, {
        'type': 'compaction',
        'status': 'completed',
        'summary': 'Summary $created',
        'metadata': {'ocPlusCompaction': 1},
      }),
    _v2Message('msg_after', 4, {'type': 'user', 'text': 'After compaction'}),
    // A stale running notice is not a new completed context boundary.
    _v2Message('msg_running', 5, {'type': 'compaction', 'status': 'running'}),
  ];
  final restored = <String>[];
  var stateReads = 0;

  @override
  Future<List<MessageWithParts>> messages(String id) async => List.of(history);

  @override
  Future<CompactionState> loadCompactionState(String sessionID) async {
    expect(sessionID, _sessionID);
    stateReads++;
    return CompactionState(
      maxRetainTurns: 100,
      compactionID: restored.isEmpty ? _latestID : 'msg_older',
    );
  }

  @override
  Future<void> revertCompaction(String sessionID, String compactionID) async {
    expect(sessionID, _sessionID);
    restored.add(compactionID);
    history.removeWhere((message) => message.info.id == compactionID);
  }
}

class _ChatConnection extends ConnectionController {
  _ChatConnection(super.store, _HistoryGateway gateway)
    : super(isSideBackend: true) {
    api = gateway;
    repository = gateway;
    sessionsById = {_sessionID: DemoGateway.sampleSession};
  }

  void setBusy(bool busy) {
    busySessions = {if (busy) _sessionID};
    notifyListeners();
  }
}

void main() {
  testWidgets('long-pressing a finished compaction offers Undo', (
    tester,
  ) async {
    var undone = 0;
    await _mount(tester, _compaction(), onRevert: () => undone += 1);

    await tester.longPress(
      find.byKey(const ValueKey('compaction-completed-m1')),
    );
    await tester.pumpAndSettle();

    final item = find.text(_undoLabel);
    expect(item, findsOneWidget);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(undone, 1);
  });

  testWidgets('standard summaries can be copied and explain disabled Undo', (
    tester,
  ) async {
    String? clipboard;
    final messages = tester.binding.defaultBinaryMessenger;
    messages.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messages.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    const summary = '## Summary\n\nKeep line breaks and punctuation.';
    await _mount(tester, _compaction(text: summary));

    await tester.longPress(
      find.byKey(const ValueKey('compaction-completed-m1')),
    );
    await tester.pumpAndSettle();

    final item = find.byKey(_undoKey);
    expect(find.text(_undoLabel), findsOneWidget);
    expect(tester.widget<Semantics>(item).properties.enabled, isFalse);
    expect(
      find.text('Only summaries from exact compaction can be undone.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(_copyKey));
    await tester.pumpAndSettle();
    expect(clipboard, summary);
  });

  testWidgets('chat explains unavailable Undo and enables it when idle', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = DemoProfileStore();
    final gateway = _HistoryGateway();
    final controller = _ChatConnection(store, gateway)..setBusy(true);
    addTearDown(controller.dispose);
    await _mountApp(
      tester,
      ProviderScope(
        overrides: [
          connProvider.overrideWithValue(controller),
          bootstrapProvider.overrideWithValue(AppBootstrap(store)),
        ],
        child: chat.ChatScreen(
          sessionID: _sessionID,
          handoffStore: ReviewHandoffStore(),
        ),
      ),
    );

    Future<void> openMenu(String id) async {
      await tester.longPress(find.byKey(ValueKey('compaction-completed-$id')));
      await tester.pumpAndSettle();
    }

    Future<void> closeMenu() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }

    await openMenu('msg_older');
    expect(
      find.text('Only the most recent completed compaction can be undone.'),
      findsOneWidget,
    );
    await closeMenu();

    await openMenu(_latestID);
    expect(find.byKey(_copyKey), findsOneWidget);
    expect(
      tester.widget<Semantics>(find.byKey(_undoKey)).properties.enabled,
      isFalse,
    );
    expect(
      find.textContaining('Wait until the conversation is idle'),
      findsOneWidget,
    );
    expect(gateway.stateReads, 0);
    expect(gateway.restored, isEmpty);
    await closeMenu();

    controller.setBusy(false);
    await tester.pumpAndSettle();
    await openMenu(_latestID);
    await tester.tap(find.byKey(_undoKey));
    await tester.pumpAndSettle();
    expect(find.text('Undo this compaction?'), findsOneWidget);
    expect(gateway.stateReads, 1);
    expect(gateway.restored, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(gateway.restored, isEmpty);

    await openMenu(_latestID);
    await tester.tap(find.byKey(_undoKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo compaction'));
    await tester.pumpAndSettle();
    expect(gateway.restored, [_latestID]);
    expect(
      find.byKey(ValueKey('compaction-completed-$_latestID')),
      findsNothing,
    );
    expect(find.text('Before compaction'), findsOneWidget);
    expect(find.text('After compaction'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a failed compaction has no undo: it has Compact again', (
    tester,
  ) async {
    var undone = 0;
    await _mount(
      tester,
      _compaction(kind: 'failed', text: 'Provider refused.'),
      onRevert: () => undone += 1,
    );

    await tester.longPress(find.byKey(const ValueKey('compaction-failed-m1')));
    await tester.pumpAndSettle();

    expect(find.text('Undo this compaction'), findsNothing);
    expect(undone, 0);
  });

  testWidgets('the line still opens on a tap, menu and fold together', (
    tester,
  ) async {
    var undone = 0;
    await _mount(
      tester,
      _compaction(text: 'The plan was agreed and the migration finished.'),
      onRevert: () => undone += 1,
    );

    await tester.tap(find.byKey(const ValueKey('compaction-completed-m1')));
    await tester.pumpAndSettle();

    expect(
      find.text('The plan was agreed and the migration finished.'),
      findsOneWidget,
    );
    expect(find.text('Undo this compaction'), findsNothing);
    expect(undone, 0);
    await tester.longPress(
      find.text('The plan was agreed and the migration finished.'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Undo this compaction'), findsOneWidget);
  });

  testWidgets('the menu is translated', (tester) async {
    var undone = 0;
    await _mount(
      tester,
      _compaction(),
      onRevert: () => undone += 1,
      locale: const Locale('zh'),
    );

    await tester.longPress(
      find.byKey(const ValueKey('compaction-completed-m1')),
    );
    await tester.pumpAndSettle();

    expect(find.text('撤回本次压缩'), findsOneWidget);
    await tester.tap(find.text('撤回本次压缩'));
    await tester.pumpAndSettle();
    expect(undone, 1);
  });
}
