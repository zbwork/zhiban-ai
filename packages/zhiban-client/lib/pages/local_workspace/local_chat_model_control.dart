import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:zhiban_ui/zhiban_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../routes/route_paths.dart';
import '../../services/conversation_models.dart';
import '../chat/widgets/local_agent_controls.dart'
    show
        AgentControlButton,
        conversationModelIcon,
        conversationModelPlatform,
        permissionLabels,
        localWarningColor,
        localPermissionMenuItems,
        FullLocalAccessDialog;
import '../chat/widgets/model_picker_content.dart';
import '../model_service/providers/model_service_providers.dart';
import 'local_chat_models.dart';
import 'services/local_workspace_store.dart';
import 'package:file_selector/file_selector.dart';
import 'package:bot_toast/bot_toast.dart';

class LocalChatModelControl extends ConsumerWidget {
  const LocalChatModelControl({
    super.key,
    required this.employee,
    required this.busy,
    this.onWorkspace,
    this.onUpload,
    this.onSkills,
    this.skillsOpen = false,
    required this.permissionMode,
    required this.onPermission,
    required this.onSelect,
  });
  final VoidCallback? onUpload;
  final VoidCallback? onSkills;
  final bool skillsOpen;
  final LocalRow employee;
  final bool busy;
  final String permissionMode;
  final Future<void> Function(String mode) onPermission;
  final Future<void> Function(String path)? onWorkspace;
  final Future<void> Function(String provider, String model) onSelect;

