import 'package:readyagent_ui/themes/night_style.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/material.dart';
import 'package:readyagent_client/pages/skills/models/skill_models.dart';
import 'skill_icon.dart';
import 'package:readyagent_client/config/client_assets.dart';

/// Shared skill card with a title-aligned example action and compact content.
class SkillCard extends StatefulWidget {
  const SkillCard(
      {super.key,
      required this.skill,
      required this.onTap,
      this.onAdd,
      this.addLabel = '添加',
      this.categoryName,
      this.onDownload,
      this.onSource,
      this.onUseInCodex,
      this.onUseInClaudeCode,
      this.onShowExample});
  final Skill skill;
  final VoidCallback onTap;
  final VoidCallback? onAdd;
  final String addLabel;
  final String? categoryName;
  final Future<void> Function()? onDownload;
  final VoidCallback? onSource;
  final VoidCallback? onShowExample;
  final Future<void> Function()? onUseInCodex;
  final Future<void> Function()? onUseInClaudeCode;
  @override
  State<SkillCard> createState() => _SkillCardState();
}

class _SkillCardState extends State<SkillCard> {
  bool _hovered = false;
  bool _downloading = false;
  bool _openingDesktop = false;
  final _useMenuController = MenuController();
  Timer? _menuCloseTimer;

  @override
  void dispose() {
    _menuCloseTimer?.cancel();
    super.dispose();
  }

  void _keepMenuOpen() => _menuCloseTimer?.cancel();

