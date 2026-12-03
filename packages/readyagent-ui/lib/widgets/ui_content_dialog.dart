import 'package:flutter/material.dart';
import 'package:readyagent_ui/widgets/ui_dialog_shell.dart';

/// 表单、详情等内容型弹框。
class UiContentDialog extends StatelessWidget {
  const UiContentDialog({
    super.key,
    required this.child,
    this.size = UiDialogSize.standard,
    this.maxHeight,
    this.minWidth = 320,
    this.softNightEdge = false,
  });

  final Widget child;
  final UiDialogSize size;
  final double? maxHeight;
  final double minWidth;
  final bool softNightEdge;

  @override
  Widget build(BuildContext context) {
    return UiDialogShell(
      size: size,
      maxHeight: maxHeight,
      minWidth: minWidth,
      softNightEdge: softNightEdge,
      child: child,
    );
  }
}
