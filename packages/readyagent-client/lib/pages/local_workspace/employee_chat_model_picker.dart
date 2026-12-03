import 'package:flutter/material.dart';

import 'services/employee_model_catalog.dart';
import 'services/local_model_client.dart';

class EmployeeChatModelPicker extends StatefulWidget {
  const EmployeeChatModelPicker(
      {super.key,
      required this.engine,
      required this.choice,
      required this.enabled,
      required this.onChanged,
      this.prepareOnOpen,
      this.load = EmployeeModelCatalog.load});
  final String engine;
  final EmployeeModelChoice? choice;
  final bool enabled;
  final ValueChanged<EmployeeModelChoice?> onChanged;
  final Future<void> Function(String)? prepareOnOpen;
  final Future<EmployeeModelCatalog> Function(String) load;

  @override
  State<EmployeeChatModelPicker> createState() =>
      _EmployeeChatModelPickerState();
}

class _EmployeeChatModelPickerState extends State<EmployeeChatModelPicker> {
  EmployeeModelCatalog? _catalog;
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool opened = false}) async {
    final request = ++_request;
    setState(() {
      _error = null;
    });
    try {
      if (opened) await widget.prepareOnOpen?.call(widget.engine);
      if (!mounted || request != _request) return;
      final catalog = await widget.load(widget.engine);
      if (mounted && request == _request) {
        setState(() => _catalog = catalog);
        final choice = widget.choice;
        if (choice != null && !catalog.contains(choice)) widget.onChanged(null);
      }
    } catch (error) {
      if (mounted && request == _request) {
        setState(() {
          _catalog = null;
          _error =
              error is LocalModelException ? error.message : '读取模型失败，重新打开可重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final choice = widget.choice;
    final catalog = _catalog;
    final defaultId = catalog?.defaultModel;
    final selectedId = choice == null
        ? defaultId
        : choice.source == catalog?.source
            ? choice.id
            : null;
    final defaultLabel = catalog?.models[defaultId] ?? defaultId ?? '默认模型';
    return MenuAnchor(
      onOpen: () => _load(opened: true),
      menuChildren: [
        if (defaultId == null || !catalog!.models.containsKey(defaultId))
          MenuItemButton(
            onPressed: () => widget.onChanged(null),
            trailingIcon:
                choice == null ? const Icon(Icons.check, size: 16) : null,
            child: Text(defaultLabel),
          ),
        if (catalog == null || catalog.models.isEmpty)
          Padding(
              padding: const EdgeInsets.all(14),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text(
                    _error ?? (catalog == null ? '正在读取模型…' : '当前服务没有可选的文本模型')),
              ))
        else ...[
          for (final entry in catalog.models.entries)
            MenuItemButton(
              onPressed: () => widget.onChanged(entry.key == defaultId
                  ? null
                  : (
                      source: catalog.source,
                      id: entry.key,
                      label: entry.value
                    )),
              trailingIcon: selectedId == entry.key
                  ? const Icon(Icons.check, size: 16)
                  : null,
              child: Tooltip(message: entry.key, child: Text(entry.value)),
            ),
        ],
      ],
      builder: (context, menu, _) => TextButton(
        onPressed: widget.enabled
            ? () => menu.isOpen ? menu.close() : menu.open()
            : null,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
              child: Text(choice?.label ?? defaultLabel,
                  overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 4),
          const Icon(Icons.expand_more, size: 16),
        ]),
      ),
    );
  }
}
