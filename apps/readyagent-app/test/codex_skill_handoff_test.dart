import 'dart:async';
import 'dart:io';

import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:readyagent_client/pages/local_workspace/services/desktop_skill_handoff.dart';
import 'package:readyagent_client/pages/local_workspace/services/community_skill_catalog.dart';
import 'package:readyagent_client/pages/local_workspace/services/community_skill_installer.dart';
import 'package:readyagent_client/pages/skills/widgets/skill_card.dart';

import 'skill_gallery_actions_test.dart' show exampleSkill;

class _TestDocuments extends PathProviderPlatform {
  _TestDocuments(this.path);
  final String path;

  @override
  Future<String> getApplicationDocumentsPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('handoff reuses the client workspace and preserves output across skills',
      () async {
    final root = await Directory.systemTemp.createTemp('codex-handoff-test-');
    addTearDown(() => root.delete(recursive: true));
    final previousProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestDocuments(root.path);
    addTearDown(() => PathProviderPlatform.instance = previousProvider);
    final oldOutput = File('${root.path}/zhiban/generated.pptx');
    oldOutput.parent.createSync();
    oldOutput.writeAsStringSync('old project');
    final catalog = CommunitySkillCatalog.bundled();
    final data = await catalog.fetch();
    final skill = Map<String, dynamic>.from((data['items'] as List)
        .firstWhere((s) => s['code'] == 'huashu-design') as Map);
    final bundle = await catalog.downloadBundle(skill['skill_uuid'] as String);
    final expected = parseCommunitySkillBundle({
      'bytes': bundle.bytes,
      'sha256': bundle.sha256,
      'code': skill['code'] as String,
      'version': skill['latest_version'] as String,
    })['files'] as Map<String, Uint8List>;
    final launched = <Uri>[];
    final service = DesktopSkillHandoff(
        catalog: catalog,
        launcher: (uri) async {
          // No launch until the entire package has been written.
          final path = uri.queryParameters['path']!;
          for (final file in expected.entries) {
            expect(
                File('$path/.agents/skills/huashu-design/${file.key}')
                    .readAsBytesSync(),
                file.value);
          }
          launched.add(uri);
          return true;
        });
    const prompt = '请使用 huashu-design skill\n原样保留 中文 & + # ? % /\n第二行 14pt。';
    final first = await service.open(skill, prompt);
    File('$first/generated.pptx').writeAsStringSync('keep output');
    final second = await service.open(skill, prompt);
    expect(first, second);
    expect(first,
        Directory('${root.path}/ReadyAgent').resolveSymbolicLinksSync());
    expect(File('$first/generated.pptx').readAsStringSync(), 'keep output');
    expect(File('$first/prompt.txt').readAsStringSync(), prompt);
    for (final uri in launched) {
      expect(uri.scheme, 'codex');
      expect(uri.host, 'threads');
      expect(uri.path, '/new');
      expect(uri.queryParameters.keys, unorderedEquals(['path', 'prompt']));
      expect(uri.queryParameters['prompt'], prompt);
      expect(uri.toString(), contains('%20'));
    }
    expect(launched, hasLength(2));

    // A corrupt/mismatched identity must not export files or open the client.
    await expectLater(service.open({...skill, 'code': '../escape'}, prompt),
        throwsStateError);
    expect(launched, hasLength(2));
    expect(Directory(first).listSync().whereType<Directory>(), hasLength(1));

    final another = Map<String, dynamic>.from((data['items'] as List)
        .firstWhere((s) => s['code'] == 'ppt-master') as Map);
    final otherService = DesktopSkillHandoff(
        catalog: catalog, launcher: (_) async => true);
    expect(await otherService.open(another, '新提示词'), first);
    expect(
        File('$first/.agents/skills/ppt-master/SKILL.md').existsSync(), isTrue);
    expect(File('$first/.agents/skills/huashu-design/SKILL.md').existsSync(),
        isTrue);
    expect(File('$first/generated.pptx').readAsStringSync(), 'keep output');
    expect(File('$first/prompt.txt').readAsStringSync(), '新提示词');
    // Restore a damaged bundle without leaving stale resources or touching output.
    File('$first/.agents/skills/huashu-design/stale.txt')
        .writeAsStringSync('old');
    File('$first/.agents/skills/huashu-design/SKILL.md')
        .writeAsStringSync('broken');
    await service.open(skill, prompt);
    expect(File('$first/.agents/skills/huashu-design/stale.txt').existsSync(),
        isFalse);
    expect(File('$first/generated.pptx').readAsStringSync(), 'keep output');
    expect(Directory('$first/.agents/skills').listSync(), hasLength(2));
    final claude = DesktopSkillHandoff(
        catalog: catalog,
        target: SkillHandoffTarget.claudeCode,
        launcher: (uri) async {
          expect(uri.queryParameters['folder'], first);
          return true;
        });
    expect(await claude.open(skill, prompt), first);
    expect(File('$first/.claude/skills/huashu-design/SKILL.md').existsSync(),
        isTrue);
    expect(oldOutput.readAsStringSync(), 'old project');
    expect(File('$first/.agents/skills/huashu-design/SKILL.md').existsSync(),
        isTrue);
    expect(File('$first/generated.pptx').readAsStringSync(), 'keep output');
  }, timeout: const Timeout(Duration(minutes: 3)));

