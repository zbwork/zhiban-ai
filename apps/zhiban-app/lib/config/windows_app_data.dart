import 'dart:io';

import 'package:path_provider_windows/path_provider_windows.dart';

/// Windows plugins derive their data directory from the EXE's ProductName.
/// On upgrades, both names must reach the same files, including saved absolute
/// attachment and employee paths. An NTFS junction needs no elevation.
Future<void> prepareWindowsAppData() async {
  if (!Platform.isWindows) return;
  final provider = PathProviderWindows();
  for (final folder in [WindowsKnownFolder.RoamingAppData, WindowsKnownFolder.LocalAppData]) {
    final root = await provider.getPath(folder);
    if (root == null) continue;
    final parent = Directory('$root/cn.qkfintech.zhiban.community');
    final previous = Directory('${parent.path}/知办AI社区版');
    final current = Directory('${parent.path}/ReadyAgent');
    if (!await previous.exists() || await current.exists()) continue;
    final cmd = '${Platform.environment['SystemRoot']}\\System32\\cmd.exe';
    final result = await Process.run(cmd, ['/d', '/c', 'mklink', '/J', 'ReadyAgent', '知办AI社区版'],
        workingDirectory: parent.path);
    if (result.exitCode != 0 && !await current.exists()) {
      throw FileSystemException('无法连接旧版应用数据目录', previous.path);
    }
  }
}
