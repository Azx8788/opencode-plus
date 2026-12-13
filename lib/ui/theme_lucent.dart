import 'package:flutter/material.dart';

import 'theme_roles.dart';

/// Cool light, graphite and one signal for a successful outcome.
abstract final class LucentTheme {
  static const light = ThemeRoles(
    brightness: Brightness.light,
    ground: Color(0xFFF3F4F6),
    surface1: Color(0xFFFFFFFF),
    surface2: Color(0xFFFFFFFF),
    surface3: Color(0xFFF4F4F6),
    hairline: Color(0x12111114),
    text1: Color(0xFF111114),
    text2: Color(0xFF606067),
    text3: Color(0xFF64646B),
    accent: Color(0xFF111114),
    onAccent: Color(0xFFFFFFFF),
    partner: Color(0xFF111114),
    onPartner: Color(0xFFFFFFFF),
    attention: Color(0xFF32343A),
    attentionFill: Color(0xFFE4ECF4),
    onAttentionFill: Color(0xFF111114),
    attentionSurface: Color(0xFFF4F4F6),
    attentionLine: Color(0x33111114),
    success: Color(0xFF09664B),
    scrim: Color(0x66111114),
    codeKeyword: Color(0xFF111114),
    codeString: Color(0xFF495662),
    codeType: Color(0xFF55505D),
    elevationShadow: Color(0x0D000000),
  );

  static const dark = ThemeRoles(
    brightness: Brightness.dark,
    ground: Color(0xFF14161A),
    surface1: Color(0xFF21242A),
    surface2: Color(0xFF272B32),
    surface3: Color(0xFF30343C),
    hairline: Color(0x1FF4F5F8),
    text1: Color(0xFFF4F5F8),
    text2: Color(0xFFC6CAD2),
    text3: Color(0xFFB0B6C1),
    accent: Color(0xFFF4F5F8),
    onAccent: Color(0xFF14161A),
    partner: Color(0xFFF4F5F8),
    onPartner: Color(0xFF14161A),
    attention: Color(0xFFEBEEF4),
    attentionFill: Color(0xFF30343C),
    onAttentionFill: Color(0xFFF4F5F8),
    attentionSurface: Color(0xFF272B32),
    attentionLine: Color(0x40F4F5F8),
    success: Color(0xFF75D8B3),
    scrim: Color(0x9906080C),
    codeKeyword: Color(0xFFF4F5F8),
    codeString: Color(0xFFB7CBDC),
    codeType: Color(0xFFD4C9DE),
    elevationShadow: Color(0x24000000),
  );
}
