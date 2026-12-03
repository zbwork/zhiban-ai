import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:readyagent_client/services/appearance_controller.dart';

class AppearanceSwitch extends StatelessWidget {
  const AppearanceSwitch({super.key, this.controller});

  final AppearanceController? controller;

  @override
  Widget build(BuildContext context) {
    final appearance = controller ?? AppearanceController.instance;
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appearance,
      builder: (context, mode, _) {
        final dark = mode == ThemeMode.dark;
        return IconButton(
          tooltip: dark ? '切换到日间模式' : '切换到夜间模式',
          icon: Icon(
              dark ? CupertinoIcons.sun_max_fill : CupertinoIcons.moon_fill),
          style: IconButton.styleFrom(
            iconSize: 18,
            fixedSize: const Size.square(32),
            minimumSize: const Size.square(32),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: const CircleBorder(),
            foregroundColor:
                dark ? const Color(0xFFBDF5FF) : const Color(0xFF18265B),
          ).copyWith(
            backgroundBuilder: (context, states, child) {
              final focused = states.contains(WidgetState.focused);
              final hovered = states.contains(WidgetState.hovered);
              final rim = dark ? scheme.primary : const Color(0xFF4857F4);
              return Container(
                padding: EdgeInsets.all(focused ? 2 : 1),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: SweepGradient(
                    colors: [
                      rim.withValues(alpha: .28),
                      rim,
                      const Color(0xFF69DEFF),
                      scheme.outlineVariant,
                      Colors.white.withValues(alpha: .86),
                      rim.withValues(alpha: .28),
                    ],
                    stops: const [0, .12, .21, .46, .69, 1],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color:
                          rim.withValues(alpha: hovered || focused ? .26 : .13),
                      blurRadius: hovered || focused ? 6 : 3,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: dark
                          ? [
                              scheme.outline,
                              scheme.surfaceContainerLow,
                              scheme.primaryContainer
                            ]
                          : [
                              scheme.surface,
                              const Color(0xFFE3EBFB),
                              scheme.surface
                            ],
                      stops: const [0, .55, 1],
                    ),
                  ),
                  child: child,
                ),
              );
            },
          ),
          onPressed: () =>
              appearance.select(dark ? ThemeMode.light : ThemeMode.dark),
        );
      },
    );
  }
}
