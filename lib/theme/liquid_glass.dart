// Glass effect and icon animation adapted from lixiangguo198, NewClass PR #1.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'appearance.dart';

Future<ui.FragmentProgram?> _loadProgram() async {
  try {
    return await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
  } catch (_) {
    return null;
  }
}

// Lazily shared by all bars, without delaying the first frame.
final _program = _loadProgram();

class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    required this.borderRadius,
    this.padding,
    this.blur = 14,
    this.refraction = 1,
    this.shadow = true,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blur;
  final double refraction;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final radius =
        borderRadius.topLeft.x * MediaQuery.devicePixelRatioOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: colors.shadow.withValues(alpha: dark ? .32 : .14),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: ValueListenableBuilder<bool>(
          valueListenable: liquidGlassEnabled,
          child: Material(
            type: MaterialType.transparency,
            child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
          ),
          builder: (context, enabled, content) {
            Widget solid() => ColoredBox(
              color: colors.surfaceContainerLowest,
              child: content!,
            );
            if (!enabled ||
                !ui.ImageFilter.isShaderFilterSupported ||
                MediaQuery.highContrastOf(context)) {
              return solid();
            }
            return FutureBuilder<ui.FragmentProgram?>(
              future: _program,
              builder: (context, snapshot) {
                final program = snapshot.data;
                if (program == null) return solid();
                return _GlassFilter(
                  key: ValueKey((radius, dark, blur, refraction)),
                  program: program,
                  radius: radius,
                  dark: dark,
                  blur: blur,
                  refraction: refraction,
                  child: CustomPaint(
                    foregroundPainter: _LiquidRimPainter(
                      borderRadius: borderRadius,
                      dark: dark,
                      accent: colors.primary,
                    ),
                    child: ColoredBox(
                      color:
                          (dark ? colors.surfaceContainerLowest : Colors.white)
                              .withValues(alpha: .15),
                      child: content!,
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

// The key changes only when filter parameters change. Keep the shader out of
// the animation rebuild path and release the native handle with the filter.
class _GlassFilter extends StatefulWidget {
  const _GlassFilter({
    super.key,
    required this.program,
    required this.radius,
    required this.dark,
    required this.blur,
    required this.refraction,
    required this.child,
  });
  final ui.FragmentProgram program;
  final double radius;
  final bool dark;
  final double blur;
  final double refraction;
  final Widget child;

  @override
  State<_GlassFilter> createState() => _GlassFilterState();
}

class _GlassFilterState extends State<_GlassFilter> {
  ui.FragmentShader? _shader;
  ui.ImageFilter? _filter;

  @override
  void initState() {
    super.initState();
    try {
      final shader = _shader = widget.program.fragmentShader();
      // Impeller supplies the texture dimensions in the first two floats.
      shader
        ..setFloat(2, widget.radius)
        ..setFloat(3, widget.dark ? 1 : 0)
        ..setFloat(4, widget.refraction);
      _filter = ui.ImageFilter.compose(
        outer: ui.ImageFilter.shader(
          shader,
          filterQuality: FilterQuality.medium,
        ),
        inner: ui.ImageFilter.blur(
          sigmaX: widget.blur,
          sigmaY: widget.blur,
          tileMode: TileMode.mirror,
        ),
      );
    } catch (_) {
      _shader?.dispose();
      _shader = null;
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filter = _filter;
    if (filter == null) {
      return ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        child: widget.child,
      );
    }
    return BackdropFilter(filter: filter, child: widget.child);
  }
}

class _LiquidRimPainter extends CustomPainter {
  const _LiquidRimPainter({
    required this.borderRadius,
    required this.dark,
    required this.accent,
  });

  final BorderRadius borderRadius;
  final bool dark;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rr = borderRadius.toRRect(rect);

    canvas.save();
    canvas.clipRRect(rr);

    final sheen = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: const [0.0, 0.34, 1.0],
      colors: [
        Colors.white.withValues(alpha: dark ? 0.13 : 0.28),
        Colors.white.withValues(alpha: 0.0),
        Colors.white.withValues(alpha: 0.0),
      ],
    ).createShader(rect);
    canvas.drawRect(rect, Paint()..shader = sheen);

    final glare = RadialGradient(
      center: const Alignment(-0.82, -1.0),
      radius: 0.9,
      colors: [
        Colors.white.withValues(alpha: dark ? 0.14 : 0.32),
        Colors.white.withValues(alpha: 0.0),
      ],
    ).createShader(rect);
    canvas.drawRect(rect, Paint()..shader = glare);

    final caustic = RadialGradient(
      center: const Alignment(0.95, 1.05),
      radius: 0.85,
      colors: [
        accent.withValues(alpha: dark ? 0.18 : 0.16),
        Colors.transparent,
      ],
    ).createShader(rect);
    canvas.drawRect(rect, Paint()..shader = caustic);

    canvas.restore();

    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.46, 1.0],
        colors: dark
            ? [
                Colors.white.withValues(alpha: 0.56),
                Colors.white.withValues(alpha: 0.10),
                accent.withValues(alpha: 0.38),
              ]
            : [
                Colors.white.withValues(alpha: 0.96),
                Colors.white.withValues(alpha: 0.34),
                Colors.white.withValues(alpha: 0.84),
              ],
      ).createShader(rect);
    canvas.drawRRect(rr.deflate(0.6), rim);

    final inner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: dark
            ? [
                Colors.white.withValues(alpha: 0.20),
                Colors.transparent,
                accent.withValues(alpha: 0.20),
              ]
            : [
                Colors.white.withValues(alpha: 0.62),
                Colors.transparent,
                accent.withValues(alpha: 0.24),
              ],
      ).createShader(rect);
    canvas.drawRRect(rr.deflate(1.9), inner);
  }

  @override
  bool shouldRepaint(covariant _LiquidRimPainter old) =>
      old.dark != dark ||
      old.borderRadius != borderRadius ||
      old.accent != accent;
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
