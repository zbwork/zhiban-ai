import 'dart:async';

import 'package:flutter/material.dart';

import 'community_workspace_app.dart';
import 'config/windows_app_data.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await prepareWindowsAppData(choosePrevious: chooseWindowsWorkspace);
  await startCommunityWorkspace();
}

Future<bool> chooseWindowsWorkspace(List<WindowsDataFolders> conflicts) {
  final choice = Completer<bool>();
  runApp(MaterialApp(
    home: Scaffold(
      body: Center(
          child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              const Text('选择要打开的工作区', style: TextStyle(fontSize: 24)),
              const SizedBox(height: 12),
              const Text('发现两套独立数据。请选择本次要打开的一套，重新启动时可以切换，原有记录都会保留。'),
              for (final previous in [true, false])
                ListTile(
                  title: Text(previous ? '知办AI社区版（旧工作区）' : 'ReadyAgent（新工作区）'),
                  subtitle: Text(conflicts
                      .map((f) => (previous ? f.previous : f.current).path)
                      .join('\n')),
                  onTap: () {
                    if (!choice.isCompleted) choice.complete(previous);
                  },
                ),
            ]),
      )),
    ),
  ));
  return choice.future;
}
