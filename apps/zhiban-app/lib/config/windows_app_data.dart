import 'dart:io';

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_windows/shared_preferences_windows.dart';

/// All paths remain in place, including open SQLite WALs and absolute links
/// stored in messages. No link creation or database copying is necessary.
class WindowsDataFolders {
  WindowsDataFolders(String root)
      : previous = Directory('$root/cn.qkfintech.zhiban.community/知办AI社区版'),
        current = Directory('$root/cn.qkfintech.zhiban.community/ReadyAgent');

  final Directory previous;
  final Directory current;

  /// Null means that both locations contain independent data.
  Future<Directory?> resolve() async {
    if (!await previous.exists()) return current;
    if (!await current.exists()) return previous;
    if (await FileSystemEntity.identical(await previous.resolveSymbolicLinks(),
        await current.resolveSymbolicLinks())) return previous;
    if (await current.list(followLinks: false).isEmpty) return previous;
    if (await previous.list(followLinks: false).isEmpty) return current;
    return null;
  }
}

class _WorkspacePaths extends PathProviderWindows {
  _WorkspacePaths(this.support, this.cache);
  final Directory? support;
  final Directory? cache;

  @override
  Future<String?> getApplicationSupportPath() async => support == null
      ? await super.getApplicationSupportPath()
      : (await support!.create(recursive: true)).path;

  @override
  Future<String?> getApplicationCachePath() async => cache == null
      ? await super.getApplicationCachePath()
      : (await cache!.create(recursive: true)).path;
}

Future<void> prepareWindowsAppData({
  required Future<bool> Function(List<WindowsDataFolders>) choosePrevious,
  PathProviderWindows? knownFolders,
}) async {
  if (!Platform.isWindows) return;
  final system = knownFolders ?? PathProviderWindows();
  final roots = <WindowsDataFolders?>[];
  final resolved = <Directory?>[];
  final conflicts = <WindowsDataFolders>[];
  for (final id in [
    WindowsKnownFolder.RoamingAppData,
    WindowsKnownFolder.LocalAppData
  ]) {
    final root = await system.getPath(id);
    final folders = root == null ? null : WindowsDataFolders(root);
    final selected = await folders?.resolve();
    roots.add(folders);
    resolved.add(selected);
    if (folders != null && selected == null) conflicts.add(folders);
  }
  if (conflicts.isNotEmpty) {
    final previous = await choosePrevious(conflicts);
    for (var i = 0; i < roots.length; i++) {
      resolved[i] ??= previous ? roots[i]?.previous : roots[i]?.current;
    }
  }
  final paths = _WorkspacePaths(resolved.first, resolved.last);
  PathProviderPlatform.instance = paths;
  // These two plugin backends construct their own PathProviderWindows.
  // Point both at the same store as the chat database before their first read.
  SharedPreferencesStorePlatform.instance = SharedPreferencesWindows()
    // ignore: invalid_use_of_visible_for_testing_member
    ..pathProvider = paths;
  SharedPreferencesAsyncPlatform.instance = SharedPreferencesAsyncWindows()
    // ignore: invalid_use_of_visible_for_testing_member
    ..pathProvider = paths;
}
