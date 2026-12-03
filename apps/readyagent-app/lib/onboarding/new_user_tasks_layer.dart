import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:readyagent_client/onboarding/task_guide_target.dart';
import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/model_service/providers/model_service_providers.dart';
import 'package:readyagent_client/routes/route_paths.dart';
import 'package:readyagent_ui/widgets/ui_sheet_header.dart';
import 'new_user_tasks_state.dart';

/// Desktop local-workspace task UI only. Business dialogs and actions are owned
/// by their existing pages; touching a target yields the mask to those controls.
class NewUserTasksLayer extends ConsumerStatefulWidget {
  const NewUserTasksLayer({super.key, required this.child, this.autoStart = false});
  final bool autoStart;
  final Widget child;
  @override
  ConsumerState<NewUserTasksLayer> createState() => _NewUserTasksLayerState();
}

class _NewUserTasksLayerState extends ConsumerState<NewUserTasksLayer> {
  final _registry = TaskGuideRegistry();
  final _stackKey = GlobalKey();
  Timer? _tracking;
  Timer? _completionTimer;
  bool _completionScheduled = false;
  bool _completionVisible = false;
  int? _step;
  bool _expanded = false;
  bool _replaying = false;
  bool _interacting = false;
  bool _manual = false;
  Rect? _rect;
  List<Rect> _spotlights = const [];
  bool _menuOpen = false;
  String? _target;
  String? _scrolledTarget;
  int _providerRevision = 0;
  String _path = '';
  bool _beeSelected = false;
  String _applyVendor = 'codex';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (widget.autoStart) {
        try {
          await ref.read(newUserTasksProvider.future);
          if (!mounted) return;
          _start(0);
        } catch (_) { /* Keep the tools page usable if progress is unavailable. */ }
      }
      try {
        final providers = await ref.read(modelProvidersProvider.future);
        if (mounted) await _observeProviders(providers);
      } catch (_) {/* Keep unknown configuration incomplete. */}
    });
  }

  @override
  void dispose() {
    _tracking?.cancel();
    _completionTimer?.cancel();
    super.dispose();
  }

  Future<void> _observeProviders(List<AiProviderConfig> providers) async {
    if (_replaying) return;
    final revision = ++_providerRevision;
    final store = ref.read(modelServiceStoreProvider);
    var configured = false;
    try {
      for (final provider
          in providers.where((p) => p.catalogId == 'beebridge' && p.enabled)) {
        if (provider.models.any((m) => m.enabled) &&
            provider.baseUrl.isNotEmpty &&
            (await store.getApiKey(provider.id))?.trim().isNotEmpty == true) {
          configured = true;
        }
      }
      if (!mounted || _replaying || revision != _providerRevision) return;
      await ref
          .read(newUserTasksProvider.notifier)
          .record('service.bee', configured);
    } catch (_) {/* Unknown is not a successful configuration. */}
  }

  void _record(String id, bool complete) {
    if (!mounted || _replaying) return;
    unawaited(ref.read(newUserTasksProvider.notifier).record(id, complete));
  }

  void _start([int? step]) {
    final progress = ref.read(newUserTasksProvider).value;
    if (progress == null) return;
    final next = step ?? progress.nextStep;
    if (next < 0) return;
    setState(() {
      _step = next;
      _interacting = false;
      _manual = false;
      _expanded = false;
      _rect = null;
      _spotlights = const [];
      _menuOpen = false;
      _scrolledTarget = null;
      _beeSelected = false;
    });
    if (_replaying || widget.autoStart) {
      final route = next == 1 ? RoutePaths.modelService : RoutePaths.localCodingTools;
      if (_path != route) context.go(route);
    }
    _tracking ??=
        Timer.periodic(const Duration(milliseconds: 180), (_) => _track());
    WidgetsBinding.instance.addPostFrameCallback((_) => _track());
  }

  void _exit() {
    _tracking?.cancel();
    _tracking = null;
    setState(() {
      _step = null;
      _replaying = false;
      _rect = null;
      _interacting = false;
    });
  }

  Future<void> _selectBee() async {
    if (_beeSelected) return;
    _beeSelected = true;
    final step = _step;
    try {
      final catalog = await ref.read(modelCatalogProvider.future);
      final providers = await ref.read(modelProvidersProvider.future);
      if (!mounted || _step != step || _path != RoutePaths.modelService) return;
      final local =
          providers.where((p) => p.catalogId == 'beebridge').firstOrNull;
      final entry =
          catalog.providers.where((p) => p.id == 'beebridge').firstOrNull;
      if (local != null || entry != null) {
        ref.read(selectedModelServiceSelectionProvider.notifier).state =
            local != null
                ? ModelServiceSelection.local(local.id)
                : ModelServiceSelection.draft(entry!);
      }
    } catch (_) {
      _beeSelected = false;
    }
  }

  String _targetFor(NewUserTasksState progress) {
    final route =
        _step == 1 ? RoutePaths.modelService : RoutePaths.localCodingTools;
    if (_path != route) return _step == 1 ? 'menu.models' : 'menu.tools';
    if (_step == 1) return _manual ? 'bee.manual' : 'bee.login';
    if (_replaying && _step == 0) return 'tool.codex.card';
    if (_step == 2) return 'tool.$_applyVendor.service';
    if (_step == 3) {
      final vendor = progress.evidence['apply.$_applyVendor'] == true
          ? _applyVendor : progress.evidence['apply.codex'] == true ? 'codex' : 'claude';
      return 'tool.$vendor.open';
    }
    final vendor =
        progress.evidence['install.codex'] == true ? 'claude' : 'codex';
    return 'tool.$vendor.${_step == 0 ? 'install' : 'service'}';
  }

  void _track() {
    if (!mounted || _step == null) return;
    final progress = ref.read(newUserTasksProvider).value;
    if (progress == null) return;
    if (_step == 1 && _path == RoutePaths.modelService) unawaited(_selectBee());
    final id = _targetFor(progress);
    if (id != _target) {
      setState(() {
        _target = id;
        _interacting = false;
        _rect = null;
      });
    }
    if (_interacting || (!_replaying && progress.steps[_step!])) return;
    var targetContext = _registry.contextFor(id);
    // While detection/install is running the button may not exist. The card
    // remains an informative anchor, never a replacement action.
    targetContext ??= _registry.contextFor(id.startsWith('tool.')
        ? '${id.split('.').take(2).join('.')}.card'
        : id);
    final stack = _stackKey.currentContext?.findRenderObject();
    final box = targetContext?.findRenderObject();
    if (stack is! RenderBox || box is! RenderBox || !box.hasSize) {
      if (_rect != null) setState(() => _rect = null);
      return;
    }
    Rect? targetRect(String anchor) {
      final render = _registry.contextFor(anchor)?.findRenderObject();
      if (render is! RenderBox || !render.hasSize) return null;
      final r =
          (stack.globalToLocal(render.localToGlobal(Offset.zero)) & render.size)
              .inflate(5)
              .intersect(Offset.zero & stack.size);
      return r.isEmpty ? null : r;
    }

    final trigger =
        (stack.globalToLocal(box.localToGlobal(Offset.zero)) & box.size)
            .inflate(5);
    final popup = id.endsWith('.service') ? targetRect('$id.menu') : null;
    final choice = popup == null ? null : targetRect('$id.bee');
    final rect = choice ?? trigger;
    if (popup == null &&
        _scrolledTarget != id &&
        (rect.bottom > stack.size.height - 30 || rect.top < 20)) {
      _scrolledTarget = id;
      unawaited(Scrollable.ensureVisible(targetContext!,
          alignment: .3, duration: const Duration(milliseconds: 240)));
    }
    final clipped = rect.intersect(Offset.zero & stack.size);
    final next = clipped.isEmpty ? null : clipped;
    final holes = <Rect>[
      if (popup != null) ...[popup, trigger],
      if (popup == null && next != null) next,
      if (!_replaying && _step == 0 && _path == RoutePaths.localCodingTools)
        for (final tool in ['codex', 'claude'])
          if (progress.evidence['install.$tool'] != true &&
              targetRect('tool.$tool.install') != null)
            targetRect('tool.$tool.install')!,
      if (_step == 2 && popup == null && _path == RoutePaths.localCodingTools)
        for (final tool in ['codex', 'claude'])
          if (targetRect('tool.$tool.service') != null)
            targetRect('tool.$tool.service')!,
    ];
    if (_rect != next ||
        !listEquals(_spotlights, holes) ||
        _menuOpen != (popup != null)) {
      setState(() {
        _rect = next;
        _spotlights = holes;
        _menuOpen = popup != null;
      });
    }
  }

  void _activated(String id) {
    if (_replaying || _step == null || id.startsWith('menu.')) return;
    // Keep the guide visible while the service menu is open. Its real BeeBridge
    // row is the pointer anchor; choosing a row yields to the existing dialog.
    if (_step == 2 && id.startsWith('tool.') && id.endsWith('.service')) {
      setState(() {
        _applyVendor = id.split('.')[1];
        _target = id;
        _interacting = false;
        _rect = null;
      });
      return;
    }
    if (id != _target &&
        id != '$_target.menu' &&
        id != '$_target.bee' &&
        !(_step == 0 && id.endsWith('.install'))) {
      return;
    }
    setState(() => _interacting = true);
  }

  @override
  Widget build(BuildContext context) {
    _path = GoRouterState.of(context).uri.path;
    final progress = ref.watch(newUserTasksProvider).value;
    ref.listen(modelProvidersProvider, (_, next) {
      if (next.hasValue && !next.isLoading) {
        unawaited(_observeProviders(next.value!));
      }
    });
    if (!_replaying && _step == 2 && progress?.applied == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _step == 2) _start(3);
      });
    }
    ref.listen(usageGuideRequestsProvider, (_, next) {
      _completionTimer?.cancel();
      setState(() {
        _replaying = true;
        _completionVisible = false;
      });
      _start(0);
    });
    final done = progress?.completed == 4;
    if (!_replaying && done && !progress!.dismissed && !_completionScheduled) {
      _completionScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _exit();
        setState(() => _completionVisible = true);
        // Persist completion immediately; reopening the app must not ask again.
        unawaited(ref.read(newUserTasksProvider.notifier).dismiss());
        _completionTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _completionVisible = false);
        });
      });
    }
    final show = progress != null && (!progress.dismissed || _completionVisible || _replaying);
    final guiding = show && (_replaying || !done) && _step != null && !_interacting;
    return TaskGuideScope(
      registry: _registry,
      onEvidence: _record,
      onActivate: _activated,
      child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (_step != null) _exit();
            }
          },
          child: Stack(key: _stackKey, children: [
            Positioned.fill(child: widget.child),
            if (show && !guiding)
              Positioned(right: 16, bottom: 16, child: _taskCard(progress)),
            if (guiding)
              Positioned.fill(child: LayoutBuilder(builder: (context, bounds) {
                final complete = !_replaying && progress.steps[_step!];
                final rect = complete ? null : _rect;
                final width = math.min(
                    _step == 0 && _path == RoutePaths.localCodingTools
                        ? 390.0
                        : 336.0,
                    bounds.maxWidth - 32);
                final fitsRight =
                    rect != null && rect.right + width + 32 < bounds.maxWidth;
                final fitsLeft = rect != null && rect.left > width + 32;
                final tail = rect == null
                    ? _BubbleTail.none
                    : fitsRight
                        ? _BubbleTail.left
                        : fitsLeft
                            ? _BubbleTail.right
                            : _BubbleTail.top;
                final left = (rect == null
                        ? (bounds.maxWidth - width) / 2
                        : fitsRight
                            ? rect.right + 18
                            : fitsLeft
                                ? rect.left - width - 18
                                : rect.center.dx - width / 2)
                    .clamp(16.0, math.max(16.0, bounds.maxWidth - width - 16))
                    .toDouble();
                final top = (rect == null
                        ? (bounds.maxHeight - 260) / 2
                        : tail == _BubbleTail.top
                            ? rect.bottom + 18
                            : rect.center.dy - 28)
                    .clamp(16.0, math.max(16.0, bounds.maxHeight - 310))
                    .toDouble();
                final arrowOffset = rect == null
                    ? 28.0
                    : tail == _BubbleTail.top
                        ? (rect.center.dx - left).clamp(20.0, width - 20)
                        : (rect.center.dy - top).clamp(22.0, 220.0);
                return Stack(children: [
                  Positioned.fill(
                      child: ClipPath(
                          clipper: _SpotlightClipper(
                              complete ? const [] : _spotlights),
                          child: IgnorePointer(
                              ignoring: _menuOpen,
                              child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {},
                                  child: ColoredBox(
                                      color: const Color(0xFF18243B)
                                          .withValues(alpha: .48)))))),
                  for (final highlight
                      in complete ? <Rect>[] : _spotlights.toSet())
                    Positioned.fromRect(
                        rect: highlight,
                        child: IgnorePointer(
                            child: DecoratedBox(
                                decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                        width: 1.5))))),
                  if (_menuOpen && rect != null)
                    Positioned.fromRect(
                        rect: rect.deflate(5),
                        child: IgnorePointer(
                            child: DecoratedBox(
                                decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary
                                        .withValues(alpha: .14),
                                    borderRadius: BorderRadius.circular(6))))),
                  if (_replaying)
                    Positioned.fill(child: GestureDetector(
                      behavior: HitTestBehavior.opaque, onTap: () {})),
                  Positioned(
                      left: left,
                      top: top,
                      width: width,
                      child: CustomPaint(
                          painter: _CoachBubblePainter(
                              color: Theme.of(context).colorScheme.surface,
                              tail: tail,
                              arrowOffset: arrowOffset),
                          child: ConstrainedBox(
                              constraints: BoxConstraints(
                                  maxHeight: math.max(
                                      80, bounds.maxHeight - top - 68)),
                              child: SingleChildScrollView(
                                  child: _coach(progress, complete))))),
                  if (rect != null)
                    Positioned(
                        left:
                            (rect.right - 27).clamp(8.0, bounds.maxWidth - 48),
                        top: (_menuOpen ? rect.center.dy - 9 : rect.bottom - 10)
                            .clamp(8.0, bounds.maxHeight - 54),
                        child: const IgnorePointer(
                            child: CustomPaint(
                                size: Size(42, 48),
                                painter: _GuideHandPainter()))),
                  Positioned(
                      right: 16,
                      bottom: 16,
                      child: _progressPill(progress, _exit)),
                ]);
              })),
          ])),
    );
  }

  static const _blue = Color(0xFF1677FF);
  static const _muted = Color(0xFF68758B);
  static const _green = Color(0xFF219B51);
  static const _line = Color(0xFFE3EAF4);

  Widget _surface(Widget child, {double radius = 12}) => Container(
      decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: _line),
          boxShadow: [
            BoxShadow(
                color: const Color(0xFF233552).withValues(alpha: .12),
                blurRadius: 20,
                offset: const Offset(0, 5))
          ]),
      child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(radius),
          child: child));

  ButtonStyle _buttonStyle({bool outlined = false}) => (outlined
          ? OutlinedButton.styleFrom(
              foregroundColor: _blue,
              side: const BorderSide(color: Color(0xFFBBD7FF)))
          : FilledButton.styleFrom(backgroundColor: _blue))
      .copyWith(
          minimumSize: const WidgetStatePropertyAll(Size(72, 30)),
          padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 12)),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))),
          textStyle: const WidgetStatePropertyAll(
              TextStyle(fontSize: 13, fontWeight: FontWeight.w500)));

  static const _titles = ['安装开发工具', '连接模型服务', '应用到开发工具', '打开桌面端'];
  static const _descriptions = [
    '安装 Codex、Claude 桌面端',
    '使用蜂桥账号登录，或配置 API Key',
    '将 Codex 或 Claude 任意一个切换为蜂桥',
    '打开已切换配置的 Codex 或 Claude 桌面端'
  ];

  Widget _progressRing(int count, {double size = 44}) => SizedBox(
      width: size,
      height: size,
      child: Stack(alignment: Alignment.center, children: [
        SizedBox.expand(
            child: CircularProgressIndicator(
                value: count / 4,
                strokeWidth: 4,
                strokeCap: StrokeCap.round,
                backgroundColor: _line,
                color: _blue)),
        Text('$count/4',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      ]));

  Widget _progressPill(NewUserTasksState progress, VoidCallback onTap) =>
      _surface(
          InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: onTap,
              child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.track_changes_rounded,
                        color: _blue, size: 19),
                    const SizedBox(width: 7),
                    Text(_replaying ? '使用引导 ${(_step ?? 0) + 1}/4' : '新手任务 ${progress.completed}/4',
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 10),
                    const Icon(CupertinoIcons.chevron_right,
                        color: _muted, size: 13),
                  ]))),
          radius: 24);

  Widget _taskCard(NewUserTasksState progress) {
    final done = progress.completed == 4;
    final width = math.min(410.0, MediaQuery.sizeOf(context).width - 32);
    if (_expanded && !done) {
      return SizedBox(
          width: width,
          child: _surface(Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    UiSheetHeader(
                        title: '新手任务',
                        trailing: TextButton(
                            onPressed: () => setState(() => _expanded = false),
                            style: TextButton.styleFrom(
                                foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
                                minimumSize: const Size(0, 24),
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                            child: const Row(mainAxisSize: MainAxisSize.min, children: [
                              Text('收起', style: TextStyle(fontSize: 12)),
                              SizedBox(width: 4),
                              Icon(CupertinoIcons.chevron_down, size: 12),
                            ]))),
                    const SizedBox(height: 14),
                    Row(children: [
                      _progressRing(progress.completed),
                      const SizedBox(width: 14),
                      const Expanded(
                          child: Text('完成 4 步操作，开始使用 ReadyAgent',
                              style: TextStyle(fontSize: 13, color: _muted))),
                    ]),
                    const SizedBox(height: 18),
                    for (var i = 0; i < 4; i++) ...[
                      _taskRow(progress, i),
                      if (i < 3) const SizedBox(height: 10),
                    ],
                    if (ref.read(newUserTasksProvider.notifier).persistenceFailed)
                      const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Text('进度暂未保存，本次会话仍可继续',
                              style: TextStyle(fontSize: 12, color: _muted))),
                  ]))));
    }
    final scheme = Theme.of(context).colorScheme;
    final nextStep = progress.nextStep;
    final description = done
        ? '开发工具与模型服务已就绪'
        : '${nextStep == 3 ? '最后一步' : '下一步'}：${_titles[nextStep]}';
    return SizedBox(
        width: width,
        child: _surface(Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              if (done)
                const Icon(CupertinoIcons.checkmark_circle_fill,
                    color: _green, size: 42)
              else
                _progressRing(progress.completed),
              const SizedBox(width: 14),
              Expanded(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(done ? '新手任务已完成' : '新手任务',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Text(description,
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    if (ref.read(newUserTasksProvider.notifier).persistenceFailed)
                      const Text('进度暂未保存到本机', style: TextStyle(fontSize: 12)),
                  ])),
              if (!done) ...[
                const SizedBox(width: 12),
                Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Tooltip(
                          message: _step != null ? '退出引导' : '查看任务',
                          child: TextButton(
                              onPressed: _step != null
                                  ? _exit
                                  : () => setState(() => _expanded = true),
                              style: TextButton.styleFrom(
                                  foregroundColor: scheme.onSurfaceVariant.withValues(alpha: .75),
                                  minimumSize: const Size(0, 22),
                                  padding: const EdgeInsets.symmetric(horizontal: 2),
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                Text(_step != null ? '退出引导' : '详情',
                                    style: const TextStyle(fontSize: 12)),
                                const SizedBox(width: 4),
                                const Icon(CupertinoIcons.chevron_up, size: 12),
                              ]))),
                      const SizedBox(height: 8),
                      FilledButton(
                          style: _buttonStyle().copyWith(
                              backgroundColor: WidgetStatePropertyAll(scheme.primary)),
                          onPressed: () => _start(),
                          child: const Text('继续')),
                    ]),
              ],
            ]))));
  }

  Widget _taskRow(NewUserTasksState progress, int index) {
    final done = progress.steps[index];
    final active = progress.nextStep == index;
    final color = done
        ? _green
        : active
            ? _blue
            : _muted;
    return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: done
                ? const Color(0xFFF4FBF6)
                : active
                    ? const Color(0xFFF3F8FF)
                    : Colors.transparent,
            border: Border.all(color: done ? const Color(0xFFDCEFE2) : _line),
            borderRadius: BorderRadius.circular(9)),
        child: Row(children: [
          Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done || active ? color : Colors.transparent,
                  border: Border.all(color: color)),
              alignment: Alignment.center,
              child: done
                  ? const Icon(Icons.check, color: Colors.white, size: 18)
                  : Text('${index + 1}',
                      style: TextStyle(
                          color: active ? Colors.white : color,
                          fontWeight: FontWeight.w600))),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(_titles[index],
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(_descriptions[index],
                    style: const TextStyle(
                        fontSize: 12, height: 1.5, color: _muted)),
              ])),
          const SizedBox(width: 8),
          if (active)
            FilledButton(
                style: _buttonStyle(),
                onPressed: () => _start(index),
                child: const Text('去配置'))
          else
            Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                    color: color.withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(6)),
                child: Text(done ? '已完成' : '待完成',
                    style: TextStyle(fontSize: 12, color: color))),
        ]));
  }

  Widget _coach(NewUserTasksState progress, bool complete) {
    final step = _step!;
    final menu = _target?.startsWith('menu.') == true;
    final title = _replaying ? const ['认识本地开发工具', '配置模型服务', '切换模型服务', '打开桌面端'][step] : complete
        ? _titles[step]
        : menu
            ? (step == 1
                ? '连接模型服务'
                : step == 0
                    ? '安装开发工具'
                    : step == 3 ? '打开桌面端' : '应用模型服务')
            : step == 0
                ? '先安装 Codex，再安装 Claude'
                : step == 1
                    ? (_manual ? '配置 API Key' : '使用蜂桥账号登录')
                    : step == 3 ? '打开桌面端' : '选择蜂桥模型服务';
    final body = _replaying ? const [
      '在这里安装、检测和打开 Codex 或 Claude。已安装的工具无需重复安装。',
      '在模型服务中配置蜂桥：使用账号授权登录，或填写请求地址和 API Key，并启用可用模型。',
      '从模型服务下拉菜单选择蜂桥或其他已开启的服务，系统会自动应用并验证配置。任选一个工具配置即可。',
      '切换成功后，点击对应工具的「打开桌面端」。若应用已运行，请退出后重新打开以使用新配置。',
    ][step] : complete
        ? '这一步已完成，可以继续下一步。'
        : menu
            ? '点击左侧「${step == 1 ? '模型服务' : '本地开发工具'}」，继续配置。'
            : step == 0
                ? '点击安装后自动检测系统要求，已安装的软件会自动识别。'
                : step == 1
                    ? _manual
                        ? '填写请求地址和 API Key，并添加可用模型。'
                        : '点击登录按钮，前往蜂桥完成授权。也可以使用 API Key 配置。'
                    : step == 3
                        ? '点击高亮的「打开桌面端」，打开已配置的工具。若应用已运行，请退出后重新打开以使用新配置。'
                        : '为 Codex 或 Claude 选择蜂桥，切换成功后继续打开对应桌面端。';
    return Material(
        color: Colors.transparent,
        child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Theme(
                      data: Theme.of(context).copyWith(
                          colorScheme: Theme.of(context)
                              .colorScheme
                              .copyWith(onSurface: _blue)),
                      child: UiSheetHeader(
                          title: title,
                          trailing: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 3),
                              decoration: BoxDecoration(
                                  color: const Color(0xFFE8F2FF),
                                  borderRadius: BorderRadius.circular(20)),
                              child: Text('${step + 1}/4',
                                  style: const TextStyle(
                                      fontSize: 13,
                                      height: 1.3,
                                      color: _blue,
                                      fontWeight: FontWeight.w600))))),
                  const SizedBox(height: 10),
                  Text(body,
                      style: const TextStyle(fontSize: 14, height: 1.55)),
                  if (step == 0 && !menu) ...[
                    const SizedBox(height: 12),
                    for (final tool in ['Codex', 'Claude'])
                      Padding(
                          padding: const EdgeInsets.only(bottom: 7),
                          child: _checkRow(
                              tool,
                              step,
                              progress.evidence[
                                      '${step == 0 ? 'install' : 'apply'}.${tool.toLowerCase()}'] ==
                                  true)),
                  ],
                  if (!_replaying && step == 1 && !complete && !menu)
                    TextButton(
                        style: TextButton.styleFrom(
                            foregroundColor: _blue,
                            padding: EdgeInsets.zero,
                            alignment: Alignment.centerLeft),
                        onPressed: () => setState(() {
                              _manual = !_manual;
                              _rect = null;
                            }),
                        child: Text(_manual ? '使用账号登录' : '使用 API Key 配置')),
                  const SizedBox(height: 12),
                  const Divider(height: 1, color: _line),
                  const SizedBox(height: 12),
                  Row(children: [
                    if (step > 0) ...[
                      OutlinedButton(
                          style: _buttonStyle(outlined: true),
                          onPressed: () => _start(step - 1),
                          child: const Text('上一步')),
                      const SizedBox(width: 4),
                    ],
                    TextButton(
                        style: TextButton.styleFrom(
                            foregroundColor: _blue,
                            minimumSize: const Size(72, 30),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            textStyle: const TextStyle(fontSize: 13)),
                        onPressed: _exit,
                        child: const Text('退出引导')),
                    const Spacer(),
                    if (step < 3)
                      FilledButton(
                          style: _buttonStyle(),
                          onPressed: (_replaying || complete) ? () => _start(step + 1) : null,
                          child: const Text('下一步')),
                  ]),
                ])));
  }

  Color _installationStatusColor({required bool background}) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    // Warning tint derives from the theme with an amber semantic hue.
    return HSLColor.fromColor(theme.colorScheme.primary)
        .withHue(42)
        .withSaturation(.85)
        .withLightness(background ? (dark ? .2 : .9) : (dark ? .8 : .28))
        .toColor();
  }

  Widget _checkRow(String tool, int step, bool done) => Row(children: [
        Icon(
            done ? CupertinoIcons.checkmark_square_fill : CupertinoIcons.square,
            size: 16,
            color: done ? _green : _muted),
        const SizedBox(width: 8),
        Text(step == 0 ? tool : '$tool ${done ? '已完成' : '待切换'}',
            style: TextStyle(fontSize: 13, color: done ? _green : null)),
        if (step == 0) ...[
          const SizedBox(width: 8),
          Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                  color: done
                      ? _green.withValues(alpha: .1)
                      : _installationStatusColor(background: true),
                  borderRadius: BorderRadius.circular(12)),
              child: Text(done ? '已安装' : '待安装',
                  style: TextStyle(
                      fontSize: 12,
                      color: done
                          ? _green
                          : _installationStatusColor(background: false)))),
        ],
      ]);
}

