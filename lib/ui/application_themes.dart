import 'package:flutter/material.dart';

import '../state/application_theme.dart';
import 'app_theme.dart';
import 'application_theme_design.dart';
import 'theme_claude.dart';
import 'theme_lucent.dart';

/// The widget publisher reads the same palette as the app without having
/// to construct a Material theme every time a conversation changes.
ThemeRoles applicationThemeRoles(ApplicationThemeId id, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return switch (id) {
    ApplicationThemeId.claude => dark ? ClaudeTheme.dark : ClaudeTheme.light,
    ApplicationThemeId.lucent => dark ? LucentTheme.dark : LucentTheme.light,
  };
}

ThemeData buildApplicationTheme(ApplicationThemeId id, Brightness brightness) =>
    AppTheme.fromRoles(
      applicationThemeRoles(id, brightness),
      design: ApplicationThemeDesign(id),
    );
