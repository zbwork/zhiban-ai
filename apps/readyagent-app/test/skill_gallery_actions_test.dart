import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/config/client_assets.dart';
import 'package:readyagent_client/pages/local_workspace/services/community_skill_catalog.dart';
import 'package:readyagent_client/pages/local_workspace/services/community_skill_export.dart';
import 'package:readyagent_client/pages/skills/models/skill_models.dart';
import 'package:readyagent_client/pages/skills/widgets/skill_card.dart';
import 'package:readyagent_client/pages/skills/widgets/skills_content.dart';
import 'package:readyagent_client/pages/skills/providers/skills_providers.dart';
import 'package:readyagent_client/pages/skills/widgets/skill_example_sheet.dart';

Skill exampleSkill() => Skill(
    uuid: 'one',
    slug: 'huashu-design',
    displayName: 'huashu-design',
    description: '把材料组织成结构清晰、重点突出的演示稿。',
    source: 'official',
    status: 'active',
    installStatus: '',
    isInstalled: false,
    downloadCount: 999,
    versionCount: 1,
    author: 'alchaincyf',
    tags: ['PPT生成', 'HTML演示'],
    scenarios: ['工作汇报', '项目进度', '产品演示'],
    upstreamUrl: 'https://github.com/alchaincyf/huashu-design',
    usageExample:
        List.generate(50, (i) => '第$i段：为[目标受众]制作一份[主题]演示稿。').join('\n\n'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'six exports contain usable root skill and retain attribution and assets',
      () async {
    final client = CommunitySkillCatalog.bundled();
    final catalog = await client.fetch();
    for (final raw in catalog['items'] as List) {
      final item = Map<String, dynamic>.from(raw as Map);
      expect(item['name'], item['code']);
      expect(item['tags'], isNotEmpty);
      expect(item['scenarios'], isNotEmpty);
      final icon = (item['icon_url'] as String).replaceFirst('asset://', '');
      expect((await rootBundle.load(ClientAssets.path(icon))).lengthInBytes,
          greaterThan(100));
      final zip = ZipDecoder()
          .decodeBytes(await exportCommunitySkill(item, client: client));
      expect(zip.findFile('SKILL.md'), isNotNull);
      expect(zip.findFile('READYAGENT_INTEGRATION.md'), isNotNull);
      expect(zip.findFile('skill.zip'), isNull);
      expect(zip.files.any((f) => f.name.startsWith('scripts/')), isTrue);
      final readme =
          utf8.decode(zip.findFile('SKILL.md')!.content as List<int>);
      expect(readme, contains('---'));
    }
    final item =
        Map<String, dynamic>.from((catalog['items'] as List).first as Map);
    final bundle = await client.downloadBundle(item['skill_uuid']);
    expect(
        () => buildCommunitySkillExport({
              'bytes': bundle.bytes,
              'sha256': '0' * 64,
              'code': item['code'],
              'version': item['latest_version']
            }),
        throwsStateError);
  }, timeout: const Timeout(Duration(minutes: 3)));
  test('skill metadata survives copying and serialization', () {
    final s = exampleSkill();
    final roundTrip = Skill.fromJson(s.copyWith().toJson());
    expect(roundTrip.tags, s.tags);
    expect(roundTrip.scenarios, s.scenarios);
    expect(roundTrip.upstreamUrl, s.upstreamUrl);
    expect(roundTrip.usageExample, s.usageExample);
  });
  testWidgets('gallery fits six cards on desktop and reflows in narrow panels',
      (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    for (final width in [920.0, 640.0, 400.0]) {
      await tester.binding.setSurfaceSize(Size(width, 700));
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: SkillsContent(
        state: SkillsListState(
            skills: List.generate(6, (_) => exampleSkill()),
            hasReachedMax: true,
            isLoading: false,
            isRefreshing: false,
            error: null),
        scrollController: scroll,
        onSkillTap: (_) {},
        onSkillAdd: (_) {},
        onLoadMore: () {},
      ))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (width == 920) {
        expect(tester.getBottomRight(find.byType(SkillCard).last).dy,
            lessThan(700));
      }
    }
    await tester.binding.setSurfaceSize(null);
  });
  testWidgets(
      'compact card keeps title-aligned example action and routes all actions',
      (tester) async {
    var source = 0, download = 0, example = 0, use = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 280,
                    height: 280,
                    child: SkillCard(
                        skill: exampleSkill(),
                        onTap: () {},
                        onSource: () => source++,
                        onDownload: () async {
                          download++;
                        },
                        onShowExample: () => example++,
                        onAdd: () => use++,
                        addLabel: '使用'))))));
    expect(tester.takeException(), isNull);
    expect(find.text('免费'), findsNothing);
    expect(find.textContaining('999'), findsNothing);
    expect(find.text('适用场景'), findsOneWidget);
    expect(find.text('使用示例'), findsNothing);
    expect(find.textContaining('第0段'), findsNothing);
    await tester.tap(find.text('查看示例'));
    await tester.tap(find.text('来源'));
    expect(find.text('下载技能'), findsNothing);
    final button = tester.getRect(find.widgetWithText(FilledButton, '使用'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(button.center);
    await tester.pumpAndSettle();
    expect(find.text('在 ReadyAgent 中使用'), findsOneWidget);
    await mouse.moveTo(tester.getCenter(find.text('在 ReadyAgent 中使用')));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('下载技能'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('在 ReadyAgent 中使用'), findsNothing);
    await mouse.removePointer();
    await tester.tap(find.text('使用'));
    await tester.pumpAndSettle();
    final item = tester.getRect(find.byType(MenuItemButton).first);
    expect(item.left, closeTo(button.left + 6, 1));
    expect(item.top, greaterThan(button.bottom));
    expect(find.text('卸载技能'), findsNothing);
    await tester.tap(find.text('下载技能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('使用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('在 ReadyAgent 中使用'));
    await tester.pumpAndSettle();
    expect([source, download, example, use], [1, 1, 1, 1]);
    await tester.binding.setSurfaceSize(const Size(420, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    await tester.tap(find.text('使用'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(MenuItemButton).first).right,
        lessThanOrEqualTo(420));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('在 ReadyAgent 中使用'));
    await tester.pumpAndSettle();
  });
  testWidgets(
      'full example scrolls, copies exact text, and explicitly appends or replaces',
      (tester) async {
    String? copied;
    final fills = <bool>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                    width: 520,
                    child: SkillExampleSheet(
                        skill: exampleSkill(),
                        onClose: () {},
                        hasDraft: true,
                        onFill: (replace) async {
                          fills.add(replace);
                        }))))));
    expect(fills, isEmpty);
    expect(find.text(exampleSkill().usageExample), findsOneWidget);
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制示例'));
    await tester.pumpAndSettle();
    expect(copied, exampleSkill().usageExample);
    await tester.tap(find.text('填入对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('追加到草稿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('填入对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('替换草稿'));
    await tester.pumpAndSettle();
    expect(fills, [false, true]);
    expect(tester.takeException(), isNull);
  });
}
