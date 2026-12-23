// Native Liquid Glass backdrop and the glass icon animation.
//
// iOS 26+: `LiquidGlass` hosts Apple's Liquid Glass material — UIKit's
// `UIGlassEffect` in a `UIVisualEffectView`, the system material behind
// SwiftUI's `.glassEffect` — in a platform view behind the Flutter child, so
// scrolling content is blurred and refracted by the system itself. iOS 15–25
// uses the system `.systemUltraThinMaterial`; Reduce Transparency, high
// contrast, reduced motion and the "液态玻璃" switch fall back to an opaque
// surface. Other platforms keep a Flutter `BackdropFilter` material fallback.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'appearance.dart';

// `main_shell.dart` is a part of `app.dart` and may not add imports there, so
// the native tab bar is re-exported through this already-imported library.
export '../core/widgets/native_tab_bar.dart' show NativeTabBar, NativeTabItem;

bool get _isAppleMobile =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// How much of the system glass material a [LiquidGlass] asks for.
enum LiquidGlassStyle {
  /// Cards, rails and tab bars: the system's regular glass.
  regular,

  /// Lightweight controls over rich content: the more transparent variant.
  clear,
}

class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    required this.borderRadius,
    this.padding,
    this.blur = 14,
    this.refraction = 1,
    this.shadow = true,
    this.style = LiquidGlassStyle.regular,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;

  /// Blur radius for the non-iOS material fallback. Native iOS glass uses the
  /// system material and ignores this.
  final double blur;

  /// Kept for source compatibility with the old shader-based glass; native
  /// glass supplies its own refraction.
  final double refraction;

  /// Shadow for the non-iOS fallback. Native iOS glass draws its own edge.
  final bool shadow;

  /// `regular` for cards/bars, `clear` for lightweight controls.
  final LiquidGlassStyle style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final solidColor = colors.surfaceContainerLowest;
    final content = Material(
      type: MaterialType.transparency,
      child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
    );

    Widget solid() => ClipRRect(
      borderRadius: borderRadius,
      child: ColoredBox(color: solidColor, child: content),
    );

    return ValueListenableBuilder<bool>(
      valueListenable: liquidGlassEnabled,
      child: content,
      builder: (context, enabled, content) {
        // Glass off, high contrast and Reduce Motion must all stay readable and
        // must not create a backdrop filter or a platform view.
        if (!enabled || highContrast || reduceMotion) return solid();

        if (_isAppleMobile) {
          final radius = borderRadius.topLeft.x;
          return Stack(
            fit: StackFit.passthrough,
            children: [
              Positioned.fill(
                child: UiKitView(
                  key: ValueKey<String>(
                    'liquid-glass-$radius-${style.name}-$dark-'
                    '${solidColor.toARGB32()}',
                  ),
                  viewType: 'newclass/liquid_glass',
                  layoutDirection: Directionality.of(context),
                  creationParams: <String, Object?>{
                    'radius': radius,
                    'style': style.name,
                    'brightness': dark ? 'dark' : 'light',
                    'fallbackColor': solidColor.toARGB32(),
                  },
                  creationParamsCodec: const StandardMessageCodec(),
                  // Decorative only: the Flutter child above keeps every
                  // gesture, and the page underneath keeps its touches.
                  hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                ),
              ),
              ClipRRect(borderRadius: borderRadius, child: content!),
            ],
          );
        }

        // Non-iOS: one Flutter blur with a theme tint. This is the material
        // fallback for Android/desktop/web, not an imitation of iOS 26 glass.
        final tint = dark
            ? colors.surfaceContainerHighest.withValues(alpha: .62)
            : colors.surfaceContainerLowest.withValues(alpha: .78);
        final panel = ClipRRect(
          borderRadius: borderRadius,
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(
              sigmaX: blur,
              sigmaY: blur,
              tileMode: TileMode.mirror,
            ),
            child: ColoredBox(color: tint, child: content!),
          ),
        );
        if (!shadow) return panel;
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            boxShadow: [
              BoxShadow(
                color: colors.shadow.withValues(alpha: dark ? .30 : .13),
                blurRadius: 20,
                offset: const Offset(0, 7),
              ),
            ],
          ),
          child: panel,
        );
      },
    );
  }
}

class LiquidSparkIcon extends StatefulWidget {
  const LiquidSparkIcon({
    super.key,
    required this.icon,
    required this.selected,
    required this.color,
    this.size = 23,
    this.reduceMotion = false,
  });

  final IconData icon;
  final bool selected;
  final Color color;
  final double size;
  final bool reduceMotion;

  @override
  State<LiquidSparkIcon> createState() => _LiquidSparkIconState();
}

class _LiquidSparkIconState extends State<LiquidSparkIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant LiquidSparkIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected && !oldWidget.selected && !widget.reduceMotion) {
      _c.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _c.value;
        double scale = widget.selected ? 1.07 : 1.0;
        if (widget.selected && t < 1.0 && !widget.reduceMotion) {
          scale = 1.07 + math.sin(t * math.pi * 2.0) * (1.0 - t) * 0.24;
        }
        return CustomPaint(
          painter: (widget.selected && t < 1.0 && !widget.reduceMotion)
              ? _NavSparkPainter(progress: t, color: widget.color)
              : null,
          child: Transform.scale(
            scale: scale,
            child: Icon(widget.icon, size: widget.size, color: widget.color),
          ),
        );
      },
    );
  }
}

class _NavSparkPainter extends CustomPainter {
  const _NavSparkPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final t = Curves.easeOutCubic.transform(progress);
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * fade
      ..color = color.withValues(alpha: 0.40 * fade);
    canvas.drawCircle(center, 9.0 + t * 12.0, ring);

    final dot = Paint()..color = color.withValues(alpha: 0.72 * fade);
    const rays = 6;
    for (var i = 0; i < rays; i++) {
      final a = (i * 2 * math.pi / rays) - math.pi / 6;
      final dist = 10.0 + t * 13.0;
      canvas.drawCircle(
        center + Offset(math.cos(a) * dist, math.sin(a) * dist),
        (2.1 * fade).clamp(0.35, 2.1),
        dot,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _NavSparkPainter old) =>
      old.progress != progress || old.color != color;
}
