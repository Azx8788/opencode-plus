import 'dart:async';

import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../../state/app_preferences.dart';
import '../../../state/application_theme.dart';
import '../../app_theme.dart';
import '../../application_theme_design.dart';
import '../../kit/kit.dart';
import '../../theme_claude.dart';

class ApplicationThemeWords {
  const ApplicationThemeWords(this.zh);
  factory ApplicationThemeWords.of(BuildContext context) =>
      ApplicationThemeWords(
        Localizations.localeOf(context).languageCode == 'zh',
      );
  final bool zh;
  String get title => zh ? '应用主题' : 'App theme';
  String get name => zh ? 'Claude主题' : 'Claude theme';
  String get appearance => zh ? '外观' : 'Appearance';
  String get paused => zh ? '已暂停' : 'Paused';
  String get off => zh ? '未启用' : 'Not in use';
  String get useAppearance => zh ? '切换到外观' : 'Use Appearance';
  String get held => zh
      ? '正在使用Claude主题。外观、玻璃效果和应用字体已暂停，原设置已保留。明暗、字号和动画请在应用主题中调整。'
      : 'Claude theme is active. Appearance, glass effects and app fonts are paused; your choices are kept. Adjust brightness, text size and motion in App theme.';
}

/// An explicit choice of visual owner. Each profile keeps its own comfort
/// controls, so even stale Appearance routes cannot modify the active theme.
class ApplicationThemeScreen extends StatefulWidget {
  const ApplicationThemeScreen({super.key, required this.preferences});
  final AppPreferencesStore preferences;

  @override
  State<ApplicationThemeScreen> createState() => _ApplicationThemeScreenState();
}

class _ApplicationThemeScreenState extends State<ApplicationThemeScreen> {
  bool _saving = false;
  bool _failed = false;

  Future<void> _save(ApplicationThemeSettings next) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.preferences.setApplicationTheme(next);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.preferences,
    builder: (context, _) {
      final value = widget.preferences.value.applicationTheme;
      final words = ApplicationThemeWords.of(context);
      final copy = AppLocalizations.of(context);
      final kit = KitTokens.of(context);
      final gap = SizedBox(height: kit.sectionGap);
      return KitScreen(
        topBar: KitTopBar(title: words.title),
        width: KitScreenWidth.reading,
        body: ListView(
          key: const ValueKey('application-theme-settings'),
          padding: KitScreen.padding(context),
          children: [
            KitText(
              words.zh
                  ? '选择一套完整的界面。'
                  : 'A considered look, from page to reply.',
              role: KitTextRole.title,
            ),
            SizedBox(height: kit.space3),
            KitText(
              words.zh
                  ? '应用主题与外观二选一，分别保存。主题的字体、配色和版式统一生效。'
                  : 'App theme and Appearance are separate choices. A theme owns its typography, palette and layout.',
              role: KitTextRole.secondary,
            ),
            gap,
            _ThemePreview(
              brightness: switch (value.brightness) {
                ApplicationThemeBrightness.system =>
                  MediaQuery.platformBrightnessOf(context),
                ApplicationThemeBrightness.light => Brightness.light,
                ApplicationThemeBrightness.dark => Brightness.dark,
              },
            ),
            SizedBox(height: kit.space4),
            IgnorePointer(
              ignoring: _saving,
              child: KitChoiceList<VisualMode>.single(
                semanticsLabel: words.title,
                selected: value.mode,
                onSelected: (mode) =>
                    unawaited(_save(value.copyWith(mode: mode))),
                choices: [
                  KitChoice(
                    key: const ValueKey('visual-mode-appearance'),
                    value: VisualMode.appearance,
                    title: words.appearance,
                    supporting: words.zh
                        ? '使用自定义外观与应用字体'
                        : 'Use your custom appearance and app font',
                  ),
                  KitChoice(
                    key: const ValueKey('visual-mode-theme'),
                    value: VisualMode.applicationTheme,
                    title: words.name,
                    supporting: words.zh
                        ? '暖象牙纸面 · 宋体标题与回答 · 墨色操作'
                        : 'Ivory paper · Serif titles and answers · Ink actions',
                  ),
                ],
              ),
            ),
            if (_failed)
              KitNotice(
                message: copy.effectsSaveFailed,
                tone: AppStatusTone.failure,
              ),
            if (value.enabled) ...[
              gap,
              KitText(words.held, role: KitTextRole.secondary),
              gap,
              KitSectionLabel(words.zh ? '明暗' : 'Brightness'),
              _choices<ApplicationThemeBrightness>(
                keyName: 'theme-brightness',
                label: words.zh ? '明暗' : 'Brightness',
                selected: value.brightness,
                values: ApplicationThemeBrightness.values,
                labelOf: (v) => switch (v) {
                  ApplicationThemeBrightness.system =>
                    words.zh ? '跟随系统' : 'System',
                  ApplicationThemeBrightness.light => words.zh ? '浅色' : 'Light',
                  ApplicationThemeBrightness.dark => words.zh ? '深色' : 'Dark',
                },
                onSelected: (v) => _save(value.copyWith(brightness: v)),
              ),
              KitText(
                words.zh
                    ? '浅色遵循参考规范，深色为暖灰适配。'
                    : 'Light follows the reference; dark is a warm-charcoal adaptation.',
                role: KitTextRole.secondary,
              ),
              gap,
              KitSectionLabel(copy.textSizeTitle),
              _choices<KitTextSize>(
                keyName: 'theme-text-size',
                label: copy.textSizeTitle,
                selected: value.textSize,
                values: KitTextSize.values,
                labelOf: (v) => switch (v) {
                  KitTextSize.smallest => copy.textSizeSmallest,
                  KitTextSize.small => copy.textSizeSmall,
                  KitTextSize.normal => copy.textSizeDefault,
                  KitTextSize.large => copy.textSizeLarge,
                },
                onSelected: (v) => _save(value.copyWith(textSize: v)),
              ),
              gap,
              KitSectionLabel(words.zh ? '动画' : 'Motion'),
              _choices<KitMotionLevel>(
                keyName: 'theme-motion',
                label: words.zh ? '动画' : 'Motion',
                selected: value.motion,
                values: const [KitMotionLevel.calm, KitMotionLevel.off],
                labelOf: (v) => v == KitMotionLevel.off
                    ? copy.effectsMotionOff
                    : copy.effectsMotionCalm,
                onSelected: (v) => _save(value.copyWith(motion: v)),
              ),
              gap,
              KitRowGroup(
                margin: EdgeInsets.zero,
                children: [
                  KitSwitchRow(
                    key: const ValueKey('theme-haptics'),
                    title: words.zh ? '振动反馈' : 'Haptic feedback',
                    value: value.haptics,
                    onChanged: _saving
                        ? null
                        : (v) => unawaited(_save(value.copyWith(haptics: v))),
                    disabledReason: _saving
                        ? (words.zh ? '正在保存…' : 'Saving…')
                        : null,
                  ),
                ],
              ),
              gap,
              KitText(
                words.zh
                    ? '字体随主题固定：中文标题与回答使用内置 Noto Serif SC，按钮与标签使用无衬线，代码使用等宽字体。系统文字缩放与减少动画仍然生效。'
                    : 'Typography belongs to the theme: bundled Noto Serif SC for titles and answers, sans for controls, mono for code. System text scaling and reduced motion still apply.',
                role: KitTextRole.secondary,
              ),
            ],
          ],
        ),
      );
    },
  );

  Widget _choices<T extends Enum>({
    required String keyName,
    required String label,
    required T selected,
    required List<T> values,
    required String Function(T) labelOf,
    required Future<void> Function(T) onSelected,
  }) => IgnorePointer(
    ignoring: _saving,
    child: KitChoiceList<T>.single(
      semanticsLabel: label,
      selected: selected,
      choices: [
        for (final v in values)
          KitChoice(
            key: ValueKey('$keyName-${v.name}'),
            value: v,
            title: labelOf(v),
          ),
      ],
      onSelected: (v) => unawaited(onSelected(v)),
    ),
  );
}

