import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/state/app_fonts.dart';
import 'package:opencode_mobile/state/profiles.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/screens/settings/app_font_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('font selection does not resize text or change Appearance', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'oc.textSize': 'large',
      AppFontStore.preferenceKey: jsonEncode({
        'selected': 'serif',
        'fonts': [],
        'scales': {'serif': 1.4, 'defaultFont': 0.9},
      }),
    });
    final prefs = await SharedPreferences.getInstance();
    final size = ProfileStore(prefs: prefs).textSize;
    expect(size, KitTextSize.large);
    final fonts = AppFontStore(prefs);
    addTearDown(fonts.dispose);
    final textSize = ValueNotifier(size);
    addTearDown(textSize.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late double scaled;
    await tester.pumpWidget(
      ValueListenableBuilder<AppFontLibrary>(
        valueListenable: fonts,
        builder: (_, library, _) => MaterialApp(
          theme: AppTheme.light(null, null, library.family),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const _Android14Curve()),
            child: KitText.appScale(size: textSize, max: 3, child: child!),
          ),
          home: Builder(
            builder: (context) {
              scaled = MediaQuery.textScalerOf(context).scale(16);
              return AppFontScreen(store: fonts, pickFonts: () async => []);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(fonts.value.family, 'serif');
    expect(scaled, closeTo(16 * 2 * size.factor, 0.01));
    expect(find.byKey(const ValueKey('app-font-scale')), findsNothing);
    final defaultFont = find.byKey(const ValueKey('app-font-defaultFont'));
    await tester.scrollUntilVisible(defaultFont, 150);
    await tester.tap(defaultFont);
    await tester.pumpAndSettle();
    expect(fonts.value.family, isNull);
    expect(scaled, closeTo(16 * 2 * size.factor, 0.01));
    expect(prefs.getString('oc.textSize'), 'large');
    textSize.value = KitTextSize.normal;
    await tester.pumpAndSettle();
    expect(scaled, closeTo(16 * 2, 0.01));
  });

  testWidgets('large text on Android 14 keeps the scale the phone set', (
    tester,
  ) async {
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

/// Android 14's 200% curve: sp to dp, linear from zero to its first point.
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