  Future<ConversationModelState> _models(WidgetRef ref) async {
    return ConversationModelState(
      selected: jsonEncode([employee['provider_id'], employee['model_id']]),
      models: await ref.read(localChatModelsProvider.future),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final providers = ref.watch(modelProvidersProvider).value ?? [];
    final provider = providers
        .where((p) => p.id == employee['provider_id'] && p.enabled)
        .firstOrNull;
    final model = provider?.models
        .where((m) => m.modelId == employee['model_id'] && m.enabled)
        .firstOrNull;
    final meta = jsonDecode(employee['metadata'] as String? ?? '{}') as Map;
    final workspace = meta['workspace'] as String?;
    final controls = <Widget>[
      if (onUpload != null)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '上传文件',
              onPressed: onUpload,
              visualDensity: VisualDensity.compact,
              icon: const Icon(CupertinoIcons.add, size: 20),
            ),
            SizedBox(
              key: const ValueKey('local-chat-upload-divider'),
              height: 16,
              child: VerticalDivider(
                width: 16,
                thickness: 1,
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ],
        ),
      if (onWorkspace != null)
        Tooltip(
          message: workspace ?? '选择工作目录',
          child: AgentControlButton(
            flat: true,
            trailingIcon: CupertinoIcons.chevron_right,
            label: workspace == null
                ? '工作目录'
                : workspace
                        .split(RegExp(r'[/\\]'))
                        .where((part) => part.isNotEmpty)
                        .lastOrNull ??
                    workspace,
            icon: CupertinoIcons.folder,
            onPressed: busy
                ? null
                : () async {
                    try {
                      final path = await getDirectoryPath(
                        initialDirectory: workspace,
                        confirmButtonText: '使用此工作目录',
                      );
                      if (path != null) {
                        await onWorkspace!(path);
                      }
                    } catch (_) {
                      BotToast.showText(text: '工作目录选择或保存失败，请重试');
                    }
                  },
          ),
        ),
      Builder(
        builder: (anchor) => AgentControlButton(
          flat: true,
          trailingIcon: CupertinoIcons.chevron_right,
          key: const ValueKey('local-chat-permission-button'),
          label: permissionLabels[permissionMode]!,
          icon: CupertinoIcons.shield,
          color: permissionMode == 'full' ? localWarningColor(context) : null,
          onPressed: busy
              ? null
              : () async {
                  final box = anchor.findRenderObject() as RenderBox;
                  final overlay = Overlay.of(context).context.findRenderObject()
                      as RenderBox;
                  final point = box.localToGlobal(
                    Offset.zero,
                    ancestor: overlay,
                  );
                  final y = (point.dy - 310).clamp(
                    8.0,
                    overlay.size.height - 80,
                  );
                  final width = 310.0.clamp(0.0, overlay.size.width - 32);
                  final choice = await showMenu<String>(
                    context: context,
                    position: RelativeRect.fromLTRB(
                      point.dx,
                      y,
                      overlay.size.width - point.dx - box.size.width,
                      overlay.size.height - y,
                    ),
                    constraints: BoxConstraints(
                      minWidth: width,
                      maxWidth: width,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    color: Theme.of(context).colorScheme.surface,
                    items: localPermissionMenuItems(
                      context,
                      permissionMode,
                    ),
                  );
                  if (choice == null ||
                      choice == permissionMode ||
                      !context.mounted) {
                    return;
                  }
                  if (choice == 'full') {
                    final accepted = await showDialog<bool>(
                      context: context,
                      builder: (_) => const FullLocalAccessDialog(),
                    );
                    if (accepted != true || !context.mounted) return;
                  }
                  try {
                    await onPermission(choice);
                  } catch (_) {
                    BotToast.showText(text: '访问权限保存失败，请重试');
                  }
                },
        ),
      ),
      if (onSkills != null)
        AgentControlButton(
          key: const ValueKey('local-chat-skills-button'),
          flat: true,
          trailingIcon: CupertinoIcons.chevron_right,
          expanded: skillsOpen,
          color: skillsOpen ? Theme.of(context).colorScheme.primary : null,
          label: '技能',
          icon: CupertinoIcons.square_stack_3d_up,
          onPressed: onSkills,
        ),
      AgentControlButton(
        flat: true,
        trailingIcon: CupertinoIcons.chevron_right,
        key: const ValueKey('local-chat-model-button'),
        label: model?.displayName ?? '选择模型',
        icon: CupertinoIcons.sparkles,
        leading: model == null
            ? null
            : conversationModelIcon(context, model.modelId, size: 22),
        onPressed: busy
            ? null
            : () async {
                final overlay =
                    Overlay.of(context).context.findRenderObject() as RenderBox;
                final button = context.findRenderObject() as RenderBox;
                final position = button.localToGlobal(
                  Offset.zero,
                  ancestor: overlay,
                );
                final maxHeight = (overlay.size.height - 40).clamp(
                  0.0,
                  616.0,
                );
                final height = (overlay.size.height - 44).clamp(
                  0.0,
                  maxHeight,
                );
                final y = (position.dy - height - 8).clamp(
                  8.0,
                  overlay.size.height - 80,
                );
                final width = 440.0.clamp(0.0, overlay.size.width - 32);
                final state = await _models(ref);
                if (!context.mounted) return;
                final picked = await showMenu<String>(
                  context: context,
                  constraints: BoxConstraints(
                    minWidth: width,
                    maxWidth: width,
                    maxHeight: maxHeight,
                  ),
                  position: RelativeRect.fromLTRB(
                    position.dx,
                    y,
                    overlay.size.width - position.dx - button.size.width,
                    overlay.size.height - y,
                  ),
                  elevation: 4,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                      color: UiFieldStyle.enabledBorderColor(
                        Theme.of(context).colorScheme,
                      ),
                    ),
                  ),
                  color: Theme.of(context).colorScheme.surface,
                  items: [
                    ModelPickerEntry(
                      height: (overlay.size.height - 56).clamp(
                        0.0,
                        600.0,
                      ),
                      models: state.models,
                      selected: state.selected,
                      error: '',
                      modelIcon: (id) {
                        final option =
                            state.models.where((m) => m.id == id).firstOrNull;
                        return conversationModelIcon(
                          context,
                          option?.modelId ?? id,
                        );
                      },
                      platform: (m) => conversationModelPlatform(context, m),
                      onRefresh: () => _models(ref),
                    ),
                  ],
                );
                if (picked == null || !context.mounted) return;
                if (picked == '@settings') {
                  context.go(RoutePaths.modelService);
                  return;
                }
                final selected =
                    state.models.where((m) => m.id == picked).firstOrNull;
                if (selected != null) {
                  await onSelect(selected.providerId, selected.modelId);
                }
              },
      ),
    ];
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth < 520) {
        return Wrap(
            spacing: 2,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: controls);
      }
      return Row(children: [
        Expanded(
            child: Wrap(
                spacing: 2,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: controls.sublist(0, controls.length - 1))),
        const SizedBox(width: 8),
        ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: controls.last),
      ]);
    });
  }
}
