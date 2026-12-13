import 'dart:async';

import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../../state/app_preferences.dart';
import '../../../state/application_theme.dart';
import '../../app_theme.dart';
import '../../application_theme_design.dart';
import '../../application_themes.dart';
import '../../kit/glass/lucent.dart';
import '../../kit/kit.dart';

class ApplicationThemeWords {
  const ApplicationThemeWords(this.zh);
  factory ApplicationThemeWords.of(BuildContext context) =>
      ApplicationThemeWords(
        Localizations.localeOf(context).languageCode == 'zh',
      );
  final bool zh;
  String get title => zh ? '应用主题' : 'App theme';
  String name(ApplicationThemeId id) => switch (id) {
    ApplicationThemeId.claude => zh ? 'Claude 主题' : 'Claude theme',
    ApplicationThemeId.lucent => zh ? '澄光' : 'Lucent',
  };
  String get appearance => zh ? '外观' : 'Appearance';
  String get paused => zh ? '已暂停' : 'Paused';
  String get off => zh ? '未启用' : 'Not in use';
  String get useAppearance => zh ? '切换到外观' : 'Use Appearance';
  String held(ApplicationThemeId id) => zh
      ? '正在使用「${name(id)}」。外观和应用字体已暂停，原设置已保留。请在应用主题中调整明暗、字号和动画。'
      : '${name(id)} is active. Appearance and app fonts are paused. Your choices are saved. Adjust brightness, text size and motion in App theme.';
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
      final brightness = switch (value.brightness) {
        ApplicationThemeBrightness.system => MediaQuery.platformBrightnessOf(
          context,
        ),
        ApplicationThemeBrightness.light => Brightness.light,
        ApplicationThemeBrightness.dark => Brightness.dark,
      };
      return KitScreen(
        topBar: KitTopBar(title: words.title),
        width: KitScreenWidth.reading,
        body: ListView(
          key: const ValueKey('application-theme-settings'),
          padding: KitScreen.padding(context),
          children: [
            KitText(
              words.zh
                  ? '选择主题后，外观和应用字体会暂停。切回外观即可恢复原设置。'
                  : 'A theme pauses your custom appearance and fonts. Choose Appearance to restore them.',
              role: KitTextRole.secondary,
            ),
            SizedBox(height: kit.space4),
            IgnorePointer(
              ignoring: _saving,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KitRowGroup(
                    margin: EdgeInsets.zero,
                    children: [
                      KitRow(
                        key: const ValueKey('visual-mode-appearance'),
                        leading: KitRow.icon(
                          context,
                          AppIconography.appearance,
                        ),
                        title: words.appearance,
                        supporting: TextSpan(
                          text: words.zh
                              ? '自定义配色、布局与字体'
                              : 'Your colours, layout and fonts',
                        ),
                        supportingMaxLines: 3,
                        trailing: Padding(
                          padding: const EdgeInsetsDirectional.only(end: 12),
                          child: _SelectionMark(selected: !value.enabled),
                        ),
                        selected: !value.enabled,
                        onTap: () => unawaited(
                          _save(value.copyWith(mode: VisualMode.appearance)),
                        ),
                      ),
                    ],
                  ),
                  for (final id in [
                    ApplicationThemeId.lucent,
                    ApplicationThemeId.claude,
                  ]) ...[
                    SizedBox(height: kit.space3),
                    _ThemePreview(
                      id: id,
                      brightness: brightness,
                      selected: value.enabled && value.theme == id,
                      onTap: () => unawaited(
                        _save(
                          value.copyWith(
                            mode: VisualMode.applicationTheme,
                            theme: id,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (_failed)
              KitNotice(
                message: copy.effectsSaveFailed,
                tone: AppStatusTone.failure,
              ),
            if (value.enabled) ...[
              KitSectionLabel.inline(words.zh ? '明暗' : 'Brightness'),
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
              KitSectionLabel.inline(copy.textSizeTitle),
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
              KitSectionLabel.inline(words.zh ? '动画' : 'Motion'),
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
              KitText(switch (value.theme) {
                ApplicationThemeId.lucent =>
                  words.zh
                      ? '澄光使用内置 Noto Sans SC，代码使用等宽字体。系统文字缩放和减少动画仍然生效。'
                      : 'Lucent uses bundled Noto Sans SC and monospace code. System text scaling and reduced motion still apply.',
                ApplicationThemeId.claude =>
                  words.zh
                      ? '标题与回答使用内置 Noto Serif SC，代码使用等宽字体。系统文字缩放和减少动画仍然生效。'
                      : 'Titles and answers use bundled Noto Serif SC, code stays monospace. System text scaling and reduced motion still apply.',
              }, role: KitTextRole.secondary),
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
    child: KitSegmented<T>(
      semanticsLabel: label,
      selected: selected,
      segments: [
        for (final v in values)
          KitSegment(
            key: ValueKey('$keyName-${v.name}'),
            value: v,
            label: labelOf(v),
          ),
      ],
      onChanged: (v) => unawaited(onSelected(v)),
    ),
  );
}

class _SelectionMark extends StatelessWidget {
  const _SelectionMark({required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final r = KitTokens.of(context).roles;
    return SizedBox.square(
      dimension: 24,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected ? r.accent : null,
          border: selected ? null : Border.all(color: r.text3),
        ),
        child: selected
            ? Icon(AppIconography.check, size: 16, color: r.onAccent)
            : null,
      ),
    );
  }
}

class _ThemePreview extends StatelessWidget {
  const _ThemePreview({
    required this.id,
    required this.brightness,
    required this.selected,
    required this.onTap,
  });
  final ApplicationThemeId id;
  final Brightness brightness;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final words = ApplicationThemeWords.of(context);
    final theme = buildApplicationTheme(id, brightness);
    final r = ThemeRoles.resolve(theme);
    final tokens = theme.extension<KitTokens>()!;
    final lucent = id == ApplicationThemeId.lucent;
    final radius = BorderRadius.circular(tokens.cardRadius);
    final description = lucent
        ? (words.zh ? '冷灰底色 · 无衬线' : 'Cool grey · Sans')
        : (words.zh ? '暖象牙纸面 · 宋体' : 'Ivory paper · Serif');
    return Theme(
      data: theme,
      child: KitEffectsScope(
        effects: const ApplicationThemeSettings().effects,
        child: KitTappable(
          tappableKey: ValueKey(
            lucent ? 'visual-mode-lucent' : 'visual-mode-theme',
          ),
          label: '${words.name(id)}, $description',
          selected: selected,
          onTap: onTap,
          shape: KitShape.card,
          child: ExcludeSemantics(
            child: Container(
              key: ValueKey('${id.name}-theme-preview'),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: r.ground, borderRadius: radius),
              foregroundDecoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: selected ? r.accent : r.hairline,
                  width: selected ? 1.5 : 1,
                ),
              ),
              child: Stack(
                children: [
                  if (lucent) const Positioned.fill(child: LucentAir()),
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: KitText(
                                words.name(id),
                                role: KitTextRole.title,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _SelectionMark(selected: selected),
                          ],
                        ),
                        KitText(description, role: KitTextRole.caption),
                        const SizedBox(height: 12),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: lucent ? r.surface1 : r.surface3,
                              borderRadius: BorderRadius.circular(
                                tokens.bubbleCorner,
                              ),
                            ),
                            child: KitText(
                              words.zh ? '下一步做什么？' : 'What’s next?',
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ApplicationThemeProse(
                          child: KitText(
                            words.zh
                                ? '先看看刚改过的文件。'
                                : 'Let’s review the changed files.',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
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
          KitText(words.held(widget.preferences.value.applicationTheme.theme)),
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
