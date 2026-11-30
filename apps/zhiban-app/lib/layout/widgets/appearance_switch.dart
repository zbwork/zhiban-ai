import 'package:zhiban_ui/themes/night_style.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:zhiban_client/services/appearance_controller.dart';
import 'package:zhiban_ui/widgets/ui_tap_surface.dart';

class AppearanceSwitch extends StatelessWidget {
  const AppearanceSwitch({super.key, required this.collapsed, this.controller});
  final bool collapsed;
  final AppearanceController? controller;

  @override
  Widget build(BuildContext context) {
    final appearance = controller ?? AppearanceController.instance;
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appearance,
      builder: (context, mode, _) {
        if (collapsed) {
          return IconButton(
            tooltip: mode == ThemeMode.dark ? '切换到日间模式' : '切换到夜间模式',
            icon: Icon(
                mode == ThemeMode.dark
                    ? CupertinoIcons.sun_max
                    : CupertinoIcons.moon,
                size: 20),
            onPressed: () => appearance.select(
                mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: NightStyle.glass(scheme, BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: .5)),
            )),
            child: Row(children: [
              for (final option in [ThemeMode.light, ThemeMode.dark])
                Expanded(
                    child: Semantics(
                  button: true,
                  selected: mode == option,
                  child: UiTapSurface(
                    borderRadius: BorderRadius.circular(7),
                    color: mode == option
                        ? scheme.primaryContainer
                        : Colors.transparent,
                    onTap: () => appearance.select(option),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                                option == ThemeMode.light
                                    ? CupertinoIcons.sun_max
                                    : CupertinoIcons.moon,
                                size: 16,
                                color: mode == option
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant),
                            const SizedBox(width: 5),
                            Text(option == ThemeMode.light ? '日间' : '夜间',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: mode == option
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant)),
                          ]),
                    ),
                  ),
                )),
            ]),
          ),
        );
      },
    );
  }
}
