import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'appearance.dart';
import 'background_settings.dart';

/// Scope transparency to the main shell. Dialogs and editor routes keep their
/// opaque MaterialApp theme even when a custom image is active.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<BackgroundSettings>(
    valueListenable: appBackground,
    child: child,
    builder: (context, settings, child) => LayoutBuilder(
      builder: (context, constraints) {
        final base = Theme.of(context);
        final photo = settings.active ? settings.photo : null;
        final contrast = photo?.contrast(settings.style, constraints.biggest);
        final theme = contrast == null
            ? base
            : backgroundTheme(base, contrast.mode, settings.style.opacity);
        // Keep the subtree in the same slot when the user turns the photo off.
        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: photo == null
                  ? _PageSky(colors: base.colorScheme)
                  : CustomPaint(
                      painter: PhotoPainter(
                        photo,
                        settings.style,
                        contrast!.veil,
                      ),
                    ),
            ),
            Theme(data: theme, child: child!),
          ],
        );
      },
    ),
  );
}

class _PageSky extends StatelessWidget {
  const _PageSky({required this.colors});
  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    final dark = colors.brightness == Brightness.dark;
    final top = colors.primary == const Color(0xFF3463DB)
        ? const Color(0xFFDAE9FF)
        : Color.lerp(
            colors.surface,
            colors.primaryContainer,
            dark ? .52 : .68,
          )!;
    final orbA = colors.primary.withValues(alpha: dark ? .24 : .20);
    final orbB = colors.secondary.withValues(alpha: dark ? .20 : .18);
    final orbC = colors.tertiary.withValues(alpha: dark ? .16 : .14);
    return CustomPaint(
      painter: _AuroraSkyPainter(
        base: colors.surface,
        top: top,
        orbA: orbA,
        orbB: orbB,
        orbC: orbC,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _AuroraSkyPainter extends CustomPainter {
  const _AuroraSkyPainter({
    required this.base,
    required this.top,
    required this.orbA,
    required this.orbB,
    required this.orbC,
  });

  final Color base;
  final Color top;
  final Color orbA;
  final Color orbB;
  final Color orbC;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(rect);
    canvas.drawRect(rect, Paint()..color = base);

    final skyRect = Rect.fromLTWH(
      0,
      0,
      size.width,
      (size.height * 0.45).clamp(280.0, 460.0),
    );
    canvas.drawRect(
      skyRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, base.withValues(alpha: 0)],
        ).createShader(skyRect),
    );

    void orb(Offset center, double radius, Color color) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
            stops: const [0.0, 1.0],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    final m = size.shortestSide;
    orb(Offset(size.width * 0.10, size.height * 0.08), m * 0.72, orbA);
    orb(Offset(size.width * 0.92, size.height * 0.24), m * 0.62, orbB);
    orb(Offset(size.width * 0.52, size.height * 0.90), m * 0.70, orbC);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AuroraSkyPainter old) =>
      old.base != base ||
      old.top != top ||
      old.orbA != orbA ||
      old.orbB != orbB ||
      old.orbC != orbC;
}

ThemeData backgroundTheme(ThemeData base, Brightness mode, double opacity) {
  final dark = mode == Brightness.dark;
  final theme = base.brightness == mode
      ? base
      : dark
      ? AppTheme.dark(appPalette.value)
      : AppTheme.light(appPalette.value);
  final colors = theme.colorScheme;
  final ink = dark ? Colors.white : Colors.black;
  Color panel(Color color) => color.withValues(alpha: opacity);
  final card = panel(colors.surfaceContainerLowest);
  return theme.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    cardTheme: theme.cardTheme.copyWith(color: card),
    navigationRailTheme: theme.navigationRailTheme.copyWith(
      backgroundColor: panel(colors.surfaceContainerLow),
    ),
    textTheme: theme.textTheme.apply(bodyColor: ink, displayColor: ink),
    colorScheme: colors.copyWith(
      surface: Colors.transparent,
      onSurface: ink,
      onSurfaceVariant: Color.lerp(ink, colors.onSurfaceVariant, .22),
      surfaceContainerLowest: card,
      surfaceContainerLow: panel(colors.surfaceContainerLow),
      surfaceContainer: panel(colors.surfaceContainer),
      surfaceContainerHigh: panel(colors.surfaceContainerHigh),
      surfaceContainerHighest: panel(colors.surfaceContainerHighest),
    ),
  );
}

/// Same crop, filter radius (relative to the short edge), and brightness in the
/// live shell, crop editor, wallpaper preview, and exported PNG.
class PhotoPainter extends CustomPainter {
  const PhotoPainter(this.photo, this.style, [this.veil = Colors.transparent]);
  final BackgroundPhoto photo;
  final BackgroundStyle style;
  final Color veil;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final paint = Paint()..filterQuality = FilterQuality.medium;
    if (style.blur > 0) {
      final sigma = style.blur * size.shortestSide / 360;
      paint.imageFilter = ui.ImageFilter.blur(
        sigmaX: sigma,
        sigmaY: sigma,
        tileMode: TileMode.clamp,
      );
    }
    canvas.save();
    canvas.clipRect(bounds);
    canvas.drawImageRect(
      photo.image,
      style.crop(photo.size, size),
      bounds,
      paint,
    );
    if (style.brightness != 0) {
      final tint = style.brightness > 0 ? Colors.white : Colors.black;
      canvas.drawRect(
        bounds,
        Paint()..color = tint.withValues(alpha: style.brightness.abs()),
      );
    }
    if (veil.a > 0) canvas.drawRect(bounds, Paint()..color = veil);
    canvas.restore();
  }

  @override
  bool shouldRepaint(PhotoPainter old) =>
      photo != old.photo || style != old.style || veil != old.veil;
}
