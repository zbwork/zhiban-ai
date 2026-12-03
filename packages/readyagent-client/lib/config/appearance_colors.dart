import 'package:flutter/material.dart';

/// Preserve approved day colors; resolve night colors from the active scheme.
abstract final class AppearanceColors {
  static Color surface(BuildContext context, Color day) {
    final scheme = Theme.of(context).colorScheme;
    return scheme.brightness == Brightness.dark ? scheme.surface : day;
  }

  static Color surfaceContainerLow(BuildContext context, Color day) {
    final scheme = Theme.of(context).colorScheme;
    return scheme.brightness == Brightness.dark
        ? scheme.surfaceContainerLow
        : day;
  }

  static Color surfaceContainerHigh(BuildContext context, Color day) {
    final scheme = Theme.of(context).colorScheme;
    return scheme.brightness == Brightness.dark
        ? scheme.surfaceContainerHigh
        : day;
  }

  static Color primaryContainer(BuildContext context, Color day) {
    final scheme = Theme.of(context).colorScheme;
    return scheme.brightness == Brightness.dark ? scheme.primaryContainer : day;
  }

  static Color onSurface(BuildContext context, Color day) {
    final scheme = Theme.of(context).colorScheme;
    return scheme.brightness == Brightness.dark ? scheme.onSurface : day;
  }

  static Color onSurfaceVariant(BuildContext context, Color day) {
    final scheme = Theme.of(context).colorScheme;
    return scheme.brightness == Brightness.dark ? scheme.onSurfaceVariant : day;
  }

  static Color outlineVariant(BuildContext context, Color day) {
    final scheme = Theme.of(context).colorScheme;
    return scheme.brightness == Brightness.dark ? scheme.outlineVariant : day;
  }

  static Color primary(BuildContext context, Color day) {
    final scheme = Theme.of(context).colorScheme;
    return scheme.brightness == Brightness.dark ? scheme.primary : day;
  }

  static Color error(BuildContext context, Color day) {
    final scheme = Theme.of(context).colorScheme;
    return scheme.brightness == Brightness.dark ? scheme.error : day;
  }

  static Color errorContainer(BuildContext context, Color day) {
    final scheme = Theme.of(context).colorScheme;
    return scheme.brightness == Brightness.dark ? scheme.errorContainer : day;
  }
}
