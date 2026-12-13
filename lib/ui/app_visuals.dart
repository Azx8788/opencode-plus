import 'package:flutter/material.dart';

import '../state/app_preferences.dart';
import '../state/application_theme.dart';
import '../state/effects.dart';
import '../state/profiles.dart' show AppAppearance;
import 'app_theme.dart';
import 'application_theme_design.dart';
import 'application_themes.dart';
import 'theme_packs.dart';
import 'kit/kit_text.dart';
import 'kit/style/kit_style_theme.dart';

/// The same font, text-scale and effects boundary for all app engines.
class AppVisualScope extends StatelessWidget {
  const AppVisualScope({super.key, required this.visuals, required this.child});
  final AppVisuals visuals;
  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(
    data: AppTheme.forLocale(
      visuals.themeOf(context),
      Localizations.localeOf(context),
    ),
    child: KitEffectsScope(
      effects: visuals.effects,
      child: KitText.appScale(
        size: AlwaysStoppedAnimation(visuals.textSize),
        max: AppTheme.maxTextScale,
        child: kitStyleTheme(child: child),
      ),
    ),
  );
}

/// The single rendering boundary for every Flutter entrypoint. Inactive
/// Appearance values and imported fonts never enter an application theme.
class AppVisuals {
  AppVisuals.resolve(AppPreferencesSnapshot preferences, String? fontFamily) {
    final application = preferences.applicationTheme;
    if (application.enabled) {
      mode = switch (application.brightness) {
        ApplicationThemeBrightness.system => ThemeMode.system,
        ApplicationThemeBrightness.light => ThemeMode.light,
        ApplicationThemeBrightness.dark => ThemeMode.dark,
      };
      light = buildApplicationTheme(application.theme, Brightness.light);
      dark = buildApplicationTheme(application.theme, Brightness.dark);
      effects = application.effects;
      textSize = application.textSize;
      return;
    }
    final pack = effectiveThemePack(preferences.themePack);
    final accent = appearanceAccentById(preferences.accent);
    final saver = preferences.appearance == AppAppearance.saver;
    mode = switch (preferences.appearance) {
      AppAppearance.system => ThemeMode.system,
      AppAppearance.light => ThemeMode.light,
      AppAppearance.dark || AppAppearance.saver => ThemeMode.dark,
    };
    light = AppTheme.light(pack, accent?.light, fontFamily);
    dark = saver
        ? AppTheme.saver(pack, accent?.dark, fontFamily)
        : AppTheme.dark(pack, accent?.dark, fontFamily);
    effects = saver ? preferences.effects.underSaver : preferences.effects;
    textSize = preferences.textSize;
  }

  late final ThemeMode mode;
  late final ThemeData light;
  late final ThemeData dark;
  late final KitEffects effects;
  late final KitTextSize textSize;

  /// MaterialApp can interpolate an outgoing pack's colours and extensions
  /// into the next theme. Never paint that intermediate frame across owners.
  ThemeData themeOf(BuildContext context) {
    final ambient = Theme.of(context);
    if (light.extension<ApplicationThemeDesign>() == null &&
        ambient.extension<ApplicationThemeDesign>() == null) {
      return ambient;
    }
    final useDark = switch (mode) {
      ThemeMode.light => false,
      ThemeMode.dark => true,
      ThemeMode.system =>
        MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    };
    return useDark ? dark : light;
  }
}
