import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:readyagent_client/services/appearance_controller.dart';

import 'local_sidebar_menu_row.dart';

class AppearanceSwitch extends StatelessWidget {
  const AppearanceSwitch({super.key, this.controller, this.collapsed = false});

  final AppearanceController? controller;
  final bool collapsed;

  @override
  Widget build(BuildContext context) {
    final appearance = controller ?? AppearanceController.instance;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appearance,
      builder: (context, mode, _) {
        final dark = mode == ThemeMode.dark;
        final label = dark ? '夜间外观' : '日间外观';
        final action = dark ? '切换到日间模式' : '切换到夜间模式';
        void toggle() =>
            appearance.select(dark ? ThemeMode.light : ThemeMode.dark);

        final icon = SizedBox.square(
          dimension: 24,
          child: dark
              ? const CustomPaint(painter: _MoonAndStar())
              : const Icon(CupertinoIcons.sun_max_fill,
                  size: 24, color: Color(0xFFFFAC09)),
        );
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: collapsed ? 8 : 12),
          child: Semantics(
            button: true,
            label: label,
            hint: action,
            onTap: toggle,
            excludeSemantics: true,
            child: Tooltip(
              message: action,
              child: TextButton(
                onPressed: toggle,
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.onSurface,
                  minimumSize: const Size(double.infinity, 44),
                  padding: EdgeInsets.symmetric(horizontal: collapsed ? 0 : 8),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                child: collapsed
                    ? icon
                    : Row(children: [
                        icon,
                        const SizedBox(width: 10),
                        Expanded(
                            child: Text(label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: sidebarMenuFontSize,
                                    fontWeight: FontWeight.w500))),
                      ]),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MoonAndStar extends CustomPainter {
  const _MoonAndStar();

  static final _crescent = Path.combine(
    PathOperation.difference,
    Path()..addOval(Rect.fromCircle(center: const Offset(10, 14), radius: 8.6)),
    Path()..addOval(Rect.fromCircle(center: const Offset(6, 10), radius: 8.4)),
  );
  static final _star = Path()
    ..moveTo(19.3, 1)
    ..quadraticBezierTo(20, 4.4, 23.3, 5.1)
    ..quadraticBezierTo(20, 5.8, 19.3, 9.1)
    ..quadraticBezierTo(18.6, 5.8, 15.3, 5.1)
    ..quadraticBezierTo(18.6, 4.4, 19.3, 1)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(_crescent, Paint()..color = const Color(0xFFFFF8E7));
    canvas.drawPath(_star, Paint()..color = const Color(0xFFFFE4A6));
  }

  @override
  bool shouldRepaint(_MoonAndStar oldDelegate) => false;
}
