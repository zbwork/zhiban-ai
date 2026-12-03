import 'package:readyagent_ui/themes/night_style.dart';
import 'package:readyagent_client/onboarding/task_guide_target.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:readyagent_client/config/app_config.dart';
import 'package:readyagent_client/config/client_assets.dart';
import 'package:readyagent_client/layout/models/main_nav_item.dart';
import 'package:readyagent_client/layout/widgets/sidebar_nav_item.dart';
import 'package:readyagent_client/routes/route_paths.dart';
import 'package:readyagent_ui/utils/platform_utils.dart';
import 'package:readyagent_ui/widgets/ui_tap_surface.dart';

import 'sidebar_community_section.dart';
import 'appearance_switch.dart';

/// Local workspace navigation: product identity, primary pages, then utilities.
class LocalSidebarContent extends StatelessWidget {
  const LocalSidebarContent({
    super.key,
    required this.navItems,
    required this.collapsed,
    required this.chatUnreadCount,
  });

  final List<MainNavItem> navItems;
  final bool collapsed;
  final int chatUnreadCount;

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).uri.path;
    final scheme = Theme.of(context).colorScheme;
    bool isActive(String path) =>
        location == path || location.startsWith('$path/');

    Widget divider() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child:
              Divider(height: 1, thickness: 1,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.22)),
        );

    final communityLink = _MenuRow(
      label: '官方社群',
      collapsed: collapsed,
      trailingInset: 0,
      icon: const Icon(CupertinoIcons.chat_bubble_2, size: 22),
      onTap: () => showOfficialCommunityDialog(context),
    );

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(collapsed ? 10 : 20, 8, 10, 24),
                child: Row(
                  children: [
                    Image.asset(
                      'assets/sidebar_brand_mark.png',
                      package: ClientAssets.packageName,
                      width: 32,
                      height: 32,
                      semanticLabel: 'ReadyAgent 应用图标',
                      filterQuality: FilterQuality.high,
                    ),
                    if (!collapsed) ...[
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('ReadyAgent',
                                  style: TextStyle(fontSize: 18,
                                      fontWeight: FontWeight.w700, color: scheme.onSurface)),
                            ),
                            Text('装好就能用', style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: scheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              for (final item in navItems)
                _MenuRow(
                  label: item.label,
                  collapsed: collapsed,
                  selected: isActive(item.path),
                  icon: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      Icon(
                          switch (item.path) {
                            RoutePaths.chat => CupertinoIcons.chat_bubble_text,
                            RoutePaths.digitalEmployee =>
                              CupertinoIcons.person_2,
                            RoutePaths.inspire =>
                              CupertinoIcons.square_grid_2x2,
                            RoutePaths.task =>
                              CupertinoIcons.checkmark_rectangle,
                            _ => CupertinoIcons.square,
                          },
                          size: 22),
                      if (item.path == RoutePaths.chat && chatUnreadCount > 0)
                        Positioned(
                            top: -5,
                            right: -8,
                            child: NavUnreadBadge(count: chatUnreadCount)),
                    ],
                  ),
                  onTap: () => context.go(item.path),
                ),
              divider(),
              TaskGuideTarget(
                  id: 'menu.models',
                  child: _MenuRow(
                    label: '模型服务',
                    collapsed: collapsed,
                    selected: isActive(RoutePaths.modelService),
                    icon: const Icon(CupertinoIcons.layers, size: 22),
                    onTap: () => context.push(RoutePaths.modelService),
                  )),
              if ((PlatformUtils.isMacOS || PlatformUtils.isWindows) &&
                  AppConfig.localCodingToolsEnabled)
                TaskGuideTarget(
                    id: 'menu.tools',
                    child: _MenuRow(
                      label: '本地开发工具',
                      collapsed: collapsed,
                      selected: isActive(RoutePaths.localCodingTools),
                      icon: const Icon(
                          CupertinoIcons.chevron_left_slash_chevron_right,
                          size: 22),
                      onTap: () => context.push(RoutePaths.localCodingTools),
                    )),
            ],
          ),
        ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: Column(
            children: [
              const SizedBox(height: 18),
              const Spacer(),
              if (collapsed) ...[
                const AppearanceSwitch(),
                const SizedBox(height: 8),
                communityLink,
              ] else
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Row(
                    children: [
                      Expanded(child: communityLink),
                      const AppearanceSwitch(),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ],
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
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
              ? NightStyle.glass(scheme, BoxDecoration(borderRadius: BorderRadius.circular(10)), selected: true)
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
                  SizedBox(width: 24, height: 24, child: Center(child: icon)),
                  if (!collapsed) ...[
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(label,
                            maxLines: 1,
                            style: TextStyle(
                              color: foreground,
                              fontSize: 15,
                              // Balance CJK line leading beside the centered icon.
                              height: 1.2,
                              leadingDistribution: TextLeadingDistribution.even,
                              fontWeight:
                                  selected ? FontWeight.w600 : FontWeight.w500,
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