  void _scheduleMenuClose() {
    _menuCloseTimer?.cancel();
    _menuCloseTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _useMenuController.close();
    });
  }

  void _showUseMenu() {
    _keepMenuOpen();
    if (_openingDesktop || _downloading || _useMenuController.isOpen) return;
    _useMenuController.open();
  }

  Future<void> _use(String target) async {
    if (_openingDesktop || _downloading) return;
    if (target == 'download') {
      await _download();
      return;
    }
    if (target == 'local') {
      widget.onAdd?.call();
      return;
    }
    setState(() => _openingDesktop = true);
    try {
      await (target == 'claude'
          ? widget.onUseInClaudeCode!
          : widget.onUseInCodex!)();
    } finally {
      if (mounted) setState(() => _openingDesktop = false);
    }
  }

  Future<void> _download() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      await widget.onDownload!();
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  // Each menu row reserves 22 logical pixels. Scale the visible artwork
  // within that slot to account for transparent margins in the source PNG.
  Widget _useMenuLogo(String asset,
      {double artworkFraction = 1, Alignment alignment = Alignment.center}) {
    return ClipRect(
      child: Transform.scale(
        scale: 1 / artworkFraction,
        alignment: alignment,
        child: Image.asset(ClientAssets.path(asset)),
      ),
    );
  }

  Widget _useMenuItem(String value, String label, Widget icon) {
    final colors = Theme.of(context).colorScheme;
    return MenuItemButton(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(236, 42)),
        maximumSize: const WidgetStatePropertyAll(Size(236, 42)),
        padding:
            const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
        foregroundColor: WidgetStatePropertyAll(colors.onSurface),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return colors.secondaryContainer;
          }
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.focused)) {
            return colors.primaryContainer;
          }
          return Colors.transparent;
        }),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        textStyle: const WidgetStatePropertyAll(TextStyle(
            fontSize: 16,
            height: 1.2,
            letterSpacing: 0,
            fontWeight: FontWeight.w400)),
        shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))),
      ),
      leadingIcon: SizedBox(width: 22, height: 22, child: icon),
      onPressed: () {
        _keepMenuOpen();
        _useMenuController.close();
        _use(value);
      },
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.skill;
    final colors = Theme.of(context).colorScheme;
    final tags = s.tags.isNotEmpty
        ? s.tags
        : [if (widget.categoryName != null) widget.categoryName!];
    final hasExample = s.usageExample.trim().isNotEmpty;
    final actionStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
      visualDensity: VisualDensity.standard,
      padding:
          const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const WidgetStatePropertyAll(TextStyle(
          fontSize: 14, fontWeight: FontWeight.w500, letterSpacing: 0)),
      shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(7))),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: NightStyle.glass(colors, BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: _hovered
                    ? colors.primary.withValues(alpha: .35)
                    : colors.outlineVariant.withValues(alpha: .7))), selected: _hovered),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            InkWell(
              onTap: widget.onTap,
              borderRadius: BorderRadius.circular(9),
              child: SkillIcon(
                  iconUrl: s.iconUrl,
                  size: 40,
                  borderRadius: BorderRadius.circular(9)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: widget.onTap,
                          child: Tooltip(
                            message: s.displayTitle,
                            child: Text(s.displayTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 16,
                                    letterSpacing: 0,
                                    height: 1.2,
                                    fontWeight: FontWeight.w600,
                                    color: colors.onSurface)),
                          ),
                        ),
                      ),
                      if (hasExample) ...[
                        const SizedBox(width: 6),
                        TextButton(
                          onPressed: widget.onShowExample ?? widget.onTap,
                          style: TextButton.styleFrom(
                            foregroundColor: colors.primary,
                            padding: EdgeInsets.zero,
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: const TextStyle(
                              fontSize: 13,
                              height: 1.2,
                              letterSpacing: 0,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                          child: const Text('查看示例'),
                        ),
                      ],
                    ],
                  ),
                  if (s.author.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(s.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13,
                              height: 1.2,
                              fontWeight: FontWeight.w400,
                              color: colors.onSurfaceVariant)),
                    ),
                ],
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final tag in tags)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(5)),
                child: Text(tag,
                    style: TextStyle(
                        fontSize: 12, height: 1.2, color: colors.onSurface)),
              ),
            if (s.isPaid) SkillBillingBadge(skill: s),
          ]),
          const SizedBox(height: 12),
          Text(s.description.isEmpty ? '暂无描述' : s.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 14, height: 1.5, color: colors.onSurface)),
          const SizedBox(height: 12),
          if (s.scenarios.isNotEmpty)
            Container(
              height: 56,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(9)),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(CupertinoIcons.smallcircle_circle,
                    size: 16, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('适用场景',
                          style: TextStyle(
                              fontSize: 14,
                              height: 1.2,
                              fontWeight: FontWeight.w600,
                              color: colors.primary)),
                      const SizedBox(height: 2),
                      Text(s.scenarios.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13,
                              height: 1.2,
                              color: colors.onSurface)),
                    ])),
              ]),
            ),
          const Spacer(),
          const SizedBox(height: 8),
          Row(children: [
            if (widget.onSource != null)
              Tooltip(
                  message: s.upstreamUrl,
                  child: TextButton(
                      style: actionStyle.copyWith(
                          foregroundColor: WidgetStateProperty.resolveWith(
                              (states) =>
                                  states.contains(WidgetState.hovered) ||
                                          states.contains(WidgetState.focused)
                                      ? colors.primary
                                      : colors.onSurfaceVariant),
                          padding:
                              const WidgetStatePropertyAll(EdgeInsets.zero)),
                      onPressed: widget.onSource,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        SvgPicture.asset(
                            ClientAssets.path(
                                'assets/images/skill-source-github.svg'),
                            width: 16,
                            height: 16,
                            colorFilter: ColorFilter.mode(
                                colors.onSurfaceVariant, BlendMode.srcIn)),
                        const SizedBox(width: 6),
                        const Text('来源'),
                      ]))),
            const Spacer(),
            if (widget.onAdd != null &&
                (widget.onDownload != null ||
                    widget.onUseInCodex != null ||
                    widget.onUseInClaudeCode != null))
              MenuAnchor(
                controller: _useMenuController,
                alignmentOffset: const Offset(0, 6),
                reservedPadding: const EdgeInsets.all(8),
                style: MenuStyle(
                  alignment: Alignment.bottomLeft,
                  padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
                  backgroundColor: WidgetStatePropertyAll(colors.surface),
                  surfaceTintColor:
                      const WidgetStatePropertyAll(Colors.transparent),
                  shadowColor: WidgetStatePropertyAll(
                      colors.shadow.withValues(alpha: .16)),
                  elevation: const WidgetStatePropertyAll(8),
                  shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(
                          color: colors.outlineVariant.withValues(alpha: .7)))),
                ),
                menuChildren: [
                  MouseRegion(
                    onEnter: (_) => _keepMenuOpen(),
                    onExit: (_) => _scheduleMenuClose(),
                    child: SizedBox(
                        width: 236,
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          _useMenuItem(
                              'local',
                              '在 ReadyAgent 中使用',
                              _useMenuLogo('assets/app_logo.png')),
                          if (widget.onUseInCodex != null)
                            _useMenuItem(
                                'codex',
                                '在 Codex 中使用',
                                _useMenuLogo(
                                    'assets/icons/providers/codex-app-transparent.png',
                                    artworkFraction: 840 / 1254,
                                    alignment: const FractionalOffset(.5, 194 / 414))),
                          if (widget.onUseInClaudeCode != null)
                            _useMenuItem(
                                'claude',
                                '在 Claude Code 中使用',
                                _useMenuLogo(
                                    'assets/icons/providers/claude-app.png',
                                    artworkFraction: 240 / 256,
                                    alignment: const FractionalOffset(.5, 7 / 16))),
                          if (widget.onDownload != null) ...[
                            const Divider(height: 12),
                            _useMenuItem(
                                'download',
                                '下载技能',
                                Icon(CupertinoIcons.arrow_down_to_line,
                                    size: 22, color: colors.onSurfaceVariant)),
                          ],
                        ])),
                  ),
                ],
                child: MouseRegion(
                  onEnter: (_) => _showUseMenu(),
                  onExit: (_) => _scheduleMenuClose(),
                  child: FilledButton(
                    style: actionStyle.copyWith(
                      backgroundColor: WidgetStatePropertyAll(colors.primary),
                      foregroundColor: WidgetStatePropertyAll(NightStyle.enabled(colors) ? colors.onSurface : colors.onPrimary),
                    ),
                    onPressed:
                        _openingDesktop || _downloading ? null : _showUseMenu,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(widget.addLabel),
                      const SizedBox(width: 4),
                      if (_openingDesktop || _downloading)
                        const CupertinoActivityIndicator(radius: 6)
                      else
                        const Icon(CupertinoIcons.chevron_down, size: 12),
                    ]),
                  ),
                ),
              )
            else if (widget.onAdd != null)
              FilledButton(
                  style: actionStyle.copyWith(
                      minimumSize: const WidgetStatePropertyAll(Size(52, 34)),
                      backgroundColor: WidgetStatePropertyAll(colors.primary),
                      foregroundColor:
                          WidgetStatePropertyAll(NightStyle.enabled(colors) ? colors.onSurface : colors.onPrimary)),
                  onPressed: widget.onAdd,
                  child: Text(widget.addLabel)),
          ]),
        ]),
      ),
    );
  }
}

