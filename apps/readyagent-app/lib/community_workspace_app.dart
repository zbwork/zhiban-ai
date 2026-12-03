import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:readyagent_client/config/app_config.dart';
import 'package:readyagent_client/pages/local_workspace/local_workspace_app.dart';
import 'package:readyagent_client/pages/local_workspace/services/local_workspace_store.dart';
import 'package:readyagent_client/routes/route_paths.dart';
import 'package:readyagent_ui/utils/platform_utils.dart';
import 'package:readyagent_client/services/appearance_controller.dart';
import 'package:readyagent_client/window/window_controller.dart';

import 'layout/main_layout.dart';
import 'onboarding/new_user_tasks_layer.dart';
import 'onboarding/new_user_tasks_state.dart';
import 'pages/local_coding_tools/local_coding_tools_page.dart';
import 'pages/task/task_page.dart';

bool get _guideAvailable =>
    AppConfig.localCodingToolsEnabled &&
    (PlatformUtils.isMacOS || PlatformUtils.isWindows);

Future<bool> claimFirstWorkspaceLaunch() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    // Older builds can have a chat database even with no saved preferences.
    if (prefs.getKeys().isNotEmpty ||
        await File(await LocalWorkspaceStore.databasePath()).exists()) {
      return false;
    }
    return await prefs.setStringList(newUserTasksStorageKey, []);
  } catch (error) {
    debugPrint('Could not determine first workspace launch: $error');
    return false;
  }
}

Future<void> startCommunityWorkspace() async {
  WidgetsFlutterBinding.ensureInitialized();
  final startGuide = _guideAvailable && await claimFirstWorkspaceLaunch();
  await AppearanceController.instance.initialize();
  await WindowController.instance.init(hasToken: true);
  runApp(CommunityWorkspaceApp(startGuide: startGuide));
}

class CommunityWorkspaceApp extends StatelessWidget {
  const CommunityWorkspaceApp({super.key, this.startGuide = false});
  final bool startGuide;

  @override
  Widget build(BuildContext context) => ProviderScope(
        child: LocalWorkspaceApp(
          initialLocation:
              startGuide ? RoutePaths.localCodingTools : RoutePaths.chat,
          localTaskBuilder: (agents, openRun, changes) => TaskPage(
            localAgents: agents,
            onOpenLocalRun: openRun,
            localChanges: changes,
          ),
          localCodingToolsBuilder: (_) => const LocalCodingToolsPage(),
          shellBuilder: (child) {
            final shell = MainLayout(localWorkspace: true, child: child);
            return _guideAvailable
                ? NewUserTasksLayer(autoStart: startGuide, child: shell)
                : shell;
          },
        ),
      );
}
