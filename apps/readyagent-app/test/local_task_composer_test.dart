import 'dart:async';
import 'package:readyagent_client/pages/chat/widgets/chat_session_view.dart';
import 'package:readyagent_client/pages/local_workspace/services/local_model_client.dart';
import 'package:readyagent_client/pages/local_workspace/employee_engine_select.dart';
import 'package:readyagent_client/pages/local_workspace/services/employee_model_catalog.dart';
import 'package:readyagent_client/pages/skills/widgets/skill_example_sheet.dart';
import 'package:readyagent_client/pages/chat/widgets/prompt_input/selected_skill_tag.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:readyagent_client/pages/local_workspace/services/community_runtime.dart';
import 'package:readyagent_client/pages/local_workspace/services/local_attachment.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:readyagent_client/pages/local_workspace/local_workspace_app.dart';
import 'package:readyagent_client/pages/skills/widgets/skill_card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:readyagent_client/pages/chat/widgets/prompt_input/prompt_input.dart';
import 'package:readyagent_client/pages/chat/widgets/prompt_input/rich_prompt_controller.dart';
import 'package:readyagent_client/pages/chat/widgets/create_agent_dialog.dart';
import 'package:readyagent_client/pages/local_workspace/local_task_skill_panel.dart';
import 'package:readyagent_client/pages/local_workspace/local_workspace_controller.dart';
import 'package:readyagent_client/pages/local_workspace/local_workspace_page.dart';
import 'package:readyagent_client/pages/local_workspace/services/local_skill_draft.dart';
import 'package:readyagent_client/pages/local_workspace/services/local_workspace_store.dart';
import 'package:readyagent_core/chat/chat_models.dart';
import 'package:readyagent_core/im/im_client.dart';

