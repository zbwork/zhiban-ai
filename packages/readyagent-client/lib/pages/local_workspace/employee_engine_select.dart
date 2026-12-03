import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:readyagent_ui/widgets/ui_select.dart';

import 'services/employee_cli.dart';
import 'services/employee_tool_setup.dart';
import 'services/employee_model_catalog.dart';
import 'services/local_model_client.dart';

final employeeEngineCheckProvider = Provider<Future<String?> Function(String)>(
    (ref) => (engine) async {
      await ref.read(ensureEmployeeToolsProvider)(engine);
      return EmployeeModelCatalog.checkEngine(engine);
    });

/// Commits the selection only after the same CLI used for employee turns is ready.
class EmployeeEngineSelect extends ConsumerStatefulWidget {
  const EmployeeEngineSelect(
      {super.key,
      required this.selectKey,
      required this.value,
      required this.onReady,
      this.enabled = true,
      this.onChecking});
  final Key selectKey;
  final String value;
  final bool enabled;
  final ValueChanged<String> onReady;
  final VoidCallback? onChecking;

  @override
  ConsumerState<EmployeeEngineSelect> createState() =>
      _EmployeeEngineSelectState();
}

class _EmployeeEngineSelectState extends ConsumerState<EmployeeEngineSelect> {
  late String _selection;
  int _request = 0;
  bool _checking = true;
  String? _issue;
  String? _command;

  @override
  void initState() {
    super.initState();
    _check(widget.value);
  }

  @override
  void didUpdateWidget(EmployeeEngineSelect oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && _selection != widget.value) {
      _check(widget.value);
    }
  }

  Future<void> _check(String engine) async {
    final request = ++_request;
    setState(() {
      _selection = engine;
      _checking = true;
      _issue = _command = null;
    });
    String? issue;
    String? command;
    try {
      command = await ref.read(employeeEngineCheckProvider)(engine);
      if (command != null) {
        issue = '请在系统终端运行下方命令登录官方账号，完成后重新检测。';
      }
    } on LocalModelException catch (error) {
      issue = error.message;
    } catch (_) {
      issue = '无法检查本地引擎，请检查本地开发工具后重试。';
    }
    if (!mounted || request != _request) return;
    setState(() {
      _issue = issue;
      _command = command;
      _checking = false;
    });
    if (issue == null) widget.onReady(engine);
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          UiSelect<String>(
              key: widget.selectKey,
              value: _selection,
              enabled: widget.enabled,
              options: EmployeeCli.options,
              onChanged: (value) {
                if (value == null) return;
                widget.onChecking?.call();
                _check(value);
              }),
          if (_checking)
            const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Row(children: [
                  CupertinoActivityIndicator(),
                  SizedBox(width: 8),
                  Text('正在检查本地引擎…')
                ])),
          if (_issue != null) ...[
            const SizedBox(height: 6),
            Text(_issue!),
            if (_command != null) SelectableText(_command!),
            Wrap(children: [
              if (_command != null)
                TextButton(
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: _command!)),
                    child: const Text('复制登录命令')),
              TextButton(
                  onPressed: () => _check(_selection),
                  child: const Text('重新检测')),
            ]),
          ],
        ],
      );
}
