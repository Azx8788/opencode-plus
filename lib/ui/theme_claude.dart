import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'application_theme_design.dart';

/// Inspired by the supplied paper/ink design language. This theme contains no
/// brand mark, spark, illustration, or source product content.
abstract final class ClaudeTheme {
  static ThemeData build(Brightness brightness) => AppTheme.fromRoles(
    brightness == Brightness.light ? light : dark,
    design: const ApplicationThemeDesign(),
  );

  static const light = ThemeRoles(
    brightness: Brightness.light,
    ground: Color(0xFFFAF9F5),
    surface1: Color(0xFFFFFFFF),
    surface2: Color(0xFFFFFFFF),
    surface3: Color(0xFFF0EEE6),
    hairline: Color(0xFFE6E3DA),
    text1: Color(0xFF141413),
    text2: Color(0xFF5E5D59),
    // The reference's #8A8880 is decorative; small labels need AA contrast.
    text3: Color(0xFF6B6961),
    accent: Color(0xFF141413),
    onAccent: Color(0xFFFAF9F5),
    partner: Color(0xFF141413),
    onPartner: Color(0xFFFAF9F5),
    attention: Color(0xFF5E5D59),
    attentionFill: Color(0xFFF0EEE6),
    onAttentionFill: Color(0xFF141413),
    attentionSurface: Color(0xFFF0EEE6),
    attentionLine: Color(0xFFE6E3DA),
    success: Color(0xFF5E5D59),
    scrim: Color(0x66141413),
    codeKeyword: Color(0xFF141413),
    codeString: Color(0xFF5E5D59),
    codeType: Color(0xFF6B6961),
    elevationShadow: Color(0x14141413),
  );

  // The reference defines light only. This warm-charcoal companion is our own
  // adaptation, with the same hierarchy and readable text on every surface.
  static const dark = ThemeRoles(
    brightness: Brightness.dark,
    ground: Color(0xFF201F1C),
    surface1: Color(0xFF282723),
    surface2: Color(0xFF282723),
    surface3: Color(0xFF34332E),
    hairline: Color(0xFF45433C),
    text1: Color(0xFFFAF9F5),
    text2: Color(0xFFC6C2B7),
    text3: Color(0xFFADA99E),
    accent: Color(0xFFFAF9F5),
    onAccent: Color(0xFF201F1C),
    partner: Color(0xFFFAF9F5),
    onPartner: Color(0xFF201F1C),
    attention: Color(0xFFC6C2B7),
    attentionFill: Color(0xFF34332E),
    onAttentionFill: Color(0xFFFAF9F5),
    attentionSurface: Color(0xFF34332E),
    attentionLine: Color(0xFF45433C),
    success: Color(0xFFC6C2B7),
    scrim: Color(0x99000000),
    codeKeyword: Color(0xFFFAF9F5),
    codeString: Color(0xFFC6C2B7),
    codeType: Color(0xFFADA99E),
    elevationShadow: Color(0x14000000),
  );
}
