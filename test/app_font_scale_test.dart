import 'dart:async';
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

  const customID = '0123456789abcdef0123456789abcdef';
  Future<void> saveCustomFace() => prefs.setString(
    AppFontStore.preferenceKey,
    jsonEncode({
      'selected': customID,
      'fonts': [
        {'id': customID, 'name': 'Saved.ttf'},
      ],
      'scales': {customID: 1.4},
    }),
  );

  for (final corrupt in [false, true]) {
    test(
      'an unavailable face does not resize the fallback (corrupt=$corrupt)',
      () async {
        await saveCustomFace();
        final file = File('${private.path}/$customID.font');
        if (corrupt) await file.writeAsBytes([0, 1, 2]);
        final store = await open();
        expect(store.value.family, isNull);
        expect(store.value.unavailable, contains(customID));
        expect(store.value.scale, 1);
        expect(
          jsonDecode(
            prefs.getString(AppFontStore.preferenceKey)!,
          )['scales'][customID],
          1.4,
        );
        // Recovering the face restores its own saved size without re-entering it.
        await File('assets/fonts/geist/GeistMono-Variable.ttf').copy(file.path);
        await store.select(customID);
        expect(store.value.family, isNotNull);
        expect(store.value.scale, 1.4);
      },
    );
  }

  test('a cold start applies compensation only after registration', () async {
    await saveCustomFace();
    await File(
      'assets/fonts/geist/GeistMono-Variable.ttf',
    ).copy('${private.path}/$customID.font');
    final registering = Completer<void>();
    final release = Completer<void>();
    final store = AppFontStore(
      prefs,
      directory: () async => private,
      validate: (_) async => true,
      register: (_, _) {
        registering.complete();
        return release.future;
      },
    );
    addTearDown(store.dispose);
    expect(store.value.scale, 1);
    await registering.future;
    expect(store.value.family, isNull);
    expect(store.value.scale, 1);
    release.complete();
    await store.ready;
    expect(store.value.family, isNotNull);
    expect(store.value.scale, 1.4);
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

  testWidgets('large text on Android 14 keeps the scale the phone set', (
    tester,
  ) async {
    // At 200 % a 1 sp glyph is drawn 2 dp tall and a 20 sp line 34 dp. The
    // root and the large-text thresholds read the phone's own 2.0, not the
    // 1.7 a body-size probe answers.
    const curve = _Android14Curve();
    expect(KitText.appScaler(curve, max: 3).scale(20), closeTo(40, 1e-9));
    late double layout;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: curve),
        child: Builder(
          builder: (context) {
            layout = KitText.layoutScale(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(layout, closeTo(2, 1e-9));
  });
}

/// Android 14's font scale curve at 200 % (FontScaleConverterFactory): sp to
/// dp, straight from zero below its first point.
class _Android14Curve extends TextScaler {
  const _Android14Curve();

  static const List<double> _sp = [0, 8, 10, 12, 14, 18, 20, 24, 30, 100];
  static const List<double> _dp = [0, 16, 20, 24, 26, 30, 34, 36, 38, 100];

  @override
  double scale(double fontSize) {
    for (var i = 1; i < _sp.length; i++) {
      if (fontSize <= _sp[i]) {
        final t = (fontSize - _sp[i - 1]) / (_sp[i] - _sp[i - 1]);
        return _dp[i - 1] + t * (_dp[i] - _dp[i - 1]);
      }
    }
    return fontSize;
  }

  @override
  double get textScaleFactor => 2;
}
