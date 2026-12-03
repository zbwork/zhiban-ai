import 'package:readyagent_client/pages/task/widgets/task_editor_content.dart';
import 'package:readyagent_core/chat/chat_models.dart';
import 'package:readyagent_client/pages/task/models/task_models.dart';
import 'package:readyagent_ui/readyagent_ui.dart';
import 'package:flutter/material.dart';

class TaskEditorDialog extends StatelessWidget {
  const TaskEditorDialog({
    this.job,
    this.localWorkspace = false,
    this.agents = const <AgentItem>[],
    this.conversations = const <ConversationItem>[],
    super.key,
  });

  final CronJob? job;
  final bool localWorkspace;
  final List<AgentItem> agents;
  final List<ConversationItem> conversations;

  @override
  Widget build(BuildContext context) {
    return UiContentDialog(
      softNightEdge: true,
      child: TaskEditorContent(
        job: job,
        localWorkspace: localWorkspace,
        agents: agents,
        conversations: conversations,
        onCancel: () => Navigator.of(context).pop(),
        onSubmit: (draft) => Navigator.of(context).pop(draft),
      ),
    );
  }
}
