import 'package:flutter/material.dart';
import 'package:readyagent_ui/readyagent_ui.dart';

import '../../config/client_assets.dart';
import '../digital_employee/widgets/agent_card.dart';

class CustomEmployeeCard extends StatelessWidget {
  const CustomEmployeeCard({super.key});

  static const _title = '定制数字员工';
  static const _description = '按团队的业务流程，定制专属数字员工。';
  static const _action = '联系商务';

  static bool matches(String keyword) =>
      '$_title $_description $_action'.contains(keyword.trim());

  void _contact(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => UiContentDialog(
        size: UiDialogSize.compact,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              UiSheetHeader(
                title: _action,
                subtitle: '微信扫码加入 ReadyAgent 官方社群，咨询数字员工定制。',
                onClose: () => Navigator.of(context).pop(),
              ),
              const SizedBox(height: 18),
              ColoredBox(
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Image.asset('assets/images/community_qr.png',
                      package: ClientAssets.packageName,
                      width: 212,
                      height: 212,
                      semanticLabel: 'ReadyAgent 官方社群二维码'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return Container(
      constraints: BoxConstraints(minHeight: agentCardHeight(context)),
      decoration: BoxDecoration(
        gradient: LinearGradient(
            colors: dark
                ? const [Color(0xff101c2a), Color(0xff162e47)]
                : const [Colors.white, Color(0xffedf4ff)]),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: dark ? const Color(0xff345370) : const Color(0xffc7d9ff)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(children: [
        Expanded(
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_title,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface)),
            const SizedBox(height: 6),
            Text(_description,
                style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: scheme.onSurfaceVariant)),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => _contact(context),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xff2166fa),
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              iconAlignment: IconAlignment.end,
              icon: const Icon(Icons.arrow_forward_rounded, size: 15),
              label: const Text(_action),
            ),
          ],
        )),
        const SizedBox(width: 8),
        const CustomPaint(size: Size(86, 90), painter: _GlassCubes()),
      ]),
    );
  }
}

class _GlassCubes extends CustomPainter {
  const _GlassCubes();

  @override
  void paint(Canvas canvas, Size size) {
    final shadow = Paint()
      ..color = const Color(0x402769db)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    canvas.drawOval(const Rect.fromLTWH(14, 66, 60, 13), shadow);

    void cube(Offset top, List<Color> colors) {
      final left = top + const Offset(-24, 12);
      final right = top + const Offset(24, 12);
      final middle = top + const Offset(0, 24);
      const down = Offset(0, 27);
      void face(List<Offset> points, Color a, Color b) {
        final path = Path()..addPolygon(points, true);
        canvas.drawPath(
            path,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [a, b],
              ).createShader(path.getBounds()));
      }

      face([left, middle, middle + down, left + down], colors[1], colors[2]);
      face([middle, right, right + down, middle + down], colors[2], colors[3]);
      face([top, right, middle, left], colors[0], colors[1]);
    }

    cube(const Offset(57, 6), const [
      Color(0xffa0d3ff),
      Color(0xff668fff),
      Color(0xff3166fc),
      Color(0xff79beff)
    ]);
    cube(const Offset(31, 30), const [
      Color(0xedffffff),
      Color(0xbdd6edff),
      Color(0x828ebcff),
      Color(0x97ebf9ff)
    ]);
  }

  @override
  bool shouldRepaint(_GlassCubes oldDelegate) => false;
}
