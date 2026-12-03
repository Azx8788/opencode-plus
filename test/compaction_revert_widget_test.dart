import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/domain/models.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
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

Future<void> _mount(
  WidgetTester tester,
  Part part, {
  VoidCallback? onRevert,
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
      home: Scaffold(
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
    ),
  );
  await tester.pumpAndSettle();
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

    final item = find.text('Undo this compaction');
    expect(item, findsOneWidget);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(undone, 1);
  });

  testWidgets('without undo support the summary still offers Copy', (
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

    expect(find.text('Undo this compaction'), findsNothing);
    expect(find.text('Copy summary'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('compaction-copy')));
    await tester.pumpAndSettle();
    expect(clipboard, summary);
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
    await tester.longPress(find.text('The plan was agreed and the migration finished.'));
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