const sample = <String, Object?>{
  'id': 'skill',
  'name': '花叔 · 工作汇报',
  'description': '适合项目进度汇报',
  'prompt': '报告指令',
  'usage_example': '制作一份项目汇报，受众：[填写受众]。',
  'executable': 1,
};
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('accepted message consumes selected skill; the next message is plain',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1060, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = (await tester.runAsync(() => LocalWorkspaceStore.open(
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
        skills: [sample])))!;
    final c = _AcceptingController(store)..catalogAttempted = true;
    await tester.runAsync(() async {
      await store.ensureBuiltinEmployee();
      await c.refresh();
    });
    c.marketSkillIds = {'skill'};
    final scope = ProviderContainer(
        overrides: [localWorkspaceProvider.overrideWith((ref) async => c)]);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: scope,
        child: const MaterialApp(
            home: Scaffold(body: LocalWorkspacePage(section: '/chat')))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('local-chat-skills-button')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('使用'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    final draft = tester.widget<PromptInput>(find.byType(PromptInput)).controller
        as RichPromptController;
    for (final text in ['制作演示', '确认大纲']) {
      draft.text = text;
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('local-task-send-button')));
      await tester.pumpAndSettle();
      expect(draft.textWithoutAttachmentTokens, isEmpty);
      expect(find.byType(SelectedSkillTag), findsNothing);
    }
    expect(c.selections, [['skill'], isEmpty]);
    await tester.pumpWidget(const SizedBox.shrink());
    scope.dispose();
    c.dispose();
    await tester.runAsync(() => store.db.close());
  });
  testWidgets('send shows the saved turn before the engine is ready',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1060, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = (await tester.runAsync(() => LocalWorkspaceStore.open(
        factory: databaseFactoryFfi, path: inMemoryDatabasePath, skills: [])))!;
    final started = Completer<void>();
    final resume = Completer<void>();
    final c = LocalWorkspaceController(store, ensureTools: (_) async {
      started.complete();
      await resume.future;
      throw const LocalModelException('测试结束');
    })..catalogAttempted = true;
    await tester.runAsync(() async {
      await store.ensureBuiltinEmployee();
      await c.refresh();
    });
    final scope = ProviderContainer(
        overrides: [localWorkspaceProvider.overrideWith((ref) async => c)]);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: scope, child: const LocalWorkspaceApp()));
    await tester.pumpAndSettle();
    final composer = tester.widget<PromptInput>(find.byType(PromptInput)).controller
        as RichPromptController;
    const text = '发送反馈验收';
    composer.text = text;
    await tester.pump();
    final watch = Stopwatch()..start();
    await tester.tap(find.byKey(const ValueKey('local-task-send-button')));
    for (var i = 0; i < 50; i++) {
      await tester.pump();
      final messages = tester.widget<ChatSessionView>(find.byType(ChatSessionView)).state.messages;
      if (messages.any((m) => m.content == text)) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    final session = tester.widget<ChatSessionView>(find.byType(ChatSessionView)).state;
    expect(session.messages.any((m) => m.content == text), isTrue);
    expect(session.isSending, isTrue);
    expect(started.isCompleted, isTrue);
    expect(composer.text, isEmpty);
    debugPrint('发送点击至消息可见（Windows widget 测试，含测试驱动开销）: ${watch.elapsedMilliseconds} ms');
    final done = Completer<void>();
    final id = c.employees.single['id'] as String;
    c.addListener(() {
      if (!c.busy(id) && !done.isCompleted) done.complete();
    });
    resume.complete();
    for (var i = 0; i < 100 && !done.isCompleted; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(done.isCompleted, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    scope.dispose();
    c.dispose();
    await tester.runAsync(store.db.close);
  });

  test('inserting and replacing a template keeps attachments and their order',
      () {
    final c = RichPromptController(text: '前半段');
    addTearDown(c.dispose);
    c.selection = const TextSelection.collapsed(offset: 3);
    c.insertAttachment(const RichPromptAttachment(
        id: 'a',
        fileName: '材料.txt',
        fileType: ChatFileType.file,
        status: RichAttachmentStatus.ready,
        block: ImMessageBlock(kind: ImMessageBlockKind.file, url: '/材料.txt')));
    c.text = '后半段';
    applyLocalSkillExample(c, '模板', replace: false);
    expect(c.textWithoutAttachmentTokens, contains('前半段'));
    expect(c.textWithoutAttachmentTokens, contains('后半段\n\n模板'));
    expect(c.attachments.single.id, 'a');
    applyLocalSkillExample(c, '新模板', replace: true);
    expect(c.textWithoutAttachmentTokens.trim(), '新模板');
    expect(c.attachments.single.id, 'a');
    expect(c.toMixedBlocks().where((b) => b.kind == ImMessageBlockKind.file),
        hasLength(1));
  });
  testWidgets('task composer supports slash, send/stop and hides emoji/history',
      (tester) async {
    final c = RichPromptController();
    final focus = FocusNode();
    addTearDown(c.dispose);
    addTearDown(focus.dispose);
    var opened = 0;
    var sent = 0;
    var stopped = 0;
    Widget host({bool sending = false}) => ProviderScope(
            child: MaterialApp(
                home: Scaffold(
          body: Align(
              alignment: Alignment.bottomCenter,
              child: PromptInput(
                taskComposer: true,
                focusNode: focus,
                controller: c,
                onPickAttachment: (_) {},
                onPickFromDrive: () {},
                onSend: (_) => sent++,
                onStop: () => stopped++,
                isSending: sending,
                onSkillShortcut: () => opened++,
                runtimeControls: const Text('工作目录  帮我批准  技能  选择模型'),
              )),
        )));
    await tester.pumpWidget(host());
    expect(find.byTooltip('表情'), findsNothing);
    expect(find.byTooltip('编辑数字员工'), findsNothing);
    expect(find.byIcon(CupertinoIcons.ellipsis), findsNothing);
    expect(find.byIcon(CupertinoIcons.clock), findsNothing);
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.slash, character: '/');
    expect(opened, 1);
    expect(c.text, isEmpty);
    await tester.enterText(find.byType(TextField), '输入完成');
    await tester.pump();
    final sendIcon = tester.widget<Icon>(find.descendant(
        of: find.byKey(const ValueKey('local-task-send-button')),
        matching: find.byIcon(CupertinoIcons.paperplane_fill)));
    expect(
        sendIcon.color,
        Theme.of(tester.element(find.byType(PromptInput)))
            .colorScheme
            .onPrimary);
    await tester.tap(find.byTooltip('发送'));
    expect(sent, 1);
    c.insertAttachment(const RichPromptAttachment(
        id: 'new-file',
        fileName: '附件.txt',
        fileType: ChatFileType.file,
        status: RichAttachmentStatus.ready,
        block: ImMessageBlock(kind: ImMessageBlockKind.file, url: '/附件.txt')));
    await tester.pump();
    expect(find.text('附件.txt'), findsOneWidget);
    c.removeAttachment('new-file');
    await tester.pump();
    expect(find.text('附件.txt'), findsNothing);
    await tester.pumpWidget(host(sending: true));
    await tester.tap(find.byTooltip('停止生成'));
    expect(stopped, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'global selection preserves draft; examples insert; employee editor has no skills',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1060, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = (await tester.runAsync(() => LocalWorkspaceStore.open(
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
        skills: [sample])))!;
    final c = LocalWorkspaceController(store)..catalogAttempted = true;
    await tester.runAsync(() async {
      await store.ensureBuiltinEmployee();
      await c.refresh();
    });
    c.marketSkillIds = {'skill'};
    final scope = ProviderContainer(
        overrides: [localWorkspaceProvider.overrideWith((ref) async => c)]);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: scope,
        child: const MaterialApp(
            home: Scaffold(body: LocalWorkspacePage(section: '/chat')))));
    await tester.pumpAndSettle();
    final prompt = tester.widget<PromptInput>(find.byType(PromptInput));
    final draft = prompt.controller as RichPromptController;
    draft.text = '写到一半';
    await tester.pump();
    expect(find.byTooltip('表情'), findsNothing);
    expect(find.byTooltip('编辑数字员工'), findsNothing);
    expect(find.byIcon(CupertinoIcons.ellipsis), findsNothing);
    expect(find.text('更多技能'), findsNothing);
    expect(find.byKey(const ValueKey('local-chat-history-button')),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('local-chat-skills-button')));
    await tester.pumpAndSettle();
    expect(find.byType(LocalTaskSkillPanel), findsOneWidget);
    final skillToggle = find.descendant(
        of: find.byKey(const ValueKey('local-chat-skills-button')),
        matching: find.byType(OutlinedButton));
    final toggle = tester.widget<OutlinedButton>(skillToggle);
    final primary = Theme.of(tester.element(skillToggle)).colorScheme.primary;
    expect(toggle.style!.foregroundColor!.resolve({}), primary);
    expect(toggle.style!.backgroundColor!.resolve({}),
        primary.withValues(alpha: .08));
    final chevron = tester.widget<Icon>(find.descendant(
        of: skillToggle, matching: find.byIcon(CupertinoIcons.chevron_right)));
    expect(chevron.color, primary);
    expect(draft.text, '写到一半');
    await tester.tap(find.text('示例'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(SkillExampleSheet), findsOneWidget);
    expect(draft.text, '写到一半');
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(LocalTaskSkillPanel), findsOneWidget);
    draft.text = List.filled(24, '项目名称：[项目名称]，请根据材料生成演示。').join('\n');
    for (final size in [const Size(900, 620), const Size(1080, 820)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
          find.byKey(const ValueKey('local-task-send-button')), findsOneWidget);
    }
    await tester.binding.setSurfaceSize(const Size(1060, 780));
    draft.text = '写到一半';
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('使用'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(draft.text, '写到一半');
    expect(find.byType(SelectedSkillTag), findsOneWidget);
    expect(find.textContaining('本次：'), findsNothing);
    final badge = tester.widget<Container>(find
        .descendant(
            of: find.byType(SelectedSkillTag), matching: find.byType(Container))
        .first);
    final badgeScheme =
        Theme.of(tester.element(find.byType(SelectedSkillTag))).colorScheme;
    expect((badge.decoration as BoxDecoration).color,
        badgeScheme.primary.withValues(alpha: .08));
    expect(c.employees.single['skills'], '[]');
    await tester.tap(find.text('查看示例'));
    await tester.pumpAndSettle();
    expect(find.text(sample['usage_example'] as String), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);
    expect(tester.getSize(find.byType(SkillExampleSheet)).height,
        greaterThan(500));
    expect(draft.text, '写到一半');
    await tester.tap(find.text('填入对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('追加到草稿'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(draft.textWithoutAttachmentTokens, contains('写到一半'));
    expect(draft.textWithoutAttachmentTokens, contains('[填写受众]'));
    expect(c.employees.single['skills'], '[]');
    final beforeReplace = draft.textWithoutAttachmentTokens;
    await tester.tap(find.text('查看示例'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('填入对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('替换草稿'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('替换当前草稿？'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('取消'));
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pumpAndSettle();
    expect(draft.textWithoutAttachmentTokens, beforeReplace);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(800, 650));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('local-chat-history-button')));
    await tester.pumpAndSettle();
    expect(find.text('聊天历史'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    scope.dispose();
    c.dispose();
    await tester.runAsync(() => store.db.close());
    await tester.pumpWidget(ProviderScope(
        overrides: [employeeEngineCheckProvider.overrideWithValue((_) async => null)],
        child: MaterialApp(
            home: Scaffold(
                body: CreateAgentDialog(
      localOptions:
          LocalAgentEditorOptions(skills: const [], saveAvatar: (p) async => p),
    )))));
    await tester.pumpAndSettle();
    expect(find.text('核心技能'), findsNothing);
    expect(find.text('选择技能'), findsNothing);
    expect(find.text('能力装配'), findsNothing);
  });
  testWidgets('marketplace use selects a skill without prompt or example dialog',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1060, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = (await tester.runAsync(() => LocalWorkspaceStore.open(
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
        skills: [{...sample, 'executable': 0}])))!;
    final c = _SlowSkillController(store)..catalogAttempted = true;
    await tester.runAsync(() async {
      await store.ensureBuiltinEmployee();
      await c.refresh();
    });
    c.marketSkillIds = {'skill'};
    final scope = ProviderContainer(
        overrides: [localWorkspaceProvider.overrideWith((ref) async => c)]);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: scope, child: const LocalWorkspaceApp()));
    await tester.pumpAndSettle();
    final router = GoRouter.of(tester.element(find.byType(LocalWorkspacePage)));
    router.go('/inspire');
    await tester.pumpAndSettle();
    final card = tester.widget<SkillCard>(find.byType(SkillCard));
    expect(card.addLabel, '使用');
    card.onAdd!();
    await tester.pump();
    await tester.pump();
    expect(router.routeInformationProvider.value.uri.path, '/chat');
    expect(find.textContaining('正在准备'), findsOneWidget);
    expect(find.byType(PromptInput), findsOneWidget);
    c.ready.complete();
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(SkillExampleSheet), findsNothing);
    expect(find.byType(SelectedSkillTag), findsOneWidget);
    final draft = tester.widget<PromptInput>(find.byType(PromptInput)).controller
        as RichPromptController;
    expect(draft.textWithoutAttachmentTokens, isEmpty);
    await tester.runAsync(() async {
      await store.db.update('skills', {'executable': 1}, where: 'id = ?', whereArgs: ['skill']);
      await c.refresh();
    });
    draft.text = '保留已有草稿';
    router.go('/inspire');
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      tester.widget<SkillCard>(find.byType(SkillCard)).onAdd!();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(c.installs, 1, reason: 'Selecting the installed skill must not scan it again');
    expect(draft.textWithoutAttachmentTokens, '保留已有草稿');
    expect(find.byType(SelectedSkillTag), findsOneWidget);
    expect(find.text('选择数字员工'), findsNothing);
    expect(c.employees.single['skills'], '[]');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    scope.dispose();
    c.dispose();
    await tester.runAsync(() => store.db.close());
  });

  testWidgets(
      'skills float above the composer without resizing or changing the draft',
      (tester) async {
    final draft =
        RichPromptController(text: List.filled(24, '保留正在编辑的草稿').join('\n'));
    final focus = FocusNode();
    addTearDown(draft.dispose);
    addTearDown(focus.dispose);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final size in [const Size(680, 820), const Size(420, 560)]) {
      await tester.binding.setSurfaceSize(size);
      Widget host(bool open) => ProviderScope(
              child: MaterialApp(
                  home: Scaffold(
            body: Align(
                alignment: Alignment.bottomCenter,
                child: PromptInput(
                  taskComposer: true,
                  controller: draft,
                  focusNode: focus,
                  onPickAttachment: (_) {},
                  onPickFromDrive: () {},
                  onSend: (_) {},
                  onStop: () {},
                  isSending: false,
                  taskSkillsPanel: open
                      ? LocalTaskSkillPanel(
                          onExample: (_) {},
                          skills: const [sample],
                          onClose: () {},
                          onUse: (_, __) async {})
                      : null,
                  runtimeControls: const Text('工作目录  技能'),
                )),
          )));
      await tester.pumpWidget(host(false));
      await tester.pumpAndSettle();
      final editor = tester.getRect(find.byType(TextField));
      final send =
          tester.getRect(find.byKey(const ValueKey('local-task-send-button')));
      final text = draft.text;
      await tester.pumpWidget(host(true));
      await tester.pumpAndSettle();
      final popover = tester
          .getRect(find.byKey(const ValueKey('local-task-skill-popover')));
      final input = find
          .descendant(
              of: find.byType(PromptInput), matching: find.byType(TextField))
          .first;
      expect(tester.getRect(input), editor);
      expect(
          tester.getRect(find.byKey(const ValueKey('local-task-send-button'))),
          send);
      expect(
          popover.bottom,
          tester
                  .getRect(
                      find.byKey(const ValueKey('local-task-composer-anchor')))
                  .top +
              1);
      expect(popover.bottom, lessThanOrEqualTo(editor.top));
      expect(popover.top, greaterThanOrEqualTo(0));
      expect(draft.text, text);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(host(false));
      await tester.pumpAndSettle();
      expect(
          find.byKey(const ValueKey('local-task-skill-popover')), findsNothing);
    }
  });

  testWidgets(
      'skill picker displays and searches tags separately from scenarios',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final width in [680.0, 420.0]) {
      await tester.binding.setSurfaceSize(Size(width, 700));
      var examplesOpened = 0;
      await tester.pumpWidget(MaterialApp(
          key: ValueKey(width),
          home: Scaffold(
              body: Align(
            alignment: Alignment.bottomCenter,
            child: LocalTaskSkillPanel(
                onExample: (_) => examplesOpened++,
                skills: const [
                  {
                    ...sample,
                    'tags': ['HTML演示', '视觉设计'],
                    'scenarios': ['工作汇报', '项目进度汇报']
                  }
                ],
                onClose: () {},
                onUse: (_, __) async {}),
          ))));
      await tester.pumpAndSettle();
      expect(find.byIcon(CupertinoIcons.clear_thick_circled), findsNothing);
      expect(find.byTooltip('收起技能'), findsNothing);
      expect(find.text('HTML演示'), findsOneWidget);
      expect(find.text('视觉设计'), findsOneWidget);
      expect(find.text('工作汇报 · 项目进度汇报'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.enterText(find.byType(TextField), '视觉设计');
      await tester.pumpAndSettle();
      expect(find.text('花叔 · 工作汇报'), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.clear_thick_circled), findsOneWidget);
      await tester.tap(find.byIcon(CupertinoIcons.clear_thick_circled));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty);
      expect(find.byType(LocalTaskSkillPanel), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.clear_thick_circled), findsNothing);
      await tester.tap(find.text('示例'));
      await tester.pumpAndSettle();
      expect(find.text('HTML演示'), findsOneWidget);
      expect(examplesOpened, 1);
      expect(find.text(sample['usage_example'] as String), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      'skill preparation errors remain visible with retryable actions in a small dark panel',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
            body: Center(
          child: LocalTaskSkillPanel(
              onExample: (_) {},
              skills: const [sample],
              onClose: () {},
              onUse: (_, __) async => throw StateError('本地技能文件已变化')),
        ))));
    await tester.tap(find.text('使用'));
    await tester.pumpAndSettle();
    expect(find.text('本地技能文件已变化'), findsOneWidget);
    await tester.tap(find.text('示例'));
    await tester.pumpAndSettle();
    expect(find.text('本地技能文件已变化'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _AcceptingController extends LocalWorkspaceController {
  _AcceptingController(super.store);
  final selections = <List<String>>[];
  @override
  Future<LocalRow?> send(LocalRow employee, String text,
      {List<String> selectedSkillIds = const [],
      List<LocalAttachment> attachments = const [],
      CommunityApproval? approve,
      void Function()? onAccepted,
      CancelToken? executionToken,
      EmployeeModelChoice? modelChoice,
      bool useChatDefault = false}) async {
    selections.add(List.of(selectedSkillIds));
    onAccepted?.call();
    return null;
  }
}


class _SlowSkillController extends LocalWorkspaceController {
  _SlowSkillController(super.store);
  final ready = Completer<void>();

  @override
  Future<void> installSkill(String id) {
    installs++;
    return ready.future;
  }

  int installs = 0;
}
