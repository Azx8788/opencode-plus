import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/domain/product_repository.dart';
import 'package:opencode_mobile/domain/server_gateway.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/kit/style/kit_style_theme.dart';
import 'package:opencode_mobile/ui/widgets/compaction_sheet.dart';

const _startKey = ValueKey('compaction-start');
const _keepKey = ValueKey('compaction-keep-turns');
const _instructionsKey = ValueKey('compaction-instructions');

Future<void> _mount(
  WidgetTester tester,
  Future<void> Function(CompactionOptions) submit, {
  int turns = 12,
}) async {
  await tester.binding.setSurfaceSize(const Size(420, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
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
            label: 'Open test sheet',
            onPressed: () => showCompactionOptionsSheet(
              context,
              maxTurns: 100,
              knownTurns: turns,
              historyComplete: true,
              submit: submit,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open test sheet'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'default keeps one turn; failures retain exact input and request ID',
    (tester) async {
      final requests = <CompactionOptions>[];
      await _mount(tester, (options) async {
        requests.add(options);
        if (requests.length == 1) {
          throw const ProductException('Test request failed.');
        }
      });
      expect(find.text('1'), findsOneWidget);
      await tester.enterText(
        find.byKey(_instructionsKey),
        '  Keep the decision.  ',
      );
      await tester.tap(find.byKey(_startKey));
      await tester.pumpAndSettle();
      expect(find.text('Test request failed.'), findsOneWidget);
      expect(find.text('  Keep the decision.  '), findsOneWidget);
      expect(requests.single.retainTurns, 1);
      expect(requests.single.instructions, 'Keep the decision.');
      await tester.tap(find.byKey(_startKey));
      await tester.pumpAndSettle();
      expect(requests.length, 2);
      expect(requests[0].requestID, requests[1].requestID);
      expect(find.byKey(_keepKey), findsNothing);
    },
  );

  testWidgets('preset and custom turn counts are validated before sending', (
    tester,
  ) async {
    final sent = <CompactionOptions>[];
    await _mount(tester, (options) async => sent.add(options), turns: 5);
    await tester.tap(find.byKey(const ValueKey('compaction-preset-5')));
    await tester.pumpAndSettle();
    expect(find.textContaining('There are no earlier turns'), findsWidgets);
    await tester.tap(find.byKey(_startKey), warnIfMissed: false);
    await tester.pumpAndSettle();
      expect(sent, isEmpty);
      await tester.enterText(find.byKey(_keepKey), '3');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_startKey));
    await tester.pumpAndSettle();
    expect(sent.single.retainTurns, 3);
  });

  testWidgets('cancel does not send an admission request', (tester) async {
    var sent = false;
    await _mount(tester, (_) async => sent = true);
    await tester.tap(find.byKey(const ValueKey('compaction-cancel')));
    await tester.pumpAndSettle();
    expect(sent, isFalse);
    expect(find.byKey(_startKey), findsNothing);
  });

  testWidgets('long-pressing blank space below a turn opens its actions', (
    tester,
  ) async {
    const turnKey = ValueKey('turn');
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => kitStyleTheme(child: child!),
        home: Scaffold(
          body: Column(
            children: [
              KitTurn(
                turnKey: turnKey,
                phase: KitTurnPhase.finished,
                blocks: const [KitText('Reply')],
                footer: KitTurnFooter(
                  copyText: () => 'Reply',
                  menu: [
                    KitMenuItem(label: 'Fork', onSelected: () {}),
                    KitMenuItem(label: 'Revert', onSelected: () {}),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byKey(turnKey));
    await tester.longPressAt(Offset(box.center.dx, box.bottom - 2));
    await tester.pumpAndSettle();
    expect(find.text('Fork'), findsOneWidget);
    expect(find.text('Revert'), findsOneWidget);
  });
}
