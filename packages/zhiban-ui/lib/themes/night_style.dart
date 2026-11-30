import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Shared, static First Light materials. Day decorations pass through unchanged.
abstract final class NightStyle {
  static bool enabled(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark;

  static LinearGradient panel(ColorScheme scheme, {bool selected = false}) =>
      LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          selected ? scheme.primaryContainer : scheme.surfaceContainer,
          scheme.surfaceContainerLow,
          scheme.surface,
        ],
        stops: const [0, .35, 1],
      );

  static BoxDecoration glass(
    ColorScheme scheme,
    BoxDecoration day, {
    bool selected = false,
    bool glow = false,
  }) {
    if (!enabled(scheme)) return day;
    return day.copyWith(
      gradient: panel(scheme, selected: selected),
      border: Border.all(
        color: selected
            ? scheme.primary.withValues(alpha: .85)
            : scheme.outline,
        width: 1,
      ),
      boxShadow: [
        BoxShadow(
          color: scheme.shadow.withValues(alpha: .20),
          blurRadius: 14,
          offset: const Offset(0, 5),
        ),
        if (selected || glow)
          BoxShadow(
            color: scheme.primary.withValues(alpha: selected ? .14 : .05),
            blurRadius: selected ? 12 : 18,
          ),
      ],
    );
  }

  static const actionGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF0878C2), Color(0xFF1764EB), Color(0xFF0950D5)],
  );

  static Widget buttonBackground(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) {
    if (states.contains(WidgetState.disabled)) return child ?? const SizedBox();
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: actionGradient,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: scheme.primary.withValues(alpha: .65)),
      ),
      child: child,
    );
  }
}

/// A non-interactive, non-animated backdrop. No blur layers or ticking particles.
class NightBackdrop extends StatelessWidget {
  const NightBackdrop({
    super.key,
    required this.child,
    this.dayColor = Colors.transparent,
  });
  final Widget child;
  final Color dayColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!NightStyle.enabled(scheme)) {
      return ColoredBox(color: dayColor, child: child);
    }
    return RepaintBoundary(
      child: CustomPaint(painter: _NightSky(scheme), child: child),
    );
  }
}

class _NightSky extends CustomPainter {
  const _NightSky(this.scheme);
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = scheme.surfaceContainerLowest);
    canvas.save();
    canvas.clipRect(rect);
    // Elliptical radial washes suggest a nebula without a raster asset or blur.
    canvas.translate(size.width * .65, size.height * .72);
    canvas.rotate(-.42);
    canvas.scale(1, .24);
    final radius = size.longestSide * .75;
    canvas.drawCircle(
      Offset.zero,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            scheme.primary.withValues(alpha: .10),
            scheme.primaryContainer.withValues(alpha: .12),
            Colors.transparent,
          ],
          stops: const [0, .42, 1],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: radius)),
    );
    canvas.restore();
    final random = math.Random(23);
    for (var i = 0; i < 88; i++) {
      final x = random.nextDouble() * size.width;
      final y = size.height * (.38 + random.nextDouble() * .62);
      canvas.drawCircle(
        Offset(x, y),
        .35 + random.nextDouble() * .4,
        Paint()
          ..color = scheme.primary.withValues(
            alpha: .08 + random.nextDouble() * .18,
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_NightSky oldDelegate) => oldDelegate.scheme != scheme;
}
