import 'package:flutter/material.dart';
import 'package:readyagent_ui/themes/night_style.dart';
import 'package:readyagent_ui/widgets/ui_tap_surface.dart';

const sidebarMenuFontSize = 15.0;

class LocalSidebarMenuRow extends StatelessWidget {
  const LocalSidebarMenuRow({
    super.key,
    required this.label,
    required this.icon,
    required this.collapsed,
    required this.onTap,
    this.selected = false,
    this.trailingInset = 12,
  });

  final String label;
  final Widget icon;
  final bool collapsed;
  final bool selected;
  final double trailingInset;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = selected
        ? scheme.primary
        : Color.lerp(scheme.onSurface, scheme.onSurfaceVariant, 0.35)!;
    final content = Semantics(
      selected: selected,
      label: collapsed ? label : null,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            collapsed ? 8 : 12, 2, collapsed ? 8 : trailingInset, 2),
        child: DecoratedBox(
            decoration: selected && NightStyle.enabled(scheme)
                ? NightStyle.glass(scheme,
                    BoxDecoration(borderRadius: BorderRadius.circular(10)),
                    selected: true)
                : const BoxDecoration(),
            child: UiTapSurface(
              color: selected ? scheme.primary.withValues(alpha: 0.085) : null,
              borderRadius: BorderRadius.circular(10),
              onTap: onTap,
              child: Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: collapsed ? 9 : 8, vertical: 9),
                child: IconTheme(
                  data: IconThemeData(
                      color: selected ? foreground : scheme.onSurfaceVariant),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                          width: 24, height: 24, child: Center(child: icon)),
                      if (!collapsed) ...[
                        const SizedBox(width: 10),
                        Expanded(
                            child: Text(label,
                                maxLines: 1,
                                style: TextStyle(
                                  color: foreground,
                                  fontSize: sidebarMenuFontSize,
                                  // Balance CJK line leading beside the centered icon.
                                  height: 1.2,
                                  leadingDistribution:
                                      TextLeadingDistribution.even,
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ))),
                      ],
                    ],
                  ),
                ),
              ),
            )),
      ),
    );
    return collapsed ? Tooltip(message: label, child: content) : content;
  }
}
