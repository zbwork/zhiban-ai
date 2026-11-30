import 'package:flutter/material.dart';

/// Optional anchors/signals only. Without the desktop task scope, business
/// widgets keep their original behavior. No navigation or credentials live here.
class TaskGuideRegistry {
  final _keys = <String, List<GlobalKey>>{};
  void register(String id, GlobalKey key) => (_keys[id] ??= []).add(key);
  void unregister(String id, GlobalKey key) => _keys[id]?.remove(key);
  BuildContext? contextFor(String id) {
    for (final key in (_keys[id] ?? <GlobalKey>[]).reversed) {
      final context = key.currentContext;
      if (context == null || ModalRoute.of(context)?.isCurrent == false)
        continue;
      final box = context.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize) return context;
    }
    return null;
  }
}

class TaskGuideScope extends InheritedWidget {
  const TaskGuideScope({
    super.key,
    required super.child,
    required this.registry,
    required this.onEvidence,
    required this.onActivate,
  });
  final TaskGuideRegistry registry;
  final void Function(String id, bool complete) onEvidence;
  final ValueChanged<String> onActivate;
  static TaskGuideScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TaskGuideScope>();
  static void report(BuildContext context, String id, bool complete) {
    final scope = maybeOf(context);
    if (scope == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) scope.onEvidence(id, complete);
    });
  }

  @override
  bool updateShouldNotify(TaskGuideScope oldWidget) =>
      registry != oldWidget.registry;
}

class TaskGuideTarget extends StatefulWidget {
  const TaskGuideTarget({
    super.key,
    required this.id,
    required this.child,
    this.scope,
  });
  final String id;
  final Widget child;

  /// Popups live in an Overlay outside their originating inherited scope.
  final TaskGuideScope? scope;
  @override
  State<TaskGuideTarget> createState() => _TaskGuideTargetState();
}

class _TaskGuideTargetState extends State<TaskGuideTarget> {
  final _key = GlobalKey();
  TaskGuideScope? _scope;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = widget.scope ?? TaskGuideScope.maybeOf(context);
    if (_scope?.registry != next?.registry) {
      _scope?.registry.unregister(widget.id, _key);
      next?.registry.register(widget.id, _key);
    }
    _scope = next;
  }

  @override
  void didUpdateWidget(TaskGuideTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      _scope?.registry.unregister(oldWidget.id, _key);
      _scope?.registry.register(widget.id, _key);
    }
  }

  @override
  void dispose() {
    _scope?.registry.unregister(widget.id, _key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    key: _key,
    onPointerUp: (_) => _scope?.onActivate(widget.id),
    child: widget.child,
  );
}
