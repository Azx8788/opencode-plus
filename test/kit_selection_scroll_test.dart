import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/kit/style/kit_style_theme.dart';

final _longPressTimeout = kLongPressTimeout + const Duration(milliseconds: 100);

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(300, 140),
  Size? surface,
}) async {
  if (surface != null) {
    tester.view.physicalSize = surface;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  final textSize = ValueNotifier(KitTextSize.normal);
  addTearDown(textSize.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(disableAnimations: true, textScaler: TextScaler.noScaling),
        child: Theme(
          data: AppTheme.forLocale(Theme.of(context), const Locale('en')),
          child: KitText.appScale(
            size: textSize,
            max: AppTheme.maxTextScale,
            child: KitEffectsScope(
              effects: KitEffects.defaults.copyWith(
                motion: KitMotionLevel.off,
                haptics: false,
              ),
              child: kitStyleTheme(child: child!),
            ),
          ),
        ),
      ),
      home: Scaffold(
        body: Center(
          child: SizedBox(width: size.width, height: size.height, child: child),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _longPressAt(WidgetTester tester, Offset global) async {
  final gesture = await tester.startGesture(global);
  await tester.pump(_longPressTimeout);
  await gesture.up();
  await tester.pumpAndSettle();
}

/// Finds the selection handle overlays in the root overlay. The Material
/// selection controls paint each handle with a private CustomPainter, and
/// each handle lives under its own CompositedTransformFollower.
List<Finder> _handleFinders(WidgetTester tester) {
  final handles = <(Offset, Finder)>[];
  for (final follower in find.byType(CompositedTransformFollower).evaluate()) {
    final followerFinder = find.byElementPredicate(
      (e) => identical(e, follower),
    );
    var isHandle = false;
    final paints = find.descendant(
      of: followerFinder,
      matching: find.byType(CustomPaint),
    );
    for (final paint in paints.evaluate()) {
      final painter = (paint.widget as CustomPaint).painter;
      if (painter != null &&
          painter.runtimeType.toString().contains(
            'TextSelectionHandlePainter',
          )) {
        isHandle = true;
        break;
      }
    }
    if (!isHandle) continue;
    handles.add((tester.getCenter(followerFinder), followerFinder));
  }
  handles.sort((a, b) => a.$1.dx.compareTo(b.$1.dx));
  return [for (final handle in handles) handle.$2];
}

Future<void> _dragEndHandle(WidgetTester tester, Offset target) async {
  final area = tester.state<SelectionAreaState>(
    find.byType(SelectionArea).first,
  );
  final region = area.selectableRegion;
  final box = region.context.findRenderObject()! as RenderBox;
  final endpoints = region.selectionEndpoints;
  final anchor = box.localToGlobal(endpoints.last.point);
  // The Material handle's interactive box is centred on the leader anchor
  // plus half the handle size, so this point hits the end handle.
  final start = anchor + const Offset(12, 12);
  final gesture = await tester.startGesture(start);
  await tester.pump(const Duration(milliseconds: 20));
  const steps = 8;
  for (var i = 1; i <= steps; i++) {
    await gesture.moveTo(Offset.lerp(start, target, i / steps)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

Future<void> _scrollToBottom(WidgetTester tester, Finder scope) async {
  final listFinder = find.descendant(
    of: scope,
    matching: find.byType(ListView),
  );
  expect(listFinder, findsWidgets);
  final list = tester.widget<ListView>(listFinder.first);
  final controller = list.controller;
  expect(controller, isNotNull);
  controller!.jumpTo(controller.position.maxScrollExtent);
  await tester.pumpAndSettle();
}

Future<void> _selectFromFirstToLastLine(
  WidgetTester tester, {
  required Finder firstLine,
  required Finder lastLine,
}) async {
  final first = tester.getRect(firstLine);
  await _longPressAt(tester, Offset(first.left + 1, first.center.dy));
  expect(tester.takeException(), isNull);
  expect(_handleFinders(tester), isNotEmpty);
  final last = tester.getRect(lastLine);
  await _dragEndHandle(tester, Offset(last.right + 2, last.bottom - 1));
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final entry in const {
      'AppSans': 'assets/fonts/geist/Geist-Variable.ttf',
      'AppMono': 'assets/fonts/geist/GeistMono-Variable.ttf',
      'AppPhosphorRegular': 'assets/fonts/phosphor/Phosphor.ttf',
    }.entries) {
      await (FontLoader(
        entry.key,
      )..addFont(rootBundle.load(entry.value))).load();
    }
  });

  group('KitCodeBlock.fill selection across recycled lines', () {
    final lines = List.generate(60, (i) => 'line ${i + 1} content');
    final text = lines.join('\n');

    for (final code in [true, false]) {
      for (final lineNumbers in [true, false]) {
        for (final wrap in [true, false]) {
          testWidgets('long press, drag and scroll keeps '
              '${code ? 'code' : 'text'} '
              'lineNumbers=$lineNumbers wrap=$wrap', (tester) async {
            await _pump(
              tester,
              KitCodeBlock.fill(
                text: text,
                language: code ? 'dart' : null,
                highlight: code,
                lineNumbers: lineNumbers,
                wrap: wrap,
              ),
            );
            final firstLine = find.byKey(const ValueKey('kit-code-line-1'));
            final thirdLine = find.byKey(const ValueKey('kit-code-line-3'));
            final lastLine = find.byKey(const ValueKey('kit-code-line-60'));
            expect(firstLine, findsOneWidget);
            expect(thirdLine, findsOneWidget);
            expect(lastLine, findsNothing);

            final first = tester.getRect(firstLine);
            await _longPressAt(tester, Offset(first.left + 1, first.center.dy));
            expect(tester.takeException(), isNull);

            final third = tester.getRect(thirdLine);
            await _dragEndHandle(
              tester,
              Offset(third.right + 2, third.bottom - 1),
            );
            expect(tester.takeException(), isNull);

            await _scrollToBottom(tester, find.byType(KitCodeBlock));
            expect(tester.takeException(), isNull);
            expect(firstLine, findsNothing);
            expect(lastLine, findsOneWidget);

            // If the framework still exposes handles after the selected
            // line was recycled, dragging one must not throw either.
            if (_handleFinders(tester).isNotEmpty) {
              await _dragEndHandle(
                tester,
                Offset(
                  tester.getRect(lastLine).right + 2,
                  tester.getRect(lastLine).bottom - 1,
                ),
              );
            }
            expect(tester.takeException(), isNull);
            expect(lastLine, findsOneWidget);
            await tester.pumpWidget(const SizedBox.shrink());
          });
        }
      }
    }
  });

  testWidgets('visible multi-line selection copies source without numbers', (
    tester,
  ) async {
    final lines = List.generate(
      20,
      (i) => 'final value${i + 1} = compute(${i + 1}, 3);',
    );
    String? clipboard;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await _pump(
      tester,
      KitCodeBlock.fill(
        text: lines.join('\n'),
        language: 'dart',
        highlight: true,
        lineNumbers: true,
        wrap: true,
      ),
    );
    final second = find.byKey(const ValueKey('kit-code-line-2'));
    final fourth = find.byKey(const ValueKey('kit-code-line-4'));
    expect(second, findsOneWidget);
    expect(fourth, findsOneWidget);

    await _selectFromFirstToLastLine(
      tester,
      firstLine: second,
      lastLine: fourth,
    );
    final copy = find.text('Copy');
    expect(copy, findsOneWidget);
    await tester.tap(copy);
    await tester.pumpAndSettle();

    final expected = lines.sublist(1, 4).join('\n');
    expect(clipboard, isNotNull);
    expect(clipboard, isNot(contains('\u200B')));
    expect(clipboard, isNot(contains('1\n')));
    expect(clipboard, expected, reason: 'clipboard=$clipboard');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('bounded KitDiffView selection across recycled lines', () {
    final patch =
        '@@ -0,0 +1,60 @@\n'
        '${List.generate(60, (i) => '+diff line ${i + 1}').join('\n')}';
    final file = KitDiffFile.fromPatch('sample.dart', patch);

    for (final mode in [KitDiffMode.unified, KitDiffMode.split]) {
      for (final readOnly in [true, false]) {
        testWidgets(
          'diff ${mode.name} readOnly=$readOnly survives selection scroll',
          (tester) async {
            await _pump(
              tester,
              KitDiffView(
                files: [file],
                mode: mode,
                readOnly: readOnly,
                onComment: readOnly ? null : (_) {},
                onAddToPrompt: readOnly ? null : (_) {},
                inline: true,
                wrap: false,
              ),
              size: Size(mode == KitDiffMode.split ? 900 : 300, 200),
              surface: mode == KitDiffMode.split ? const Size(1000, 600) : null,
            );
            final first = find.text('diff line 1');
            final third = find.text('diff line 3');
            final last = find.text('diff line 60');
            expect(first, findsOneWidget);
            expect(third, findsOneWidget);
            expect(last, findsNothing);

            final firstRect = tester.getRect(first);
            await _longPressAt(
              tester,
              Offset(firstRect.left + 1, firstRect.center.dy),
            );
            expect(tester.takeException(), isNull);

            final thirdRect = tester.getRect(third);
            await _dragEndHandle(
              tester,
              Offset(thirdRect.right + 2, thirdRect.bottom - 1),
            );
            expect(tester.takeException(), isNull);

            await _scrollToBottom(tester, find.byType(KitDiffView));
            expect(tester.takeException(), isNull);
            expect(first, findsNothing);
            expect(last, findsOneWidget);

            if (_handleFinders(tester).isNotEmpty) {
              await _dragEndHandle(
                tester,
                Offset(
                  tester.getRect(last).right + 2,
                  tester.getRect(last).bottom - 1,
                ),
              );
            }
            expect(tester.takeException(), isNull);
            expect(last, findsOneWidget);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  });

  group('KitLogPanel selection across recycled lines', () {
    for (final searchable in [false, true]) {
      testWidgets('log searchable=$searchable survives selection scroll', (
        tester,
      ) async {
        final lines = ValueNotifier<List<KitLogLine>>([
          for (var i = 1; i <= 60; i++) KitLogLine('log line $i'),
        ]);
        addTearDown(lines.dispose);
        await _pump(
          tester,
          KitLogPanel(
            lines: lines,
            follow: false,
            selectable: true,
            searchable: searchable,
            wrap: false,
            size: KitLogSize.fill,
          ),
          size: const Size(320, 240),
        );
        final first = find.text('log line 1');
        final third = find.text('log line 3');
        final last = find.text('log line 60');
        expect(first, findsOneWidget);
        expect(third, findsOneWidget);
        expect(last, findsNothing);

        final firstRect = tester.getRect(first);
        await _longPressAt(
          tester,
          Offset(firstRect.left + 1, firstRect.center.dy),
        );
        expect(tester.takeException(), isNull);

        final thirdRect = tester.getRect(third);
        await _dragEndHandle(
          tester,
          Offset(thirdRect.right + 2, thirdRect.bottom - 1),
        );
        expect(tester.takeException(), isNull);

        await _scrollToBottom(tester, find.byType(KitLogPanel));
        expect(tester.takeException(), isNull);
        expect(first, findsNothing);
        expect(last, findsOneWidget);

        if (_handleFinders(tester).isNotEmpty) {
          await _dragEndHandle(
            tester,
            Offset(
              tester.getRect(last).right + 2,
              tester.getRect(last).bottom - 1,
            ),
          );
        }
        expect(tester.takeException(), isNull);
        expect(last, findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  });

  group('KitViewer code and text entries', () {
    final lines = List.generate(60, (i) => 'line ${i + 1} content');
    final text = lines.join('\n');
    for (final code in [true, false]) {
      testWidgets(
        'viewer ${code ? 'code' : 'text'} selection survives scroll',
        (tester) async {
          await _pump(
            tester,
            KitViewer(
              name: code ? 'sample.dart' : 'notes.txt',
              source: KitViewerSource(
                code
                    ? KitViewerContent.code(text, language: 'dart')
                    : KitViewerContent.text(text),
              ),
              showHeader: false,
            ),
            size: const Size(320, 220),
          );
          final firstLine = find.byKey(const ValueKey('kit-code-line-1'));
          final thirdLine = find.byKey(const ValueKey('kit-code-line-3'));
          final lastLine = find.byKey(const ValueKey('kit-code-line-60'));
          expect(firstLine, findsOneWidget);
          expect(thirdLine, findsOneWidget);
          expect(lastLine, findsNothing);

          final first = tester.getRect(firstLine);
          await _longPressAt(tester, Offset(first.left + 1, first.center.dy));
          expect(tester.takeException(), isNull);

          final third = tester.getRect(thirdLine);
          await _dragEndHandle(
            tester,
            Offset(third.right + 2, third.bottom - 1),
          );
          expect(tester.takeException(), isNull);

          await _scrollToBottom(tester, find.byType(KitViewer));
          expect(tester.takeException(), isNull);
          expect(firstLine, findsNothing);
          expect(lastLine, findsOneWidget);

          if (_handleFinders(tester).isNotEmpty) {
            await _dragEndHandle(
              tester,
              Offset(
                tester.getRect(lastLine).right + 2,
                tester.getRect(lastLine).bottom - 1,
              ),
            );
          }
          expect(tester.takeException(), isNull);
          expect(lastLine, findsOneWidget);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  });
}
