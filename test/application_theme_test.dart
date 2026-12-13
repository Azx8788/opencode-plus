import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencode_mobile/background/live_background.dart';
import 'package:opencode_mobile/domain/models.dart';
import 'package:opencode_mobile/domain/settings_scope.dart';
import 'package:opencode_mobile/l10n/app_localizations.dart';
import 'package:opencode_mobile/state/app_fonts.dart';
import 'package:opencode_mobile/state/app_preferences.dart';
import 'package:opencode_mobile/state/application_theme.dart';
import 'package:opencode_mobile/state/connection.dart';
import 'package:opencode_mobile/state/profiles.dart';
import 'package:opencode_mobile/ui/app_font_theme.dart';
import 'package:opencode_mobile/ui/app_theme.dart';
import 'package:opencode_mobile/ui/app_visuals.dart';
import 'package:opencode_mobile/ui/application_theme_design.dart';
import 'package:opencode_mobile/ui/application_themes.dart';
import 'package:opencode_mobile/ui/kit/glass/lucent.dart';
import 'package:opencode_mobile/ui/kit/kit.dart';
import 'package:opencode_mobile/ui/kit/style/kit_style.dart';
import 'package:opencode_mobile/ui/kit/style/kit_style_theme.dart';
import 'package:opencode_mobile/ui/screens/chat_screen.dart';
import 'package:opencode_mobile/ui/screens/settings/app_font_screen.dart';
import 'package:opencode_mobile/ui/screens/settings/application_theme_screen.dart';
import 'package:opencode_mobile/ui/screens/settings_screen.dart';
import 'package:opencode_mobile/ui/search/search_index.dart';
import 'package:opencode_mobile/ui/theme_claude.dart';
import 'package:opencode_mobile/ui/theme_lucent.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _active = ApplicationThemeSettings(mode: VisualMode.applicationTheme);
const _lucent = ApplicationThemeSettings(
  mode: VisualMode.applicationTheme,
  theme: ApplicationThemeId.lucent,
);
const _legacyEffects = KitEffects(
  surfaceStyle: KitSurfaceStyle.signal,
  liveBackground: true,
  activityGlow: true,
  fineTune: KitFineTune(corners: KitCorners.sharp, density: KitDensity.compact),
);

class _RefusingPreferences extends InMemorySharedPreferencesStore {
  _RefusingPreferences() : super.empty();
  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      key.endsWith(ApplicationThemeSettings.preferenceKey)
      ? false
      : super.setValue(valueType, key, value);
}

Widget _host(
  AppPreferencesStore prefs,
  Widget child, {
  Locale locale = const Locale('en'),
  double scale = 1,
}) => ListenableBuilder(
  listenable: prefs,
  builder: (context, _) {
    final visuals = AppVisuals.resolve(prefs.value, 'ImportedAppFont_probe');
    return MaterialApp(
      theme: visuals.light,
      darkTheme: visuals.dark,
      themeMode: visuals.mode,
      themeAnimationDuration: Duration.zero,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: AppVisualScope(visuals: visuals, child: child!),
      ),
      home: child,
    );
  },
);

MessageWithParts _message(String id, String role, String text) =>
    MessageWithParts(
      info: MessageInfo(id: id, sessionID: 'local', role: role),
      parts: [Part(id: '$id-text', type: 'text', text: text, ended: true)],
    );

List<String?> _families(WidgetTester tester, String phrase) {
  final found = <String?>[];
  void visit(InlineSpan span, String? inherited) {
    if (span is! TextSpan) return;
    final family = span.style?.fontFamily ?? inherited;
    if (span.text?.contains(phrase) ?? false) found.add(family);
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, family);
    }
  }

  for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
    visit(text.text, null);
  }
  return found;
}

