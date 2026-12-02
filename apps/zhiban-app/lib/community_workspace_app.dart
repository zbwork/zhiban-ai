import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zhiban_client/pages/local_workspace/local_workspace_app.dart';
import 'package:zhiban_client/services/appearance_controller.dart';
import 'package:zhiban_client/window/window_controller.dart';

import 'layout/main_layout.dart';
import 'pages/local_coding_tools/local_coding_tools_page.dart';
import 'pages/task/task_page.dart';

Future<void> startCommunityWorkspace() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppearanceController.instance.initialize();
  await WindowController.instance.init(hasToken: true);
  runApp(const CommunityWorkspaceApp());
}

class CommunityWorkspaceApp extends StatelessWidget {
  const CommunityWorkspaceApp({super.key});

  @override
  Widget build(BuildContext context) => ProviderScope(
        child: LocalWorkspaceApp(
          localTaskBuilder: (agents, openRun, changes) => TaskPage(
            localAgents: agents, onOpenLocalRun: openRun, localChanges: changes,
          ),
          localCodingToolsBuilder: (_) => const LocalCodingToolsPage(),
          shellBuilder: (child) => MainLayout(localWorkspace: true, child: child),
        ),
      );
}