  test(
      'missing Codex reports failure and retains a recoverable skill and prompt',
      () async {
    final root = await Directory.systemTemp.createTemp('codex-missing-test-');
    addTearDown(() => root.delete(recursive: true));
    final catalog = CommunitySkillCatalog.bundled();
    final data = await catalog.fetch();
    final skill =
        Map<String, dynamic>.from((data['items'] as List).first as Map);
    final service = DesktopSkillHandoff(
        root: root.path, catalog: catalog, launcher: (_) async => false);
    await expectLater(
        service.open(skill, '不自动发送'),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', contains('无法打开 Codex'))));
    final workspace = root.path;
    expect(File('$workspace/prompt.txt').readAsStringSync(), '不自动发送');
    expect(
        File('$workspace/.agents/skills/${skill['code']}/SKILL.md')
            .existsSync(),
        isTrue);
  });

  test('Claude prepares project skills and an exact unsent draft', () async {
    final root = await Directory.systemTemp.createTemp('claude-handoff-test-');
    addTearDown(() => root.delete(recursive: true));
    final catalog = CommunitySkillCatalog.bundled();
    final data = await catalog.fetch();
    final skill = Map<String, dynamic>.from((data['items'] as List)
        .firstWhere((s) => s['code'] == 'huashu-design') as Map);
    final launched = <Uri>[];
    final service = DesktopSkillHandoff(
        target: SkillHandoffTarget.claudeCode,
        root: root.path,
        catalog: catalog,
        launcher: (uri) async {
          launched.add(uri);
          return true;
        });
    const prompt = '请使用 huashu-design skill\n中文 & + # ? % /\n全部文字可编辑。';
    final path = await service.open(skill, prompt);
    final uri = launched.single;
    expect(uri.scheme, 'claude');
    expect(uri.host, 'code');
    expect(uri.path, '/new');
    expect(uri.queryParameters, {'folder': path, 'q': prompt});
    expect(File('$path/prompt.txt').readAsStringSync(), prompt);
    expect(File('$path/.claude/skills/huashu-design/SKILL.md').existsSync(),
        isTrue);
    expect(Directory('$path/.claude/skills/huashu-design/scripts').existsSync(),
        isTrue);
    expect(Directory('$path/.agents').existsSync(), isFalse);
    await expectLater(service.open(skill, '中' * 14001), throwsStateError);
    expect(launched, hasLength(1));
    expect(await service.open(skill, prompt), path);
    expect(launched, hasLength(2));
    expect(root.listSync().whereType<Directory>(), hasLength(1));
    // Never follow a replaced prompt file into an unrelated user file.
    final external = File('${root.path}/output.txt')..writeAsStringSync('keep');
    File('$path/prompt.txt').deleteSync();
    Link('$path/prompt.txt').createSync(external.path);
    await expectLater(service.open(skill, prompt), throwsStateError);
    expect(external.readAsStringSync(), 'keep');
    expect(launched, hasLength(2));
  });

  testWidgets(
      'use menu fits compact card and routes desktop clients without local sending',
      (tester) async {
    var local = 0, codex = 0, claude = 0;
    final pending = Completer<void>();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 280,
                    height: 280,
                    child: SkillCard(
                        skill: exampleSkill(),
                        onTap: () {},
                        onSource: () {},
                        onDownload: () async {},
                        onAdd: () => local++,
                        onUseInClaudeCode: () async {
                          claude++;
                        },
                        onUseInCodex: () {
                          codex++;
                          return pending.future;
                        },
                        addLabel: '使用'))))));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('使用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('在 ReadyAgent 中使用'));
    await tester.pumpAndSettle();
    expect(local, 1);
    await tester.tap(find.text('使用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('在 Claude Code 中使用'));
    await tester.pumpAndSettle();
    expect(claude, 1);
    expect(local, 1);
    expect(codex, 0);
    await tester.tap(find.text('使用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('在 Codex 中使用'));
    await tester.pump();
    await tester.pump();
    expect(codex, 1);
    expect(local, 1);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    pending.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
