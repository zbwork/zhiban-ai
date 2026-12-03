import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/skill_example_artifact.dart';

/// The same real PDF page viewer is used in the dialog and fullscreen overlay.
class SkillArtifactPreview extends StatefulWidget {
  const SkillArtifactPreview(
      {super.key,
      required this.artifact,
      this.fullscreen = false,
      this.initialPage = 0,
      this.onPageChanged,
      this.onDownload});
  final SkillExampleArtifact artifact;
  final bool fullscreen;
  final int initialPage;
  final ValueChanged<int>? onPageChanged;
  final Future<void> Function(String)? onDownload;
  @override
  State<SkillArtifactPreview> createState() => _SkillArtifactPreviewState();
}

class _SkillArtifactPreviewState extends State<SkillArtifactPreview> {
  late int _page = widget.initialPage;
  final _thumbs = ScrollController();
  final _transform = TransformationController();
  bool _downloading = false;
  String? _error;
  @override
  void dispose() {
    _thumbs.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _change(int value) {
    if (value < 0 || value >= widget.artifact.pages.length) return;
    setState(() {
      _page = value;
      _transform.value = Matrix4.identity();
    });
    widget.onPageChanged?.call(value);
    if (_thumbs.hasClients) {
      _thumbs.animateTo(
          (value * 110.0).clamp(0.0, _thumbs.position.maxScrollExtent),
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut);
    }
  }

  Future<void> _fullscreen() async {
    await showDialog<void>(
        context: context,
        useSafeArea: false,
        builder: (ctx) => Dialog.fullscreen(
              child: SafeArea(
                  child: SkillArtifactPreview(
                      artifact: widget.artifact,
                      fullscreen: true,
                      initialPage: _page,
                      onPageChanged: _change,
                      onDownload: widget.onDownload)),
            ));
  }

  Future<void> _download(String format) async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _error = null;
    });
    try {
      await (widget.onDownload ?? widget.artifact.download)(format);
    } catch (_) {
      if (mounted) setState(() => _error = '下载失败，请重试');
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pages = widget.artifact.pages;
    if (pages.isEmpty) return const Center(child: Text('暂无成品预览'));
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _change(_page - 1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _change(_page + 1),
        if (widget.fullscreen)
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).pop(),
      },
      child: Focus(
          autofocus: widget.fullscreen,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Icon(CupertinoIcons.tv, size: 20, color: scheme.onSurface),
                    const SizedBox(width: 8),
                    const Text('成品预览',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text('${pages.length} 页 · PPTX / PDF',
                            style: TextStyle(
                                fontSize: 12, color: scheme.onSurfaceVariant),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis)),
                    TextButton.icon(
                        style: TextButton.styleFrom(
                            foregroundColor: scheme.primary),
                        onPressed: widget.fullscreen
                            ? () => Navigator.of(context).pop()
                            : _fullscreen,
                        icon: Icon(
                            widget.fullscreen
                                ? CupertinoIcons.arrow_down_right_arrow_up_left
                                : CupertinoIcons.arrow_up_left_arrow_down_right,
                            size: 15),
                        label: Text(widget.fullscreen ? '退出全屏' : '全屏')),
                  ]),
                  const SizedBox(height: 8),
                  Expanded(
                      child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: ColoredBox(
                            color: scheme.surfaceContainerLowest,
                            child: InteractiveViewer(
                              transformationController: _transform,
                              minScale: 1,
                              maxScale: 4,
                              child: SizedBox.expand(
                                  child: Image.asset(pages[_page].image,
                                    bundle: widget.artifact.bundle,
                                      key: ValueKey('artifact-page-$_page'),
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, __, ___) =>
                                          const Center(
                                              child:
                                                  Text('此页预览加载失败，请下载成品查看')))),
                            ),
                          ))),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    IconButton(
                        tooltip: '上一页',
                        onPressed: _page > 0 ? () => _change(_page - 1) : null,
                        icon:
                            const Icon(CupertinoIcons.chevron_left, size: 16)),
                    SizedBox(
                        width: 76,
                        child: Text('${_page + 1} / ${pages.length}',
                            textAlign: TextAlign.center)),
                    IconButton(
                        tooltip: '下一页',
                        onPressed: _page + 1 < pages.length
                            ? () => _change(_page + 1)
                            : null,
                        icon:
                            const Icon(CupertinoIcons.chevron_right, size: 16)),
                    IconButton(
                        tooltip: '放大',
                        onPressed: () => _transform.value = Matrix4.identity()
                          ..scaleByDouble(2, 2, 1, 1),
                        icon: const Icon(CupertinoIcons.zoom_in, size: 17)),
                    IconButton(
                        tooltip: '重置缩放',
                        onPressed: () => _transform.value = Matrix4.identity(),
                        icon: const Icon(CupertinoIcons.arrow_counterclockwise,
                            size: 16)),
                  ]),
                  SizedBox(
                      height: 64,
                      child: ListView.separated(
                          controller: _thumbs,
                          scrollDirection: Axis.horizontal,
                          itemCount: pages.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, i) => Semantics(
                                button: true,
                                selected: i == _page,
                                label: '第 ${i + 1} 页',
                                child: InkWell(
                                    onTap: () => _change(i),
                                    child: Container(
                                        width: 102,
                                        padding: const EdgeInsets.all(3),
                                        decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            border: Border.all(
                                                color: i == _page
                                                    ? scheme.primary
                                                    : scheme.outlineVariant,
                                                width: i == _page ? 2 : 1)),
                                        child: Image.asset(pages[i].thumbnail,
                                          bundle: widget.artifact.bundle,
                                            fit: BoxFit.contain,
                                            errorBuilder: (_, __, ___) =>
                                                Center(
                                                    child: Text('${i + 1}'))))),
                              ))),
                  const SizedBox(height: 10),
                  const Divider(height: 1),
                  const SizedBox(height: 10),
                  Row(children: [
                    Icon(CupertinoIcons.doc, size: 18, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(
                            widget.artifact.files['pptx']?.name ??
                                widget.artifact.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13))),
                    const SizedBox(width: 10),
                    PopupMenuButton<String>(
                      tooltip: '下载成品',
                      enabled: !_downloading,
                      onSelected: _download,
                      itemBuilder: (_) => [
                        for (final format in widget.artifact.files.keys)
                          PopupMenuItem(
                              value: format,
                              child: Text('下载 ${format.toUpperCase()}'))
                      ],
                      child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(color: scheme.outlineVariant)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (_downloading)
                              const CupertinoActivityIndicator(radius: 7)
                            else
                              const Icon(CupertinoIcons.arrow_down_to_line,
                                  size: 15),
                            const SizedBox(width: 6),
                            Text(_downloading ? '保存中…' : '下载成品',
                                style: const TextStyle(fontSize: 13)),
                            const SizedBox(width: 6),
                            const Icon(CupertinoIcons.chevron_down, size: 12),
                          ])),
                    ),
                  ]),
                  if (_error != null)
                    Text(_error!,
                        style: TextStyle(color: scheme.error, fontSize: 12)),
                ]),
          )),
    );
  }
}
