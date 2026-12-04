import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:readyagent_client/services/appearance_controller.dart';

class AppearanceSwitch extends StatelessWidget {
  const AppearanceSwitch({super.key, this.controller, this.collapsed = false});

  final AppearanceController? controller;
  final bool collapsed;

  @override
  Widget build(BuildContext context) {
    final appearance = controller ?? AppearanceController.instance;
    final scheme = Theme.of(context).colorScheme;
    const sun = Color(0xFFC88918);
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appearance,
      builder: (context, mode, _) {
        final dark = mode == ThemeMode.dark;
        if (collapsed) {
          return IconButton(
            tooltip: dark ? '切换到日间模式' : '切换到夜间模式',
            onPressed: () =>
                appearance.select(dark ? ThemeMode.light : ThemeMode.dark),
            icon: Icon(dark ? CupertinoIcons.moon : CupertinoIcons.sun_max,
                size: 20, color: dark ? scheme.onSurface : sun),
          );
        }

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6.5),
          child: SizedBox(
            width: double.infinity,
            child: CupertinoSlidingSegmentedControl<ThemeMode>(
              groupValue: mode,
              backgroundColor: dark
                  ? scheme.surfaceContainerLow
                  : Color.alphaBlend(
                      scheme.primary.withValues(alpha: 0.085), scheme.surface),
              thumbColor: dark ? scheme.surfaceContainerHigh : scheme.surface,
              padding: const EdgeInsets.all(3),
              onValueChanged: (selected) {
                if (selected != null) appearance.select(selected);
              },
              children: {
                for (final choice in [ThemeMode.light, ThemeMode.dark])
                  choice: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        choice == ThemeMode.light
                            ? CupertinoIcons.sun_max
                            : CupertinoIcons.moon,
                        size: 16,
                        color: choice == ThemeMode.light && !dark
                            ? sun
                            : choice == mode
                                ? scheme.onSurface
                                : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 5),
                      Text(choice == ThemeMode.light ? '日间' : '夜间',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: choice == mode
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: choice == mode
                                ? scheme.onSurface
                                : scheme.onSurfaceVariant,
                          )),
                    ],
                  ),
              },
            ),
          ),
        );
      },
    );
  }
}