/// 技能来源展示元数据（详情弹框等处共用）。
class SkillSourceMeta {
  const SkillSourceMeta({
    required this.label,
    required this.icon,
    required this.color,
  });

  final String label;
  final IconData icon;
  final Color color;

  factory SkillSourceMeta.fromSkill(Skill skill) {
    switch (skill.source) {
      case 'open_source':
      case 'community':
        return const SkillSourceMeta(
          label: 'GitHub',
          icon: Icons.code_rounded,
          color: Color(0xFF111827),
        );
      case 'third_party':
        return const SkillSourceMeta(
          label: 'ClawHub',
          icon: Icons.public_rounded,
          color: Color(0xFFE11D48),
        );
      case 'internal':
      case 'official':
      default:
        return SkillSourceMeta(
          label: skill.scopeKind == 'tenant' ? '企业技能' : 'SkillHub',
          icon: Icons.extension_rounded,
          color: const Color(0xFF1677FF),
        );
    }
  }
}

String formatSkillInstallCount(int count) {
  if (count <= 0) return '0';
  if (count >= 10000) {
    final value = count / 10000;
    final text =
        value >= 10 ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
    return '${text.replaceAll('.0', '')}万';
  }
  if (count >= 1000) {
    final value = count / 1000;
    final text =
        value >= 10 ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
    return '${text.replaceAll('.0', '')}千';
  }
  return count.toString();
}

class SkillBillingBadge extends StatelessWidget {
  const SkillBillingBadge({
    super.key,
    required this.skill,
    this.fontSize = 10,
    this.padding = const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
  });

  final Skill skill;
  final double fontSize;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final isPaid = skill.isPaid;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: isPaid ? const Color(0xFFFFF7ED) : const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        skill.billingBadgeText,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          color: isPaid ? const Color(0xFFD97706) : const Color(0xFF059669),
          height: 1.3,
        ),
      ),
    );
  }
}
