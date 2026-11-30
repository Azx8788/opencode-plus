import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/state/app_fonts.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/screens/settings/app_font_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late Directory private;

  Future<AppFontStore> open() async {
    final store = AppFontStore(
      prefs,
      directory: () async => private,
      validate: (_) async => true,
      register: (_, _) async {},
    );
    addTearDown(store.dispose);
    await store.ready;
    return store;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    private = await Directory.systemTemp.createTemp('app-font-scale-');
    addTearDown(() => private.delete(recursive: true));
  });

  test('a face keeps its own size, across restarts', () async {
    final store = await open();
    expect(store.value.scale, 1);

    await store.setScale('serif', 1.2);
    expect(store.value.scale, 1);
    expect(store.value.selected, 'defaultFont');

    await store.select('serif');
    expect(store.value.scale, 1.2);

    await store.select('defaultFont');
    expect(store.value.scale, 1, reason: 'the default face was never grown');

    // A new store over the same preferences is a restart.
    final reopened = await open();
    expect(reopened.value.scale, 1);
    await reopened.select('serif');
    expect(reopened.value.scale, 1.2);
  });

  test('100 % is the absence of an entry, not a stored one', () async {
    final store = await open();
    await store.setScale('serif', 1.3);
    await store.setScale('serif', 1);
    final saved = jsonDecode(prefs.getString(AppFontStore.preferenceKey)!);
    expect((saved['scales'] as Map).containsKey('serif'), isFalse);
  });

  test('a size outside the offered range is refused, not clamped', () async {
    final store = await open();
    await store.setScale('serif', 1.2);
    for (final bad in [0.5, 2.5, double.nan, double.infinity]) {
      await expectLater(
        store.setScale('serif', bad),
        throwsA(isA<AppFontFailure>()),
      );
    }
    await store.select('serif');
    expect(store.value.scale, 1.2, reason: 'the good value stands');
  });

  test('a face that is not in the library has no size', () async {
    final store = await open();
    await expectLater(
      store.setScale('0123456789abcdef0123456789abcdef', 1.2),
      throwsA(isA<AppFontFailure>()),
    );
  });

  test('a corrupt saved size is dropped, not applied', () async {
    SharedPreferences.setMockInitialValues({
      AppFontStore.preferenceKey: jsonEncode({
        'selected': 'serif',
        'fonts': <Object>[],
        'scales': {'serif': 9.0, 'defaultFont': 'big'},
      }),
    });
    prefs = await SharedPreferences.getInstance();
    final store = await open();
    expect(store.value.scale, 1);
  });

  testWidgets('the settings slider changes the size of the chosen face', (
    tester,
  ) async {
    final store = await open();
    await tester.binding.setSurfaceSize(const Size(390, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppFontScreen(store: store, pickFonts: () async => const []),
      ),
    );
    await tester.pumpAndSettle();

    final slider = find.byKey(const ValueKey('app-font-scale'));
    expect(slider, findsOneWidget);
    // The chosen step is the face's own size: 100 % before anything is set.
    expect(find.text('100%'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('app-font-scale-120')));
    await tester.pumpAndSettle();
    expect(store.value.scale, 1.2);
  });

  testWidgets('the app root multiplies text by the chosen size', (
    tester,
  ) async {
    final size = ValueNotifier(KitTextSize.normal);
    addTearDown(size.dispose);
    late double scaled;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: KitText.appScale(
          size: size,
          max: 3,
          fontFactor: 1.25,
          child: Builder(
            builder: (context) {
              scaled = MediaQuery.textScalerOf(context).scale(16);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(scaled, closeTo(20, 0.01));
  });
}
