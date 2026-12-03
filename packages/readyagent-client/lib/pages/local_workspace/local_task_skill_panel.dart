import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:readyagent_ui/readyagent_ui.dart';
import 'services/local_workspace_store.dart';
import '../skills/widgets/skill_icon.dart';

enum SkillExampleAction { select, insert, replace }

/// A global library for the current message, never an employee binding editor.
class LocalTaskSkillPanel extends StatefulWidget {
  const LocalTaskSkillPanel({
    super.key,
    required this.skills,
    required this.onUse,
    required this.onClose,
    required this.onExample,
    this.loading = false,
    this.error,
    this.onRetry,
  });
  final List<LocalRow> skills;
  final Future<void> Function(LocalRow, SkillExampleAction) onUse;
  final VoidCallback onClose;
  final ValueChanged<LocalRow> onExample;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;
  @override
  State<LocalTaskSkillPanel> createState() => _LocalTaskSkillPanelState();
}

class _LocalTaskSkillPanelState extends State<LocalTaskSkillPanel> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  String? _busy;
  String? _error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _use(LocalRow skill, SkillExampleAction action) async {
    if (_busy != null) return;
    setState(() {
      _busy = skill['id'] as String;
      _error = null;
    });
    try {
      await widget.onUse(skill, action);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is StateError ? e.message.toString() : '技能准备失败，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  List<String> _tags(LocalRow skill) => (skill['tags'] as List? ?? [])
      .whereType<String>()
      .where((tag) => tag.trim().isNotEmpty)
      .toList();

  Widget _tagBadges(LocalRow skill, ColorScheme scheme) => Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final tag in _tags(skill))
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(
                    alpha: scheme.brightness == Brightness.dark ? .18 : .08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(tag,
                  style: TextStyle(
                      fontSize: 10, height: 1.2, color: scheme.primary)),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final query = _search.text.trim().toLowerCase();
    final rows = widget.skills
        .where(
          (s) =>
              '${s['name']} ${s['description']} ${s['scenarios']} ${s['tags']}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    final error = _error ?? widget.error;
    final actionStyle = TextButton.styleFrom(
      foregroundColor: scheme.primary,
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
      minimumSize: const Size(40, 30),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_busy == null) widget.onClose();
        }
      },
      child: SizedBox(
        key: const ValueKey('local-task-skill-panel'),
        height: (MediaQuery.sizeOf(context).height * .38).clamp(220.0, 320.0),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: UiSearchField(
              controller: _search,
              focusNode: _searchFocus,
              height: 34,
              borderRadius: 9,
              hintText: '搜索技能、标签或适用场景',
              onChanged: (_) => setState(() {}),
              onClear: () => setState(() => _search.clear()),
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(children: [
                Expanded(
                    child: Text(error,
                        style: TextStyle(color: scheme.error, fontSize: 12))),
                if (widget.onRetry != null)
                  TextButton(
                      onPressed: widget.onRetry, child: const Text('重试')),
              ]),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
            child: Text('全部技能 · ${rows.length}',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ),
          Expanded(
            child: widget.loading && widget.skills.isEmpty
                ? const Center(child: CupertinoActivityIndicator())
                : rows.isEmpty
                    ? const Center(child: Text('没有匹配的技能'))
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                        itemCount: rows.length,
                        itemBuilder: (context, index) {
                          final skill = rows[index];
                          return Material(
                              color: Colors.transparent,
                              child: InkWell(
                                key: ValueKey('task-skill-${skill['id']}'),
                                borderRadius: BorderRadius.circular(8),
                                hoverColor:
                                    scheme.primary.withValues(alpha: .06),
                                onTap: _busy == null
                                    ? () =>
                                        _use(skill, SkillExampleAction.select)
                                    : null,
                                child: Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 8),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10),
                                      child: LayoutBuilder(
                                          builder: (context, constraints) =>
                                              Row(children: [
                                                SkillIcon(
                                                    iconUrl: skill['icon_url']
                                                            as String? ??
                                                        '',
                                                    size: 24,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            6)),
                                                const SizedBox(width: 12),
                                                SizedBox(
                                                    width:
                                                        (constraints.maxWidth *
                                                                .33)
                                                            .clamp(90.0, 190.0),
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Text(
                                                            skill['name']
                                                                as String,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: TextStyle(
                                                                fontSize: 13,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                                color: scheme
                                                                    .onSurface)),
                                                        if (_tags(skill)
                                                            .isNotEmpty) ...[
                                                          const SizedBox(
                                                              height: 5),
                                                          _tagBadges(
                                                              skill, scheme),
                                                        ],
                                                      ],
                                                    )),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                    child: Text(
                                                        _scenario(skill),
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                            fontSize: 12,
                                                            color: scheme
                                                                .onSurfaceVariant
                                                                .withValues(
                                                                    alpha: scheme.brightness == Brightness.dark ? 1 : .7)))),
                                                if (_busy == skill['id'])
                                                  const CupertinoActivityIndicator(
                                                      radius: 8)
                                                else
                                                  TextButton(
                                                      style: actionStyle,
                                                      onPressed: _busy == null
                                                          ? () => _use(
                                                              skill,
                                                              SkillExampleAction
                                                                  .select)
                                                          : null,
                                                      child: const Text('使用')),
                                                SizedBox(
                                                    height: 12,
                                                    child: VerticalDivider(
                                                        width: 12,
                                                        color: scheme
                                                            .outlineVariant)),
                                                TextButton(
                                                    style: actionStyle,
                                                    onPressed: _busy == null
                                                        ? () => widget
                                                            .onExample(skill)
                                                        : null,
                                                    child: const Text('示例')),
                                              ])),
                                    )),
                              ));
                        }),
          ),
        ]),
      ),
    );
  }

  String _scenario(LocalRow skill) {
    final scenarios = skill['scenarios'];
    return scenarios is List && scenarios.isNotEmpty
        ? scenarios.join(' · ')
        : skill['description'] as String? ?? '';
  }
}

String skillExample(LocalRow skill) {
  final example = (skill['usage_example'] as String? ?? '').trim();
  return example.isEmpty
      ? '请使用${skill['name']}处理以下任务：\n【任务目标】\n\n参考材料：\n【补充材料或上传附件】'
      : example;
}
