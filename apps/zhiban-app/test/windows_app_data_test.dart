import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexwork/config/windows_app_data.dart';

void main() {
  late Directory temp;
  late WindowsDataFolders folders;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('readyagent-paths-');
    folders = WindowsDataFolders(temp.path);
  });
  tearDown(() => temp.delete(recursive: true));

  test('fresh install and new workspace keep the new path', () async {
    expect((await folders.resolve())?.path, folders.current.path);
    await folders.current.create(recursive: true);
    await File('${folders.current.path}/new-chat').writeAsString('new');
    await folders.previous.create(recursive: true);
    expect((await folders.resolve())?.path, folders.current.path);
  });
  test('use old data when a junction is impossible or the new folder is empty',
      () async {
    await folders.previous.create(recursive: true);
    await File('${folders.previous.path}/chat.db-wal').writeAsString('old');
    final blocker = File(folders.current.path);
    await blocker.create();
    expect((await folders.resolve())?.path, folders.previous.path);
    await blocker.delete();
    await folders.current.create();
    for (var launch = 0; launch < 2; launch++) {
      expect((await folders.resolve())?.path, folders.previous.path);
    }
  });
  test('independent stores require a choice without touching either one',
      () async {
    for (final d in [folders.previous, folders.current]) {
      await d.create(recursive: true);
      await File('${d.path}/chat.db').writeAsString(d.path);
    }
    expect(await folders.resolve(), isNull);
    for (final d in [folders.previous, folders.current]) {
      expect(await File('${d.path}/chat.db').readAsString(), d.path);
    }
  });
  test('a working junction opens the original workspace', () async {
    await folders.previous.create(recursive: true);
    await File('${folders.previous.path}/history').writeAsString('old');
    final result = await Process.run(
        'cmd.exe', ['/d', '/c', 'mklink', '/J', 'ReadyAgent', '知办AI社区版'],
        workingDirectory: folders.previous.parent.path);
    expect(result.exitCode, 0);
    expect((await folders.resolve())?.path, folders.previous.path);
  }, skip: !Platform.isWindows);
}
