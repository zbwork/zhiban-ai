import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:readyagent_ui/readyagent_ui.dart';
import '../models/skill_models.dart';
import '../services/skill_example_artifact.dart';
import 'skill_artifact_preview.dart';
import 'skill_gallery_theme.dart';
import 'skill_icon.dart';

/// A finished example and its exact prompt. Filling a draft never sends it.
class SkillExampleSheet extends StatefulWidget {
  const SkillExampleSheet(
      {super.key,
      required this.skill,
      required this.onClose,
      required this.onFill,
      this.hasDraft = false,
      this.artifact});
  final Skill skill;
  final VoidCallback onClose;
  final Future<void> Function(bool replace) onFill;
  final bool hasDraft;
  final SkillExampleArtifact? artifact;
  @override
  State<SkillExampleSheet> createState() => _SkillExampleSheetState();
}

class _SkillExampleSheetState extends State<SkillExampleSheet> {
  final _scroll = ScrollController();
  final _fillMenuKey = GlobalKey<PopupMenuButtonState<bool>>();
  bool _busy = false;
  bool _copied = false;
  String? _error;
  String get _prompt => widget.artifact?.prompt ?? widget.skill.usageExample;
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _fill(bool replace) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onFill(replace);
    } catch (e) {
      if (mounted) {
        setState(() =>
            _error = e is StateError ? e.message.toString() : '技能准备失败，请重试');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: _prompt));
      if (mounted) setState(() => _copied = true);
    } catch (_) {
      if (mounted) setState(() => _error = '复制失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: skillGalleryTheme(Theme.of(context)),
        child: DefaultTextStyle.merge(
            style: skillGalleryTextStyle,
            child: Builder(builder: _buildContent)),
      );

  Widget _promptPane(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final style = FilledButton.styleFrom(
        minimumSize: const Size(116, 40),
        backgroundColor: colors.primary,
        foregroundColor: colors.onPrimary,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)));
    return Padding(
        padding: const EdgeInsets.all(20),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(CupertinoIcons.text_quote, size: 19, color: colors.onSurface),
            const SizedBox(width: 8),
            const Expanded(
                child: Text('对应提示词',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
            TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: colors.onSurface),
                onPressed: _copy,
                icon: const Icon(CupertinoIcons.doc_on_doc, size: 15),
                label: Text(_copied ? '已复制' : '复制示例')),
          ]),
          const SizedBox(height: 8),
          Expanded(
              child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: const EdgeInsets.only(right: 12, bottom: 16),
                    child: SelectableText(_prompt,
                        style: TextStyle(
                            fontSize: 15,
                            height: 1.65,
                            color: colors.onSurface)),
                  ))),
          const Divider(height: 24),
          Text(_error ?? '填入后可继续修改，不会自动发送。',
              style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color:
                      _error == null ? colors.onSurfaceVariant : colors.error)),
          const SizedBox(height: 12),
          if (widget.hasDraft)
            PopupMenuButton<bool>(
              key: _fillMenuKey,
              enabled: !_busy,
              tooltip: '选择填入方式',
              onSelected: _fill,
              itemBuilder: (_) => const [
                PopupMenuItem(value: false, child: Text('追加到草稿')),
                PopupMenuItem(value: true, child: Text('替换草稿'))
              ],
              child: FilledButton(
                  style: style,
                  onPressed: _busy
                      ? null
                      : () => _fillMenuKey.currentState?.showButtonMenu(),
                  child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Expanded(
                            child: Text(_busy ? '准备中…' : '填入对话',
                                textAlign: TextAlign.center)),
                        const Icon(CupertinoIcons.chevron_down, size: 14)
                      ])),
            )
          else
            FilledButton.icon(
                style: style,
                onPressed: _busy ? null : () => _fill(false),
                icon: _busy
                    ? const CupertinoActivityIndicator(radius: 7)
                    : const Icon(CupertinoIcons.arrow_right, size: 15),
                label: Text(_busy ? '准备中…' : '填入对话')),
        ]));
  }

  Widget _buildContent(BuildContext context) {
    final s = widget.skill;
    final artifact = widget.artifact;
    final colors = Theme.of(context).colorScheme;
    return PopScope(
        canPop: !_busy,
        child: Material(
            color: colors.surface,
            child: SafeArea(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                  Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 18),
                      color: colors.surfaceContainerLowest,
                      child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SkillIcon(iconUrl: s.iconUrl, size: 42),
                            const SizedBox(width: 12),
                            Expanded(
                                child: UiSheetHeader(
                                    title: artifact == null
                                        ? '使用示例'
                                        : s.displayTitle,
                                    subtitle: artifact?.title ?? s.displayTitle,
                                    onClose: widget.onClose,
                                    closeEnabled: !_busy)),
                          ])),
                  const Divider(height: 1),
                  Expanded(
                      child: artifact == null
                          ? _promptPane(context)
                          : LayoutBuilder(builder: (context, box) {
                              if (box.maxWidth >= 800) {
                                return Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                          flex: 63,
                                          child: SkillArtifactPreview(
                                              artifact: artifact)),
                                      VerticalDivider(
                                          width: 1,
                                          thickness: 1,
                                          color: colors.outlineVariant),
                                      Expanded(
                                          flex: 37,
                                          child: _promptPane(context)),
                                    ]);
                              }
                              return DefaultTabController(
                                  length: 2,
                                  child: Column(children: [
                                    const TabBar(tabs: [
                                      Tab(text: '成品预览'),
                                      Tab(text: '对应提示词')
                                    ]),
                                    Expanded(
                                        child: TabBarView(children: [
                                      SkillArtifactPreview(artifact: artifact),
                                      _promptPane(context)
                                    ])),
                                  ]));
                            })),
                ]))));
  }
}
