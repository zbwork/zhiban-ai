import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/pages/skills/services/skill_example_artifact.dart';
import 'package:readyagent_client/pages/skills/widgets/skill_artifact_preview.dart';
import 'package:readyagent_client/pages/skills/widgets/skill_example_sheet.dart';
import 'skill_gallery_actions_test.dart' show exampleSkill;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('six results have all pages, exact prompts and original download bytes',
      () async {
    final manifest = jsonDecode(await rootBundle
        .loadString(SkillExampleArtifact.assetPath('manifest.json'))) as Map;
    final prompts = jsonDecode(
        File('../../tools/curated_skill_presentation.json')
            .readAsStringSync()) as Map;
    final expected = {
      'baoyu-slide-deck': 12,
      'dashi-ppt': 15,
      'huashu-design': 12,
      'gorden-ppt-skill': 14,
      'ppt-master': 13,
      'codex-ppt': 12
    };
    expect(manifest.keys.toSet(), expected.keys.toSet());
    for (final code in expected.keys) {
      final artifact = (await SkillExampleArtifact.load(code, bundle: rootBundle))!;
      expect(artifact.pages.length, expected[code]);
      expect(artifact.prompt, prompts[code]['usage_example']);
      for (final page in artifact.pages) {
        for (final path in [page.image, page.thumbnail]) {
          final data = await rootBundle.load(path);
          expect(
              ascii.decode(data.buffer.asUint8List(data.offsetInBytes + 8, 4)),
              'WEBP');
        }
      }
      for (final entry in artifact.files.entries) {
        final data = await rootBundle.load(entry.value.asset);
        expect(
            sha256
                .convert(data.buffer
                    .asUint8List(data.offsetInBytes, data.lengthInBytes))
                .toString(),
            manifest[code]['files'][entry.key]['sha256']);
      }
    }
    expect(await SkillExampleArtifact.load('custom-user-skill'), isNull);
  });

  testWidgets(
      'preview pages, fullscreen position, thumbnail and download format',
      (tester) async {
    final artifact = (await tester
        .runAsync(() => SkillExampleArtifact.load('baoyu-slide-deck', bundle: rootBundle)))!;
    final formats = <String>[];
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SkillArtifactPreview(
                artifact: artifact,
                onDownload: (format) async {
                  formats.add(format);
                }))));
    await tester.pumpAndSettle();
    expect(find.text('1 / 12'), findsOneWidget);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('artifact-page-1')), findsOneWidget);
    await tester.tap(find.text('全屏'));
    await tester.pumpAndSettle();
    final fullscreen = find
        .byWidgetPredicate((w) => w is SkillArtifactPreview && w.fullscreen);
    expect(find.descendant(of: fullscreen, matching: find.text('2 / 12')),
        findsOneWidget);
    await tester
        .tap(find.descendant(of: fullscreen, matching: find.byTooltip('下一页')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出全屏'));
    await tester.pumpAndSettle();
    expect(find.text('3 / 12'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('第 1 页'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 12'), findsOneWidget);
    for (final format in ['PPTX', 'PDF']) {
      await tester.tap(find.text('下载成品'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下载 $format'));
      await tester.pumpAndSettle();
    }
    expect(formats, ['pptx', 'pdf']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'paired prompt copies exact text; desktop and narrow dark layouts fit',
      (tester) async {
    final artifact = (await tester
        .runAsync(() => SkillExampleArtifact.load('baoyu-slide-deck', bundle: rootBundle)))!;
    String? copied;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = (call.arguments as Map)['text'];
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final width in [1200.0, 520.0]) {
      await tester.binding.setSurfaceSize(Size(width, 660));
      await tester.pumpWidget(MaterialApp(
          theme: width == 520 ? ThemeData.dark() : ThemeData.light(),
          home: Scaffold(
              body: SkillExampleSheet(
                  skill: exampleSkill(),
                  artifact: artifact,
                  onClose: () {},
                  onFill: (_) async {}))));
      await tester.pumpAndSettle();
      if (width == 520) {
        await tester.tap(find.text('对应提示词').first);
        await tester.pumpAndSettle();
      }
      expect(find.text(artifact.prompt), findsOneWidget);
      expect(find.text(exampleSkill().usageExample), findsNothing);
      await tester.tap(find.text('复制示例'));
      await tester.pumpAndSettle();
      expect(copied, artifact.prompt);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
