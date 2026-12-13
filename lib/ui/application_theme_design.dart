import 'package:flutter/material.dart';

import 'kit/kit_text.dart' show KitTextRole;

/// Typography and geometry belonging to a complete application theme. Kept
/// separate from AppFontTheme, which represents a personal font override.
class ApplicationThemeDesign extends ThemeExtension<ApplicationThemeDesign> {
  const ApplicationThemeDesign();

  static const serif = 'AppThemeSerif';
  static const clay = Color(0xFFD97757);

  static bool active(BuildContext context) =>
      Theme.of(context).extension<ApplicationThemeDesign>() != null;

  TextStyle styleFor(
    KitTextRole role, {
    bool pageTitle = false,
    bool prose = false,
    bool arabic = false,
  }) {
    final voice =
        prose && (role == KitTextRole.body || role == KitTextRole.secondary);
    final display =
        role == KitTextRole.largeTitle ||
        role == KitTextRole.title ||
        (role == KitTextRole.headline && (pageTitle || prose)) ||
        (role == KitTextRole.rowTitle && prose);
    final (double size, double line, FontWeight weight) = voice
        ? (17, 27, FontWeight.w400)
        : switch (role) {
            KitTextRole.largeTitle => (34, 44, FontWeight.w400),
            KitTextRole.title => (25, 34, FontWeight.w700),
            KitTextRole.headline when pageTitle => (25, 34, FontWeight.w400),
            KitTextRole.headline when prose => (20, 28, FontWeight.w700),
            KitTextRole.rowTitle when prose => (17, 27, FontWeight.w700),
            KitTextRole.headline ||
            KitTextRole.rowTitle => (16, 22, FontWeight.w600),
            KitTextRole.body => (15, 22, FontWeight.w400),
            KitTextRole.button => (15, 22, FontWeight.w600),
            KitTextRole.mono => (13, 19, FontWeight.w400),
            _ => (13, 18, FontWeight.w400),
          };
    return TextStyle(
      fontFamily: role == KitTextRole.mono
          ? 'AppMono'
          : arabic
          ? 'sans-serif'
          : display || voice
          ? serif
          : 'AppSans',
      fontFamilyFallback: arabic
          ? const ['Noto Sans Arabic', 'Noto Naskh Arabic']
          : const ['sans-serif'],
      fontSize: size,
      height: line / size,
      fontWeight: weight,
      letterSpacing: 0,
    );
  }

  @override
  ApplicationThemeDesign copyWith() => this;

  @override
  ApplicationThemeDesign lerp(ApplicationThemeDesign? other, double t) => this;
}

/// Only an answer uses the voice face; controls and the person's prompt keep
/// their sans face. Code always resolves its own monospace role.
class ApplicationThemeProse extends InheritedWidget {
  const ApplicationThemeProse({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ApplicationThemeProse>() !=
      null;

  @override
  bool updateShouldNotify(ApplicationThemeProse oldWidget) => false;
}