class _ThemePreview extends StatelessWidget {
  const _ThemePreview({required this.brightness});
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final words = ApplicationThemeWords.of(context);
    final theme = ClaudeTheme.build(brightness);
    final r = ThemeRoles.resolve(theme);
    return Theme(
      data: theme,
      child: KitEffectsScope(
        effects: const ApplicationThemeSettings().effects,
        child: Container(
          key: const ValueKey('claude-theme-preview'),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: r.ground,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: r.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  // A plain square, not a brand mark or a radial spark.
                  Container(
                    width: 7,
                    height: 7,
                    color: ApplicationThemeDesign.clay,
                  ),
                  const SizedBox(width: 8),
                  const Flexible(
                    child: KitText('OpenCode Plus', role: KitTextRole.caption),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              KitText(
                words.zh ? '把想法，\n慢慢写成作品。' : 'Make room\nfor your next idea.',
                role: KitTextRole.largeTitle,
              ),
              const SizedBox(height: 22),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: r.surface3,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: KitText(words.zh ? '从哪里开始？' : 'Where shall we start?'),
                ),
              ),
              const SizedBox(height: 16),
              ApplicationThemeProse(
                child: KitText(
                  words.zh
                      ? '从一个小问题开始。一起梳理思路，再把下一步写清楚。'
                      : 'Start with one small question. We can untangle the idea, then write the next step together.',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Used by both legacy editors, including search/deep-link entry points.
class ApplicationThemeHeldScreen extends StatefulWidget {
  const ApplicationThemeHeldScreen({
    super.key,
    required this.preferences,
    required this.title,
  });
  final AppPreferencesStore preferences;
  final String title;

  @override
  State<ApplicationThemeHeldScreen> createState() =>
      _ApplicationThemeHeldScreenState();
}

class _ApplicationThemeHeldScreenState
    extends State<ApplicationThemeHeldScreen> {
  bool _saving = false;
  bool _failed = false;

  Future<void> _restore() async {
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.preferences.setApplicationTheme(
        widget.preferences.value.applicationTheme.copyWith(
          mode: VisualMode.appearance,
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = ApplicationThemeWords.of(context);
    final tokens = KitTokens.of(context);
    return KitScreen(
      topBar: KitTopBar(title: widget.title),
      width: KitScreenWidth.reading,
      body: ListView(
        padding: KitScreen.padding(context),
        children: [
          KitText(words.held),
          SizedBox(height: tokens.sectionGap),
          KitButton.primary(
            key: const ValueKey('restore-appearance'),
            label: words.useAppearance,
            working: _saving,
            onPressed: _saving ? null : () => unawaited(_restore()),
          ),
          SizedBox(height: tokens.space3),
          KitButton.secondary(
            label: words.title,
            onPressed: () => unawaited(
              pushKitPage<void>(
                context,
                (_) => ApplicationThemeScreen(preferences: widget.preferences),
              ),
            ),
          ),
          if (_failed)
            KitNotice(
              message: AppLocalizations.of(context).effectsSaveFailed,
              tone: AppStatusTone.failure,
            ),
        ],
      ),
    );
  }
}