Future<void> _fonts() async {
  for (final (family, path) in [
    ('AppSans', 'assets/fonts/geist/Geist-Variable.ttf'),
    ('AppMono', 'assets/fonts/geist/GeistMono-Variable.ttf'),
    ('AppPhosphorRegular', 'assets/fonts/phosphor/Phosphor.ttf'),
    (
      ApplicationThemeDesign.sans,
      'assets/fonts/noto-sans-sc/NotoSansSC-Variable.ttf',
    ),
    (
      ApplicationThemeDesign.serif,
      'assets/fonts/noto-serif-sc/NotoSerifSC-Variable.ttf',
    ),
  ]) {
    final loader = FontLoader(family)
      ..addFont(
        Future.value(ByteData.sublistView(await File(path).readAsBytes())),
      );
    await loader.load();
  }
  // Android supplies sans-serif CJK fallback. The headless Linux engine needs
  // that family registered explicitly, separately from Geist's own face.
  final fallback = File('assets/fonts/noto-sans-sc/NotoSansSC-Variable.ttf');
  await (FontLoader('sans-serif')..addFont(
        Future.value(ByteData.sublistView(await fallback.readAsBytes())),
      ))
      .load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);

  test(
    'switching profiles preserves Appearance and survives a restart',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = AppPreferencesStore.forPreferences(prefs);
      await store.setAppearance(AppAppearance.saver);
      await store.setThemePack(ThemePackId.dracula);
      await store.setAccent('violet');
      await store.setTextSize(KitTextSize.large);
      await store.setEffects(_legacyEffects);
      final fonts = AppFontStore(prefs);
      addTearDown(fonts.dispose);
      await fonts.select(AppFontPreset.monospace.name);
      final before = {for (final key in prefs.getKeys()) key: prefs.get(key)};
      final chosen = _active.copyWith(
        brightness: ApplicationThemeBrightness.system,
        textSize: KitTextSize.small,
        motion: KitMotionLevel.off,
        haptics: false,
      );
      await store.setApplicationTheme(chosen);
      final switched = chosen.copyWith(theme: ApplicationThemeId.lucent);
      await store.setApplicationTheme(switched);
      for (final entry in before.entries) {
        expect(prefs.get(entry.key), entry.value);
      }
      final visuals = AppVisuals.resolve(store.value, fonts.value.family);
      expect(visuals.mode, ThemeMode.system);
      expect(visuals.textSize, KitTextSize.small);
      expect(visuals.effects, chosen.effects);
      expect(AppFontTheme.familyOf(visuals.light), isNull);
      expect(visuals.light.scaffoldBackgroundColor, LucentTheme.light.ground);
      SharedPreferences.setMockInitialValues({
        for (final key in prefs.getKeys()) key: prefs.get(key)!,
      });
      final restarted = AppPreferencesStore.forPreferences(
        await SharedPreferences.getInstance(),
      );
      expect(restarted.value.applicationTheme, switched);
      await restarted.setApplicationTheme(
        switched.copyWith(mode: VisualMode.appearance),
      );
      final restored = AppVisuals.resolve(restarted.value, fonts.value.family);
      expect(restored.mode, ThemeMode.dark);
      expect(restored.textSize, KitTextSize.large);
      expect(restored.effects.saver, isTrue);
      expect(restarted.value.effects.surfaceStyle, KitSurfaceStyle.signal);
      expect(AppFontTheme.familyOf(restored.dark), 'monospace');
      expect(
        restarted.value.applicationTheme.brightness,
        ApplicationThemeBrightness.system,
      );
    },
  );

  test('a refused write never changes the active owner', () async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = _RefusingPreferences();
    final prefs = await SharedPreferences.getInstance();
    final store = AppPreferencesStore.forPreferences(prefs);
    await expectLater(
      store.setApplicationTheme(_lucent),
      throwsA(isA<SettingsFailure>()),
    );
    expect(store.value.applicationTheme.enabled, isFalse);
    expect(prefs.get(ApplicationThemeSettings.preferenceKey), isNull);
  });

  test('unknown and malformed theme records safely keep Appearance', () {
    for (final raw in [
      null,
      'broken',
      '[]',
      '{"mode":"applicationTheme","theme":"future"}',
      '{"mode":"applicationTheme","theme":"lucent"}',
      _lucent.encode().replaceFirst('lucent', 'missing'),
      _lucent.encode().replaceFirst('true', 'null'),
    ]) {
      expect(ApplicationThemeSettings.decode(raw).enabled, isFalse);
    }
  });

  for (final profile in [_active, _lucent]) {
    test(
      '${profile.theme.name}: legacy writes cannot leak; text is readable',
      () async {
        SharedPreferences.setMockInitialValues({});
        final store = AppPreferencesStore.forPreferences(
          await SharedPreferences.getInstance(),
        );
        await store.setApplicationTheme(profile);
        for (final style in KitSurfaceStyle.values) {
          await store.setEffects(_legacyEffects.copyWith(surfaceStyle: style));
          await store.setAppearance(AppAppearance.saver);
          await store.setTextSize(KitTextSize.smallest);
          await store.setThemePack(ThemePackId.dynamic);
          await store.setAccent('pink');
          final visuals = AppVisuals.resolve(
            store.value,
            'ImportedAppFont_probe',
          );
          expect(visuals.mode, ThemeMode.light);
          expect(visuals.textSize, KitTextSize.normal);
          expect(visuals.effects, _active.effects);
          expect(
            visuals.dark.scaffoldBackgroundColor,
            profile == _lucent
                ? LucentTheme.dark.ground
                : ClaudeTheme.dark.ground,
          );
          for (final theme in [visuals.light, visuals.dark]) {
            final r = ThemeRoles.resolve(theme);
            expect(r, applicationThemeRoles(profile.theme, theme.brightness));
            expect(
              contrastRatio(r.onAccent, r.accent),
              greaterThanOrEqualTo(4.5),
            );
            for (final ground in [
              r.ground,
              r.surface1,
              r.surface2,
              r.surface3,
              r.attentionFill,
              r.attentionSurface,
            ]) {
              for (final text in [
                r.text1,
                r.text2,
                r.text3,
                r.success,
                r.codeType,
                r.codeString,
                r.codeKeyword,
              ]) {
                expect(contrastRatio(text, ground), greaterThanOrEqualTo(4.5));
              }
            }
          }
        }
      },
    );

    testWidgets(
      '${profile.theme.name}: real transcript fonts, old style and glass are held',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final store = AppPreferencesStore.forPreferences(
          await SharedPreferences.getInstance(),
        );
        await store.setApplicationTheme(profile);
        GlassChoiceStore.choice.value = KitGlassChoice.strong;
        addTearDown(() => GlassChoiceStore.choice.value = KitGlassChoice.off);
        await tester.pumpWidget(
          _host(
            store,
            KitEffectsScope(
              effects: _legacyEffects,
              child: kitStyleTheme(
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: Column(
                      children: [
                        Builder(
                          builder: (context) {
                            if (store.value.applicationTheme.enabled) {
                              expect(
                                KitStyles.styleOf(context),
                                KitSurfaceStyle.solid,
                              );
                              expect(
                                KitTokens.of(context).composerRadius,
                                profile == _lucent ? 26 : 28,
                              );
                              expect(
                                KitTokens.of(context).gutter,
                                profile == _lucent ? 16 : 20,
                              );
                              expect(KitFrost.strengthOf(context), isNull);
                            }
                            return const KitText(
                              'Title probe',
                              role: KitTextRole.largeTitle,
                            );
                          },
                        ),
                        debugConversationTranscript(
                          messages: [
                            _message('user', 'user', 'Prompt probe'),
                            _message(
                              'assistant',
                              'assistant',
                              'Answer probe `InlineProbe`\n\n```dart\nFencedProbe\n```',
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        final voice = profile == _lucent
            ? ApplicationThemeDesign.sans
            : ApplicationThemeDesign.serif;
        expect(_families(tester, 'Title probe'), [voice]);
        expect(_families(tester, 'Answer probe'), [voice]);
        expect(_families(tester, 'Prompt probe'), [
          profile == _lucent ? ApplicationThemeDesign.sans : 'AppSans',
        ]);
        expect(_families(tester, 'InlineProbe'), ['AppMono']);
        expect(_families(tester, 'FencedProbe'), ['AppMono']);
        expect(tester.takeException(), isNull);
        await store.setApplicationTheme(
          _active.copyWith(mode: VisualMode.appearance),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        expect(_families(tester, 'Answer probe'), ['ImportedAppFont_probe']);
      },
    );
  }
  testWidgets(
    'theme page, old Appearance and font routes respect the same owner',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final profile = ProfileStore(prefs: prefs);
      final store = profile.appPreferences;
      final controller = ConnectionController(
        profile,
        isIsolated: true,
        backgroundLive: BackgroundLiveController(
          preferences: prefs,
          invoke: (method, [args]) async => const {},
        ),
      );
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final scope = SearchScope(controller: controller);
      expect(
        searchEntries(
          lookupAppLocalizations(const Locale('en')),
          scope,
          '应用主题',
        ).map((e) => e.id),
        contains('settings-application-theme'),
      );
      await tester.pumpWidget(
        _host(store, ApplicationThemeScreen(preferences: store)),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('visual-mode-theme')),
        220,
      );
      await tester.tap(find.byKey(const ValueKey('visual-mode-theme')));
      await tester.pumpAndSettle();
      expect(store.value.applicationTheme.enabled, isTrue);
      expect(store.value.applicationTheme.theme, ApplicationThemeId.claude);
      final lucent = find.byKey(const ValueKey('visual-mode-lucent'));
      await tester.ensureVisible(lucent);
      await tester.tap(lucent);
      await tester.pumpAndSettle();
      expect(store.value.applicationTheme.theme, ApplicationThemeId.lucent);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('theme-brightness-dark')),
        220,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('theme-brightness-dark')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('theme-brightness-dark')));
      await tester.pumpAndSettle();
      expect(
        store.value.applicationTheme.brightness,
        ApplicationThemeBrightness.dark,
      );
      await tester.pumpWidget(
        _host(store, AppearanceSettingsScreen(controller: controller)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ApplicationThemeHeldScreen), findsOneWidget);
      expect(find.textContaining('Lucent is active'), findsOneWidget);
      expect(find.byKey(const ValueKey('appearance-settings')), findsNothing);
      await tester.pumpWidget(
        _host(
          store,
          AppFontScreen(store: profile.appFonts, preferences: store),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-font-import')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('restore-appearance')));
      await tester.pumpAndSettle();
      expect(store.value.applicationTheme.enabled, isFalse);
      expect(find.byKey(const ValueKey('app-font-import')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final profile in [_lucent, _active]) {
    testWidgets(
      '${profile.theme.name}: Chinese screens and large text fit with bundled fonts',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final store = AppPreferencesStore.forPreferences(prefs);
        final controller = ConnectionController(
          ProfileStore(prefs: prefs),
          isIsolated: true,
          backgroundLive: BackgroundLiveController(
            preferences: prefs,
            invoke: (method, [args]) async => const {},
          ),
        );
        addTearDown(controller.dispose);
        final text = TextEditingController(text: '帮我梳理下一步');
        final focus = FocusNode();
        addTearDown(text.dispose);
        addTearDown(focus.dispose);
        final boundary = GlobalKey();
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        for (final (name, dark, page) in <(String, bool, Widget)>[
          (
            'settings',
            false,
            SettingsGroupScreen(
              controller: controller,
              group: SettingsGroup.thisApp,
            ),
          ),
          ('theme', false, ApplicationThemeScreen(preferences: store)),
          (
            'conversation',
            false,
            KitScreen(
              topBar: KitTopBar(
                title: '项目计划',
                exit: KitTopBarExit.back,
                actions: [
                  KitAction(
                    label: '搜索',
                    icon: AppIconography.search,
                    onPressed: () {},
                  ),
                  KitAction(
                    label: '更多',
                    icon: AppIconography.more,
                    onPressed: () {},
                  ),
                ],
              ),
              body: KitComposer.layer(
                body: Builder(
                  builder: (context) => SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      20,
                      16 + KitFrostHeader.topClearanceOf(context),
                      20,
                      KitScreen.endPadding(context),
                    ),
                    child: debugConversationTranscript(
                      messages: [
                        _message('u1', 'user', '帮我看看这个项目，从哪里开始？'),
                        _message(
                          'a1',
                          'assistant',
                          '先把最重要的一步写清楚。\n\n我会从项目结构开始，了解已有页面，再逐步完善功能。\n\n### 一起完成的小目标\n\n1. 梳理页面与数据。\n2. 实现一个可以运行的版本。\n3. 检查结果，再继续迭代。\n\n先运行 `flutter test`，确认当前测试通过。\n\n```dart\nvoid main() {\n  runApp(const MyApp());\n}\n```',
                        ),
                        _message('u2', 'user', '帮我列出需要检查的文件。'),
                        _message(
                          'a2',
                          'assistant',
                          '### 从应用入口开始\n\n打开 `lib/main.dart`，找到应用的入口和页面路由。\n\n接着查看设置页，确认主题、字号和字体在哪一层生效。',
                        ),
                      ],
                    ),
                  ),
                ),
                composer: KitComposer(
                  controller: text,
                  focusNode: focus,
                  hint: '写下你的想法…',
                  onSend: () {},
                  onTools: () {},
                ),
              ),
            ),
          ),
          (
            'dark',
            true,
            SettingsGroupScreen(
              controller: controller,
              group: SettingsGroup.thisApp,
            ),
          ),
        ]) {
          await store.setApplicationTheme(
            profile.copyWith(
              brightness: dark
                  ? ApplicationThemeBrightness.dark
                  : ApplicationThemeBrightness.light,
            ),
          );
          await tester.pumpWidget(
            _host(
              store,
              RepaintBoundary(key: boundary, child: page),
              locale: const Locale('zh'),
            ),
          );
          await tester.pumpAndSettle();
          if (profile == _lucent && name == 'conversation') {
            await tester.drag(
              find.byType(SingleChildScrollView).first,
              const Offset(0, -92),
            );
            await tester.pumpAndSettle();
            expect(find.byType(LucentScrollEdge), findsOneWidget);
            expect(
              tester
                  .widget<ColoredBox>(
                    find.byKey(const ValueKey('kit-composer-band')),
                  )
                  .color
                  .a,
              1,
            );
          }
          expect(tester.takeException(), isNull, reason: name);
          await tester.runAsync(() async {
            final image =
                await (boundary.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage(pixelRatio: 1);
            try {
              final png = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await Directory('build/qa').create(recursive: true);
              await File(
                'build/qa/application-theme-${profile == _lucent ? 'lucent-' : ''}$name.png',
              ).writeAsBytes(png!.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
        }
        await tester.binding.setSurfaceSize(const Size(320, 720));
        await tester.pumpWidget(
          _host(
            store,
            ApplicationThemeScreen(preferences: store),
            locale: const Locale('zh'),
            scale: 2.5,
          ),
        );
        await tester.pumpAndSettle();
        for (var i = 0; i < 12; i++) {
          await tester.drag(
            find.byKey(const ValueKey('application-theme-settings')),
            const Offset(0, -480),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'large text section $i',
          );
        }
      },
    );
  }
}
