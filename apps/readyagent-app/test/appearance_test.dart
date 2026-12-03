import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:readyagent_client/pages/chat/widgets/chat_history_panel.dart';
import 'package:readyagent_ui/widgets/ui_field_style.dart';
import 'package:readyagent_client/widgets/page_header.dart';
import 'package:readyagent_client/pages/digital_employee/widgets/agent_card.dart';
import 'package:readyagent_core/chat/chat_models.dart';
import 'package:readyagent_ui/widgets/ui_segmented_tabs.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nexwork/layout/widgets/appearance_switch.dart';
import 'package:readyagent_client/services/appearance_controller.dart';
import 'package:readyagent_client/config/appearance_colors.dart';
import 'package:readyagent_client/pages/skills/widgets/skill_gallery_theme.dart';
import 'package:readyagent_ui/themes/app_theme.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('default day and persisted choices survive fresh controllers', () async {
    final a = AppearanceController();
    await a.initialize();
    expect(a.value, ThemeMode.light);
    await a.select(ThemeMode.dark);
    final b = AppearanceController();
    await b.initialize();
    expect(b.value, ThemeMode.dark);
    await b.select(ThemeMode.light);
    await a.initialize();
    expect(a.value, ThemeMode.light);
    a.dispose();
    b.dispose();
  });
  test('unknown stored preference falls back to day', () async {
    SharedPreferences.setMockInitialValues(
        {AppearanceController.preferenceKey: 'invalid'});
    final a = AppearanceController();
    await a.initialize();
    expect(a.value, ThemeMode.light);
    a.dispose();
  });
  test('night contrast and gallery typography', () {
    final light = AppTheme.light(), dark = AppTheme.dark();
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (x > y ? x + .05 : y + .05) / (x > y ? y + .05 : x + .05);
    }

    expect(light.colorScheme.surface, Colors.white);
    expect(dark.primaryColor, dark.colorScheme.primary);
    expect(light.colorScheme.primary, AppTheme.brandColor);
    for (final bg in [
      dark.colorScheme.surface,
      dark.colorScheme.surfaceContainerLow,
      dark.colorScheme.primaryContainer
    ]) {
      expect(contrast(dark.colorScheme.onSurface, bg), greaterThan(7));
      expect(contrast(dark.colorScheme.onSurfaceVariant, bg), greaterThan(4.5));
    }
    expect(contrast(dark.colorScheme.primary, dark.colorScheme.onPrimary),
        greaterThan(4.5));
    final day = skillGalleryTheme(light).textTheme.bodyMedium!,
        night = skillGalleryTheme(dark).textTheme.bodyMedium!;
    expect(night.fontFamily, day.fontFamily);
    expect(night.fontSize, day.fontSize);
  });
  testWidgets('day/night switches colors and preserves draft', (tester) async {
    final a = AppearanceController();
    await a.initialize();
    final draft = TextEditingController(text: '尚未发送的内容');
    addTearDown(a.dispose);
    addTearDown(draft.dispose);
    await tester.pumpWidget(ValueListenableBuilder<ThemeMode>(
        valueListenable: a,
        builder: (_, mode, __) => MaterialApp(
              theme: AppTheme.light(),
              darkTheme: AppTheme.dark(),
              themeMode: mode,
              builder: AppTheme.cupertinoThemeBuilder,
              home: Scaffold(
                  body: Column(children: [
                SizedBox(
                    width: 176,
                    child: AppearanceSwitch(controller: a)),
                TextField(controller: draft),
                Builder(
                    builder: (context) => ColoredBox(
                        key: const ValueKey('bubble'),
                        color: AppearanceColors.primaryContainer(
                            context, const Color(0xFFDCEBFF)),
                        child: const Text('消息'))),
              ])),
            )));
    expect(
        tester.widget<ColoredBox>(find.byKey(const ValueKey('bubble'))).color,
        const Color(0xFFDCEBFF));
    expect(find.byTooltip('切换到夜间模式'), findsOneWidget);
    await tester.tap(find.text('日间外观'));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(TextField));
    expect(Theme.of(context).brightness, Brightness.dark);
    expect(CupertinoTheme.of(context).brightness, Brightness.dark);
    expect(draft.text, '尚未发送的内容');
    expect(
        tester.widget<ColoredBox>(find.byKey(const ValueKey('bubble'))).color,
        AppTheme.dark().colorScheme.primaryContainer);
    expect(find.byTooltip('切换到日间模式'), findsOneWidget);
    await tester.tap(find.text('夜间外观'));
    await tester.pumpAndSettle();
    expect(Theme.of(context).brightness, Brightness.light);
    expect(
        tester.widget<ColoredBox>(find.byKey(const ValueKey('bubble'))).color,
        const Color(0xFFDCEBFF));
    expect(tester.takeException(), isNull);
  });
  testWidgets('collapsed mode has an accessible toggle', (tester) async {
    final a = AppearanceController();
    await a.initialize();
    addTearDown(a.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 64,
                child: AppearanceSwitch(controller: a, collapsed: true)))));
    expect(find.text('日间外观'), findsNothing);
    await tester.tap(find.byTooltip('切换到夜间模式'));
    await tester.pumpAndSettle();
    expect(a.value, ThemeMode.dark);
    expect(find.byTooltip('切换到日间模式'), findsOneWidget);
  });
  testWidgets('employee card and header change only colors; tabs stay legible', (tester) async {
    final agent = AgentItem(agentId: 'theme-test', name: '小知', description: '本地助手',
      avatarUrl: '', status: 'published', isDefault: false, syncStatus: 'synced', lastSyncedAt: null);
    Widget page(ThemeData theme) => MaterialApp(theme: theme, home: Scaffold(body: Column(children: [
      const PageHeader(title: '数字员工', subtitle: '选择员工'),
      SizedBox(width: 430, child: AgentCard(agent: agent, sourceLabel: '内置助手', canEdit: false,
        onTap: () {}, onEdit: () {}, onDelete: () {})),
      UiSegmentedTabs<int>(groupId: 'appearance-regression', tabs: const [
        UiSegmentedTab(value: 0, label: '全部'), UiSegmentedTab(value: 1, label: '我的')],
        current: 0, onChanged: (_) {}),
    ])));
    await tester.pumpWidget(page(AppTheme.light())); await tester.pumpAndSettle();
    final cardSize = tester.getSize(find.byType(AgentCard));
    final headerSize = tester.getSize(find.byType(PageHeader));
    Container header() => tester.widget<Container>(find.descendant(of: find.byType(PageHeader), matching: find.byType(Container)).first);
    Container card() => tester.widget<Container>(find.descendant(of: find.byType(AgentCard), matching: find.byType(Container)).first);
    expect(header().color, Colors.white);
    expect((card().decoration! as BoxDecoration).color, Colors.white);
    await tester.pumpWidget(page(AppTheme.dark())); await tester.pumpAndSettle();
    expect(header().color, AppTheme.dark().colorScheme.surface);
    expect((card().decoration! as BoxDecoration).color, AppTheme.dark().colorScheme.surface);
    expect(tester.getSize(find.byType(AgentCard)), cardSize);
    expect(tester.getSize(find.byType(PageHeader)), headerSize);
    final tabText = tester.widget<Text>(find.text('全部'));
    expect(tabText.style!.color, AppTheme.dark().colorScheme.primary);
    expect(tester.takeException(), isNull);
  });

  test('night placeholder and field outlines are legible after compositing', () {
    final theme = AppTheme.dark(), scheme = AppTheme.dark().colorScheme;
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (x > y ? x + .05 : y + .05) / (x > y ? y + .05 : x + .05);
    }
    final fill = UiFieldStyle.defaultFillColor(scheme);
    final hint = Color.alphaBlend(theme.inputDecorationTheme.hintStyle!.color!, fill);
    expect(contrast(hint, fill), greaterThan(4.5));
    expect(contrast(UiFieldStyle.enabledBorderColor(scheme), fill), greaterThan(2));
    expect(fill, isNot(scheme.surface));
    final day = AppTheme.light().colorScheme;
    expect(UiFieldStyle.defaultFillColor(day), day.surface);
    expect(UiFieldStyle.enabledBorderColor(day), day.outlineVariant.withValues(alpha: .5));
  });

  testWidgets('history panel follows night theme for rows, filters and empty tabs', (tester) async {
    Widget history(ThemeData theme) => ProviderScope(child: MaterialApp(theme: theme,
      home: Scaffold(body: ChatHistoryPanel(localAgentName: '小知', localMessages: [
        ChatMessage(role: ChatRole.answer, content: '夜间历史正文', createdAt: DateTime(2026, 11, 30)),
      ]))));
    await tester.pumpWidget(history(AppTheme.light()));
    await tester.pumpAndSettle();
    Container panel() => tester.widget<Container>(find.descendant(of: find.byType(ChatHistoryPanel), matching: find.byType(Container)).first);
    expect((panel().decoration as BoxDecoration).color, Colors.white);
    expect(tester.widget<Text>(find.text('夜间历史正文')).style!.color, const Color(0xFF1D2129));
    await tester.pumpWidget(history(AppTheme.dark()));
    await tester.pumpAndSettle();
    final scheme = AppTheme.dark().colorScheme;
    expect((panel().decoration as BoxDecoration).color, scheme.surfaceContainerLow);
    expect(tester.widget<Text>(find.text('夜间历史正文')).style!.color, scheme.onSurface);
    expect(tester.widget<Text>(find.text('文件')).style!.color, scheme.onSurfaceVariant);
    await tester.tap(find.text('文件')); await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('图片与视频')); await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

}
