import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/kit/style/kit_style_theme.dart';
import 'package:opencode_mobile/ui/screens/chat_screen.dart' as chat;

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

  Future<void> mount(
    WidgetTester tester, {
    required bool compact,
    double width = 390,
    double scale = 1,
    KitSurfaceStyle style = KitSurfaceStyle.solid,
  }) async {
    final size = ValueNotifier(KitTextSize.normal);
    addTearDown(size.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: TextScaler.linear(scale),
          ),
          child: KitText.appScale(
            size: size,
            max: AppTheme.maxTextScale,
            child: KitEffectsScope(
              effects: KitEffects.defaults.copyWith(
                motion: KitMotionLevel.off,
                haptics: false,
                surfaceStyle: style,
              ),
              child: kitStyleTheme(child: child!),
            ),
          ),
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: chat.debugChatStarters(
                starters: const [
                  chat.ChatStarter('Explain this project'),
                  chat.ChatStarter('Find and fix a bug'),
                ],
                onPick: (_) {},
                compact: compact,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the first contextual idea is featured in every surface style', (
    tester,
  ) async {
    for (final style in KitSurfaceStyle.values) {
      await mount(tester, compact: false, style: style);

      final featured = tester.widget<KitChip>(
        find.byKey(const ValueKey('chat-starter-Explain this project')),
      );
      final secondary = tester.widget<KitChip>(
        find.byKey(const ValueKey('chat-starter-Find and fix a bug')),
      );

      expect(find.text('Ways to start'), findsOneWidget);
      expect(featured.tone, KitChipTone.active);
      expect(featured.icon, isNotNull);
      expect(secondary.tone, KitChipTone.neutral);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('compact suggestions save space and fit large text on a phone', (
    tester,
  ) async {
    await mount(tester, compact: true, width: 320, scale: 2);

    expect(find.text('Ways to start'), findsNothing);
    expect(find.byKey(const ValueKey('chat-starters')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