class _SpotlightClipper extends CustomClipper<Path> {
  const _SpotlightClipper(this.rects);
  final List<Rect> rects;
  @override
  Path getClip(Size size) {
    var holes = Path();
    for (final rect in rects) {
      holes = Path.combine(
          PathOperation.union,
          holes,
          Path()
            ..addRRect(
                RRect.fromRectAndRadius(rect, const Radius.circular(12))));
    }
    return Path.combine(
        PathOperation.difference, Path()..addRect(Offset.zero & size), holes);
  }

  @override
  bool shouldReclip(_SpotlightClipper oldClipper) =>
      !listEquals(oldClipper.rects, rects);
}

enum _BubbleTail { none, left, right, top }

class _CoachBubblePainter extends CustomPainter {
  const _CoachBubblePainter(
      {required this.color, required this.tail, required this.arrowOffset});
  final Color color;
  final _BubbleTail tail;
  final double arrowOffset;
  @override
  void paint(Canvas canvas, Size size) {
    final body = Path()
      ..addRRect(RRect.fromRectAndRadius(
          Offset.zero & size, const Radius.circular(12)));
    final pointer = Path();
    final y =
        arrowOffset.clamp(18.0, math.max(18.0, size.height - 18)).toDouble();
    switch (tail) {
      case _BubbleTail.left:
        pointer.moveTo(1, y - 8);
        pointer.lineTo(-15, y);
        pointer.lineTo(1, y + 8);
      case _BubbleTail.right:
        pointer.moveTo(size.width - 1, y - 8);
        pointer.lineTo(size.width + 15, y);
        pointer.lineTo(size.width - 1, y + 8);
      case _BubbleTail.top:
        pointer.moveTo(arrowOffset - 8, 1);
        pointer.lineTo(arrowOffset, -15);
        pointer.lineTo(arrowOffset + 8, 1);
      case _BubbleTail.none:
        break;
    }
    pointer.close();
    final shape = tail == _BubbleTail.none
        ? body
        : Path.combine(PathOperation.union, body, pointer);
    canvas.drawShadow(shape, const Color(0x55223555), 12, false);
    canvas.drawPath(shape, Paint()..color = color);
    canvas.drawPath(
        shape,
        Paint()
          ..color = const Color(0xFFE1E8F2)
          ..style = PaintingStyle.stroke
          ..strokeWidth = .7);
  }

