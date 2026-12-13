import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../application_theme_design.dart';
import '../../theme_roles.dart';
import '../kit_motion.dart';

/// Still light, independent of the live-background engine. Also used in the
/// theme picker, where each sample lives inside its own theme.
class LucentAir extends StatelessWidget {
  const LucentAir({super.key});

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _AirPainter(ThemeRoles.resolve(Theme.of(context))),
    ),
  );
}

class _AirPainter extends CustomPainter {
  const _AirPainter(this.roles);
  final ThemeRoles roles;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final dark = roles.isDark;
    canvas.drawRect(rect, Paint()..color = roles.ground);
    void wash(Alignment alignment, double radius, Color color) {
      final paint = Paint()
        ..shader = RadialGradient(
          center: alignment,
          radius: radius,
          colors: [color, color.withAlpha(0)],
        ).createShader(rect);
      canvas.drawRect(rect, paint);
    }

    wash(
      const Alignment(-.92, -.95),
      1.1,
      dark ? const Color(0xFF1B2330) : const Color(0xFFE4ECF4),
    );
    wash(
      const Alignment(1, .24),
      1.0,
      dark ? const Color(0xFF211F20) : const Color(0xFFF1EEEA),
    );
    wash(
      const Alignment(-1, .78),
      .85,
      dark ? const Color(0xFF172622) : const Color(0xFFE3F0EA),
    );
  }

  @override
  bool shouldRepaint(_AirPainter oldDelegate) => oldDelegate.roles != roles;
}

/// A content surface, never a backdrop filter. Superellipse corners keep the
/// outside edge smooth, including the clipping of row press feedback.
class LucentPanel extends StatelessWidget {
  const LucentPanel({super.key, required this.radius, required this.child});
  final BorderRadiusGeometry radius;
  final Widget child;

  /// Whether this context already sits on a panel, so a nested block stays a
  /// flat step instead of stacking a second rim and shadow.
  static bool hosts(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_LucentPanelScope>() != null;

  @override
  Widget build(BuildContext context) {
    final roles = ThemeRoles.resolve(Theme.of(context));
    final shape = RoundedSuperellipseBorder(borderRadius: radius);
    return _LucentPanelScope(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape,
          shadows: [
            BoxShadow(
              color: roles.elevationShadow,
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Material(
          color: roles.surface1.withValues(alpha: .92),
          shape: shape.copyWith(
            side: BorderSide(
              color: Colors.white.withValues(alpha: roles.isDark ? .11 : .85),
              width: .5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      ),
    );
  }
}

class _LucentPanelScope extends InheritedWidget {
  const _LucentPanelScope({required super.child});

  @override
  bool updateShouldNotify(_LucentPanelScope oldWidget) => false;
}

/// Bounded optical surface for controls only. Neither the strength nor the
/// fallback is read from the personal Appearance glass preference.
class LucentLens extends StatelessWidget {
  const LucentLens({
    super.key,
    required this.radius,
    this.ink = false,
    this.pressed = false,
    required this.child,
  });
  final BorderRadius radius;
  final bool ink;
  final bool pressed;
  final Widget child;

  static bool allowsBlur(BuildContext context) =>
      ApplicationThemeDesign.isLucent(context) &&
      !KitMotion.reduced(context) &&
      !MediaQuery.highContrastOf(context);

  static final blur = ui.ImageFilter.blur(
    sigmaX: 12,
    sigmaY: 12,
    tileMode: TileMode.clamp,
  );

  @override
  Widget build(BuildContext context) {
    final roles = ThemeRoles.resolve(Theme.of(context));
    final optical = allowsBlur(context);
    final tint = ink ? roles.accent : roles.surface2;
    return AnimatedScale(
      scale: pressed && optical ? .97 : 1,
      duration: optical ? KitMotion.quick : Duration.zero,
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter.grouped(
          filter: blur,
          enabled: optical,
          // A lens catches one thin line of light along its rim.
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: Colors.white.withValues(
                  alpha: roles.isDark ? .12 : (ink ? .35 : .6),
                ),
                width: .75,
              ),
            ),
            child: ColoredBox(
              color: tint.withValues(
                alpha: !optical || pressed
                    ? 1
                    : ink
                    ? .86
                    : .84,
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Only chat bodies which have reserved the measured top clearance may pass
/// under the header. Fade the tint at the content edge, with no hard rule.
class LucentScrollEdge extends StatelessWidget {
  const LucentScrollEdge({super.key});

  @override
  Widget build(BuildContext context) {
    final ground = ThemeRoles.resolve(Theme.of(context)).ground;
    return IgnorePointer(
      child: ClipRect(
        child: BackdropFilter.grouped(
          filter: LucentLens.blur,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  ground.withValues(alpha: .94),
                  ground.withValues(alpha: .80),
                  ground.withAlpha(0),
                ],
                stops: const [0, .78, 1],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
