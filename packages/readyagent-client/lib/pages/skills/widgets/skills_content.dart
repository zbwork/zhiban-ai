import 'package:readyagent_client/pages/skills/widgets/skills_feedback.dart';
import 'package:readyagent_client/pages/skills/models/skill_models.dart';
import 'package:readyagent_client/pages/skills/providers/skills_providers.dart';
import 'package:readyagent_client/pages/skills/widgets/skill_card.dart';
import 'package:flutter/material.dart';
import 'package:visibility_detector/visibility_detector.dart';

class SkillsContent extends StatelessWidget {
  const SkillsContent({
    required this.state,
    required this.scrollController,
    required this.onSkillTap,
    required this.onSkillAdd,
    required this.onLoadMore,
    this.addLabel,
    this.onSkillDownload,
    this.onSkillSource,
    this.onSkillExample,
    this.onSkillUseInCodex,
    this.onSkillUseInClaudeCode,
    super.key,
  });

  final SkillsListState state;
  final ScrollController scrollController;
  final ValueChanged<Skill> onSkillTap;

  /// 卡片尾部「添加」直达按钮（F03 §1.5.4 技能广场闭环）。
  final ValueChanged<Skill> onSkillAdd;
  final VoidCallback onLoadMore;
  final String Function(Skill)? addLabel;
  final Future<void> Function(Skill)? onSkillDownload;
  final ValueChanged<Skill>? onSkillSource;
  final ValueChanged<Skill>? onSkillExample;
  final Future<void> Function(Skill)? onSkillUseInCodex;
  final Future<void> Function(Skill)? onSkillUseInClaudeCode;

  @override
  Widget build(BuildContext context) {
    final bool showListLoading = state.skills.isEmpty && state.isLoading;
    final bool showLoadMoreLoading = state.skills.isNotEmpty && state.isLoading;
    if (state.skills.isEmpty && !showListLoading) {
      return SkillsEmpty(error: state.error);
    }

    final categoryNames = <int, String>{
      for (final c in state.categories) c.id: c.name,
    };
    String? categoryNameOf(Skill skill) {
      final id = skill.categoryId;
      if (id == null) return null;
      return categoryNames[id];
    }

    final list = ListView(
      controller: scrollController,
      // 顶部留白：卡片区不贴筛选栏。
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
      children: [
        if (showListLoading) ...[
          const SkillsShimmerLoading(),
          const SizedBox(height: 12),
        ],
        if (state.error != null) ...[
          SkillsInlineMessage(
            icon: Icons.info_outline_rounded,
            text: state.error!,
            backgroundColor: const Color(0xFFFFF4ED),
            textColor: const Color(0xFFB54708),
          ),
          const SizedBox(height: 12),
        ],
        LayoutBuilder(builder: (context, constraints) {
          final columns = constraints.maxWidth >= 820
              ? 3
              : constraints.maxWidth >= 540
                  ? 2
                  : 1;
          final textWidth =
              (constraints.maxWidth - (columns - 1) * 12) / columns - 24;
          var descriptionHeight = 21.0;
          for (final skill in state.skills) {
            final painter = TextPainter(
              text: TextSpan(
                  text: skill.description.isEmpty ? '暂无描述' : skill.description,
                  style: DefaultTextStyle.of(context)
                      .style
                      .copyWith(fontSize: 14, height: 1.5)),
              maxLines: 2,
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout(maxWidth: textWidth);
            if (painter.height > descriptionHeight) {
              descriptionHeight = painter.height;
            }
            painter.dispose();
          }
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: state.skills.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              // 示例入口与标题同行，卡片保留身份、标签、描述、场景和操作。
              mainAxisExtent: 220 + descriptionHeight,
            ),
            itemBuilder: (context, index) => SkillCard(
              skill: state.skills[index],
              onUseInCodex: onSkillUseInCodex == null
                  ? null
                  : () => onSkillUseInCodex!(state.skills[index]),
              onUseInClaudeCode: onSkillUseInClaudeCode == null
                  ? null
                  : () => onSkillUseInClaudeCode!(state.skills[index]),
              onDownload: onSkillDownload == null
                  ? null
                  : () => onSkillDownload!(state.skills[index]),
              onSource: onSkillSource == null
                  ? null
                  : () => onSkillSource!(state.skills[index]),
              onShowExample: onSkillExample == null
                  ? null
                  : () => onSkillExample!(state.skills[index]),
              addLabel: addLabel?.call(state.skills[index]) ?? '添加',
              categoryName: categoryNameOf(state.skills[index]),
              onTap: () => onSkillTap(state.skills[index]),
              onAdd: () => onSkillAdd(state.skills[index]),
            ),
          );
        }),
        if (showLoadMoreLoading) ...[
          const SizedBox(height: 16),
          const SkillsLoadingItem(),
        ] else if (!state.hasReachedMax && state.skills.isNotEmpty) ...[
          const SizedBox(height: 16),
          _LoadMoreTrigger(onLoadMore: onLoadMore),
        ],
      ],
    );

    return list;
  }
}

class _LoadMoreTrigger extends StatelessWidget {
  const _LoadMoreTrigger({required this.onLoadMore});

  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    return VisibilityDetector(
      key: const Key('skills-load-more'),
      onVisibilityChanged: (info) {
        if (info.visibleFraction > 0) onLoadMore();
      },
      child: const Center(
        child: Text(
          '继续下滑加载更多技能',
          style: TextStyle(
            fontSize: 13,
            color: Color(0xFF98A2B3),
          ),
        ),
      ),
    );
  }
}