  @override
  bool shouldRepaint(_CoachBubblePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.tail != tail ||
      oldDelegate.arrowOffset != arrowOffset;
}

/// White filled pointer hand, matching the guide's illustrated click cue.
class _GuideHandPainter extends CustomPainter {
  const _GuideHandPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 42, size.height / 48);
    const blue = Color(0xFF1677FF);
    canvas.drawCircle(
        const Offset(12, 9), 7, Paint()..color = blue.withValues(alpha: .14));
    canvas.drawArc(
        const Rect.fromLTWH(2, -1, 20, 20),
        3.3,
        2.8,
        false,
        Paint()
          ..color = blue
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
    final hand = Path()
      ..moveTo(18, 40)
      ..lineTo(7, 28)
      ..cubicTo(4, 24, 8, 21, 11, 24)
      ..lineTo(15, 27)
      ..lineTo(9, 11)
      ..cubicTo(7, 6, 13, 4, 15, 9)
      ..lineTo(20, 21)
      ..cubicTo(20, 16, 25, 15, 27, 20)
      ..cubicTo(28, 16, 32, 18, 33, 22)
      ..cubicTo(35, 19, 38, 22, 38, 25)
      ..lineTo(40, 35)
      ..quadraticBezierTo(41, 39, 37, 41)
      ..lineTo(27, 46)
      ..close();
    canvas.drawShadow(hand, const Color(0x44204888), 3, false);
    canvas.drawPath(hand, Paint()..color = Colors.white);
    canvas.drawPath(
        hand,
        Paint()
          ..color = blue
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_GuideHandPainter oldDelegate) => false;
}
