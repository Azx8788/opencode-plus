import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'effects.dart';

/// The complete theme and the Appearance editor are separate saved profiles.
/// Switching owners never rewrites the inactive profile (including fonts).
enum VisualMode { appearance, applicationTheme }

enum ApplicationThemeId { claude }

enum ApplicationThemeBrightness { system, light, dark }

@immutable
class ApplicationThemeSettings {
  const ApplicationThemeSettings({
    this.mode = VisualMode.appearance,
    this.theme = ApplicationThemeId.claude,
    this.brightness = ApplicationThemeBrightness.light,
    this.textSize = KitTextSize.normal,
    this.motion = KitMotionLevel.calm,
    this.haptics = true,
  });

  static const preferenceKey = 'oc.applicationTheme';

  final VisualMode mode;
  final ApplicationThemeId theme;
  final ApplicationThemeBrightness brightness;
  final KitTextSize textSize;
  final KitMotionLevel motion;
  final bool haptics;

  bool get enabled => mode == VisualMode.applicationTheme;

  /// Constructed from this profile alone, never copied from Appearance.
  KitEffects get effects => KitEffects(
    motion: motion,
    haptics: haptics,
    celebrations: false,
    activityGlow: false,
  );

  ApplicationThemeSettings copyWith({
    VisualMode? mode,
    ApplicationThemeId? theme,
    ApplicationThemeBrightness? brightness,
    KitTextSize? textSize,
    KitMotionLevel? motion,
    bool? haptics,
  }) => ApplicationThemeSettings(
    mode: mode ?? this.mode,
    theme: theme ?? this.theme,
    brightness: brightness ?? this.brightness,
    textSize: textSize ?? this.textSize,
    motion: motion ?? this.motion,
    haptics: haptics ?? this.haptics,
  );

  String encode() => jsonEncode({
    'mode': mode.name,
    'theme': theme.name,
    'brightness': brightness.name,
    'textSize': textSize.name,
    'motion': motion.name,
    'haptics': haptics,
  });

  static ApplicationThemeSettings decode(Object? raw) {
    if (raw is! String || raw.length > 4096) {
      return const ApplicationThemeSettings();
    }
    try {
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic>) {
        return const ApplicationThemeSettings();
      }
      T choice<T extends Enum>(String key, List<T> values, T fallback) =>
          values.where((v) => v.name == data[key]).firstOrNull ?? fallback;
      // A future or unrecognised theme must not silently enable a different one.
      final known = ApplicationThemeId.values.any(
        (theme) => theme.name == data['theme'],
      );
      return ApplicationThemeSettings(
        mode: known
            ? choice('mode', VisualMode.values, VisualMode.appearance)
            : VisualMode.appearance,
        theme: choice(
          'theme',
          ApplicationThemeId.values,
          ApplicationThemeId.claude,
        ),
        brightness: choice(
          'brightness',
          ApplicationThemeBrightness.values,
          ApplicationThemeBrightness.light,
        ),
        textSize: choice('textSize', KitTextSize.values, KitTextSize.normal),
        motion: choice('motion', KitMotionLevel.values, KitMotionLevel.calm),
        haptics: data['haptics'] is bool ? data['haptics'] as bool : true,
      );
    } on FormatException {
      return const ApplicationThemeSettings();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ApplicationThemeSettings &&
      mode == other.mode &&
      theme == other.theme &&
      brightness == other.brightness &&
      textSize == other.textSize &&
      motion == other.motion &&
      haptics == other.haptics;

  @override
  int get hashCode =>
      Object.hash(mode, theme, brightness, textSize, motion, haptics);
}
