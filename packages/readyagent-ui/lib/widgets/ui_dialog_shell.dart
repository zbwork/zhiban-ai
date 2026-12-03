import 'package:flutter/material.dart';

enum UiDialogSize {
  compact(440),
  standard(640),
  wide(960);

  const UiDialogSize(this.maxWidth);

  final double maxWidth;
}

/// 通用弹框外壳，只负责 surface、圆角、裁剪和视口约束。
class UiDialogShell extends StatelessWidget {
  const UiDialogShell({
    super.key,
    required this.child,
    this.size = UiDialogSize.standard,
    this.maxHeight,
    this.minWidth = 320,
    this.softNightEdge = false,
    this.insetPadding = const EdgeInsets.all(16),
  });

  final Widget child;
  final UiDialogSize size;
  final double? maxHeight;
  final double minWidth;
  final bool softNightEdge;
  final EdgeInsets insetPadding;

  @override
  Widget build(BuildContext context) {
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final availableHeight = (viewportHeight - insetPadding.vertical).clamp(
      0.0,
      double.infinity,
    );
    final resolvedMaxHeight = maxHeight == null
        ? availableHeight
        : maxHeight!.clamp(0.0, availableHeight);

    final scheme = Theme.of(context).colorScheme;
    final illuminated = softNightEdge && scheme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(20);
    return Dialog(
      insetPadding: insetPadding,
      shape: RoundedRectangleBorder(borderRadius: radius),
      backgroundColor: illuminated ? Colors.transparent : scheme.surface,
      elevation: illuminated ? 0 : null,
      clipBehavior: illuminated ? Clip.none : Clip.antiAlias,
      constraints: BoxConstraints(
        minWidth: minWidth,
        maxWidth: size.maxWidth,
        maxHeight: resolvedMaxHeight,
      ),
      child: illuminated
          ? DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: [
                  BoxShadow(
                    color: Colors.white.withValues(alpha: .10),
                    blurRadius: 16,
                  ),
                ],
              ),
              child: Material(
                color: Color.alphaBlend(
                  scheme.onSurface.withValues(alpha: .055),
                  scheme.surfaceContainerLow,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: radius,
                  side: BorderSide(color: Colors.white.withValues(alpha: .18)),
                ),
                clipBehavior: Clip.antiAlias,
                child: child,
              ),
            )
          : child,
    );
  }
}
