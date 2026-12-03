import 'package:flutter/material.dart';
import 'package:readyagent_ui/readyagent_ui.dart';

enum SkillsTab { market, mine }

/// 「技能广场 / 我的技能」分段切换（shadcn segmented 风格）。
class SkillsTabSwitcher extends StatelessWidget {
  const SkillsTabSwitcher({
    super.key,
    required this.tab,
    required this.compact,
    required this.onChanged,
  });

  final SkillsTab tab;
  final bool compact;
  final ValueChanged<SkillsTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return UiSegmentedTabs<SkillsTab>(
      expand: compact,
      trackColor: scheme.surfaceContainerLow,
      trackRadius: 10,
      fontSize: 13,
      activeColor: scheme.onSurface,
      inactiveColor: scheme.onSurfaceVariant,
      segmentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      current: tab,
      onChanged: onChanged,
      tabs: const [
        UiSegmentedTab(value: SkillsTab.market, label: '技能广场'),
        UiSegmentedTab(value: SkillsTab.mine, label: '我的技能'),
      ],
    );
  }
}
