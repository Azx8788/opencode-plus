import 'package:flutter/material.dart';

/// Distinguishes a person-selected face from the default Material/kit faces.
/// The distinction matters for roles that otherwise use a separate mono font.
class AppFontTheme extends ThemeExtension<AppFontTheme> {
  const AppFontTheme(this.family);

  final String? family;

  static String? familyOf(ThemeData theme) =>
      theme.extension<AppFontTheme>()?.family;

  @override
  AppFontTheme copyWith({String? family}) =>
      AppFontTheme(family ?? this.family);

  @override
  AppFontTheme lerp(AppFontTheme? other, double t) =>
      t < .5 ? this : other ?? this;
}
