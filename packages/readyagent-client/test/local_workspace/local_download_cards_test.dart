import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/pages/chat/widgets/file_preview/attachment_preview_target.dart';
import 'package:readyagent_client/pages/chat/widgets/messages/chat_markdown.dart';
import 'package:readyagent_client/pages/local_workspace/services/local_download_cards.dart';
import 'package:readyagent_core/chat/chat_models.dart';

void main() {
  testWidgets(
      'a Markdown link and two published revisions share one working download',
      (tester) async {
    final root = Directory.systemTemp.createTempSync('published-cards-');
    addTearDown(() => root.deleteSync(recursive: true));
    const name = '路演 (终稿).pptx';
    Map<String, Object?> snapshot(String revision, String source) {
      final record = File('${root.path}/artifacts/$revision/record.json');
      record.parent.createSync(recursive: true);
      record.writeAsStringSync(jsonEncode({
        'source': {'workspace': root.path, 'name': source}
      }));
      final file = File('${root.path}/outputs/run/$revision/$name');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(revision);
      return {
        'name': name,
        'path': file.path,
        'size': revision.length,
        'text': ''
      };
    }

    final first = snapshot('v1', 'deck/$name');
    final last = snapshot('v2', 'deck/$name');
    final workspaceLink = root.uri
        .resolveUri(Uri(path: 'deck/$name'))
        .toFilePath()
        .replaceAll(r'\', '/');
    final row = {
      'role': 'assistant',
      'content': '已完成。\n\n[下载路演](<$workspaceLink>)',
      'attachments': jsonEncode([first, last]),
    };
    final cards = LocalDownloadCards();
    final projected = await tester.runAsync(() => cards.project(row));
    final text = projected!['content'] as String;
    expect(jsonDecode(projected['attachments'] as String), isEmpty);
    expect((projected['output_files'] as List<ChatFileItem>).single.filePath,
        last['path']);

    AttachmentPreviewTarget? selected;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AttachmentPreviewScope(
      open: (v) => selected = v,
      child: ChatMarkdownWidget(content: text),
    ))));
    expect(find.text('PPTX · 点击下载'), findsOneWidget);
    await tester.tap(find.text('下载路演'));
    await tester.pump();
    expect(selected!.name, name);
    expect(File.fromUri(Uri.parse(selected!.url)).readAsStringSync(), 'v2');

    final other = snapshot('other', 'other/$name');
    final multiple = await tester.runAsync(() => cards.project({
          ...row,
          'attachments': jsonEncode([first, last, other]),
        }));
    expect((multiple!['output_files'] as List<ChatFileItem>), hasLength(2));
    expect(await cards.project({...row, 'role': 'user'}),
        {...row, 'role': 'user'});
  });
}
