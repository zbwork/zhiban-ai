import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:nexwork/onboarding/usage_guide_button.dart';
import 'package:flutter/material.dart';
import 'package:readyagent_ui/widgets/ui_select.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nexwork/onboarding/new_user_tasks_layer.dart';
import 'package:nexwork/onboarding/new_user_tasks_state.dart';
import 'package:readyagent_client/onboarding/task_guide_target.dart';
import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/model_service/models/ai_model_config.dart';
import 'package:readyagent_client/pages/model_service/widgets/provider_detail_panel.dart';
import 'package:readyagent_client/pages/model_service/providers/model_service_providers.dart';
import 'package:readyagent_client/pages/model_service/services/model_service_store.dart';
import 'package:readyagent_client/routes/route_paths.dart';

class EmptyStore extends ModelServiceStore {
  @override
  Future<List<AiProviderConfig>> loadProviders() async => [];
}

class ConnectedStore extends EmptyStore {
  ConnectedStore({this.key = 'fixture-key'});
  final String? key;
  @override
  Future<List<AiProviderConfig>> loadProviders() async => const [
    AiProviderConfig(id: 'bee', name: 'BeeBridge', catalogId: 'beebridge',
      baseUrl: 'https://api.beeaicloud.com/v1', enabled: true,
      authorizedAccountId: 'account', authorizedKeyId: 12,
      models: [AiModelConfig(id: 'model', modelId: 'model', displayName: 'Model')]),
  ];
  @override
  Future<String?> getApiKey(String providerId) async {
    return key;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('completion requires installs and either real application result', () {
    const evidence = {
      'install.codex': true,
      'service.bee': true,
      'apply.codex': true
    };
    const progress = NewUserTasksState(evidence: evidence);
    expect(progress.completed, 1);
    expect(progress.nextStep, 0);
    expect(progress.applied, isFalse);
    expect(
        progress.copyWith(
            evidence: {...evidence, 'install.claude': true}).completed,
        3);
  });
  for (final vendor in ['codex', 'claude']) {
    test('$vendor alone completes application; missing prerequisites do not',
        () {
      final evidence = <String, bool>{
        'install.codex': true,
        'install.claude': true,
        'service.bee': true,
        'apply.$vendor': true,
      };
      final progress = NewUserTasksState(evidence: evidence);
      expect(progress.completed, 3);
      expect(progress.nextStep, 3);
      expect(progress.opened, isFalse);
      expect(progress.copyWith(evidence: {...evidence, 'open.$vendor': true}).completed, 4);
      expect(
          progress
              .copyWith(evidence: {...evidence, 'service.bee': false}).applied,
          isFalse);
      expect(
          progress.copyWith(
              evidence: {...evidence, 'install.claude': false}).applied,
          isFalse);
    });
  }
  test(
      'concurrent evidence persists across restart; incomplete task cannot dismiss',
      () async {
    final container = ProviderContainer();
    final notifier = container.read(newUserTasksProvider.notifier);
    await Future.wait(
        [for (final id in taskEvidenceIds) notifier.record(id, true)]);
    expect(container.read(newUserTasksProvider).value!.completed, 4);
    await notifier.record('apply.claude', false);
    await notifier.record('apply.codex', false);
    await notifier.dismiss();
    expect(container.read(newUserTasksProvider).value!.dismissed, isFalse);
    await notifier.collapse(true);
    container.dispose();
    final restored = ProviderContainer();
    addTearDown(restored.dispose);
    final state = await restored.read(newUserTasksProvider.future);
    expect(state.completed, 2);
    expect(state.collapsed, isTrue);
    expect(state.evidence['apply.claude'], isFalse);
    await restored
        .read(newUserTasksProvider.notifier)
        .record('apply.claude', true);
    await restored.read(newUserTasksProvider.notifier).record('open.claude', true);
    await restored.read(newUserTasksProvider.notifier).dismiss();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(newUserTasksStorageKey), contains('dismissed'));
  });

  test('三步已完成用户保留进度，补上打开桌面端，不沿用旧关闭标记', () async {
    SharedPreferences.setMockInitialValues({newUserTasksStorageKey: [
      'install.codex', 'install.claude', 'service.bee', 'apply.claude', 'dismissed'
    ]});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final state = await container.read(newUserTasksProvider.future);
    expect(state.completed, 3);
    expect(state.nextStep, 3);
    expect(state.dismissed, isFalse);
    await container.read(newUserTasksProvider.notifier).record('open.codex', true);
    expect(container.read(newUserTasksProvider).value!.completed, 3);
    await container.read(newUserTasksProvider.notifier).record('open.claude', true);
    expect(container.read(newUserTasksProvider).value!.completed, 4);
  });

  Future<({ProviderContainer container, GoRouter router})> mount(
      WidgetTester tester,
      {bool firstLaunch = false,
      VoidCallback? onInstall,
      VoidCallback? onClaude,
      ValueChanged<String?>? onSelect,
      VoidCallback? onOther, Widget? chat, ModelServiceStore? store}) async {
    await tester.binding.setSurfaceSize(const Size(1100, 760));
    final container = ProviderContainer(
        overrides: [modelServiceStoreProvider.overrideWithValue(store ?? EmptyStore())]);
    final router = GoRouter(initialLocation: firstLaunch ? RoutePaths.localCodingTools : RoutePaths.chat, routes: [
      ShellRoute(
          builder: (context, state, child) => NewUserTasksLayer(
                  autoStart: firstLaunch,
                  child: Scaffold(
                      body: Row(children: [
                SizedBox(
                    width: 180,
                    child: Column(children: [
                      const SizedBox(height: 60),
                      const SizedBox(height: 40, child: UsageGuideButton()),
                      TaskGuideTarget(
                          id: 'menu.tools',
                          child: TextButton(
                              onPressed: () =>
                                  context.go(RoutePaths.localCodingTools),
                              child: const Text('本地开发工具'))),
                      TextButton(onPressed: onOther, child: const Text('其他操作')),
                    ])),
                Expanded(child: child)
              ]))),
          routes: [
            GoRoute(path: RoutePaths.modelService,
              builder: (context, state) => const TaskGuideTarget(
                id: 'bee.login', child: Text('使用蜂桥账号登录'))),
            GoRoute(
                path: RoutePaths.chat,
                builder: (context, state) => chat ?? const Text('聊天页')),
            GoRoute(
                path: RoutePaths.localCodingTools,
                builder: (context, state) => Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                        padding: const EdgeInsets.all(70),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TaskGuideTarget(
                                  id: 'tool.codex.install',
                                  child: FilledButton(
                                      onPressed: onInstall ??
                                          () => showDialog<void>(
                                              context: context,
                                              builder: (dialogContext) =>
                                                  AlertDialog(
                                                      title:
                                                          const Text('原有安装确认'),
                                                      actions: [
                                                        TextButton(
                                                            onPressed: () =>
                                                                Navigator.of(
                                                                        dialogContext)
                                                                    .pop(),
                                                            child: const Text(
                                                                '取消安装'))
                                                      ])),
                                      child: const Text('安装 Codex'))),
                              const SizedBox(height: 20),
                              TaskGuideTarget(
                                  id: 'tool.claude.install',
                                  child: FilledButton(
                                      onPressed: onClaude ?? () {},
                                      child: const Text('安装 Claude'))),
                              const SizedBox(height: 20),
                              Align(
                                  alignment: Alignment.centerRight,
                                  child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _TestServiceSelector(
                                            onSelect: onSelect),
                                        const SizedBox(height: 30),
                                        _TestServiceSelector(
                                            vendor: 'claude',
                                            onSelect: onSelect),
                                      ])),
                            ])))),
          ]),
    ]);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      router.dispose();
      container.dispose();
      await tester.binding.setSurfaceSize(null);
    });
    return (container: container, router: router);
  }

  for (final hasLocalKey in [true, false]) {
    testWidgets('蜂桥模型与新手任务按本地凭证显示状态（有密钥：$hasLocalKey）', (tester) async {
      final store = ConnectedStore(key: hasLocalKey ? 'fixture-key' : null);
      final setup = await mount(tester, store: store, chat: Consumer(
        builder: (_, ref, __) => ref.watch(modelProvidersProvider).value == null
            ? const SizedBox()
            : ProviderDetailPanel.existing(providerId: 'bee', onMaterialized: (_) {}),
      ));
      expect(setup.container.read(newUserTasksProvider).value!.evidence['service.bee'] == true, hasLocalKey);
      expect(find.text(hasLocalKey ? '管理蜂桥连接' : '重新连接蜂桥'), findsOneWidget);
      if (hasLocalKey) {
        await tester.tap(find.byTooltip('显示密钥'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, 'fixture-key');
      }
    });
  }

  testWidgets('首次进入工具页即开始实际安装引导，完成后可进入模型服务', (tester) async {
    final setup = await mount(tester, firstLaunch: true);
    expect(find.text('检查桌面端安装状态'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '下一步')).onPressed, isNull);
    final progress = setup.container.read(newUserTasksProvider.notifier);
    await progress.record('install.codex', true);
    await progress.record('install.claude', true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(setup.router.routeInformationProvider.value.uri.path, RoutePaths.modelService);
    expect(find.text('2/4'), findsWidgets);
  });

  Future<void> openGuide(WidgetTester tester) async {
    await tester.tap(find.text('新手任务'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('去配置'));
  }

  testWidgets('模型服务页的新手任务默认贴近右下角，缩放后保持边距', (tester) async {
    final setup = await mount(tester);
    setup.router.go(RoutePaths.modelService);
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('floating-new-user-tasks'));
    for (final size in [const Size(1100, 760), const Size(900, 620)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpAndSettle();
      final rect = tester.getRect(card);
      expect(rect.right, closeTo(size.width - 12, .01));
      expect(rect.bottom, closeTo(size.height - 12, .01));
    }
  });

  testWidgets('任务入口可拖动，默认避开聊天输入和工具按钮，缩窗后仍可展开',
      (tester) async {
    var actions = 0;
    await mount(tester, chat: Align(
      alignment: Alignment.bottomRight,
      child: Row(children: [
        IconButton(icon: const Icon(Icons.attach_file), onPressed: () => actions++),
        const Expanded(child: TextField()),
        IconButton(icon: const Icon(Icons.send), onPressed: () => actions++),
      ]),
    ));
    final card = find.byKey(const ValueKey('floating-new-user-tasks'));
    final initial = tester.getRect(card);
    expect(initial.width, lessThan(160));
    expect(initial.right, closeTo(1100 - 12, .01));
    expect(initial.bottom, lessThan(tester.getRect(find.byIcon(Icons.send)).top));
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '输入测试');
    await tester.tap(find.byIcon(Icons.attach_file));
    await tester.tap(find.byIcon(Icons.send));
    expect(actions, 2);
    final mouse = await tester.startGesture(tester.getCenter(card), kind: PointerDeviceKind.mouse);
    await mouse.moveBy(const Offset(-340, -180));
    await mouse.up();
    await tester.pumpAndSettle();
    final moved = tester.getRect(card);
    expect(moved.left, lessThan(initial.left - 250));
    expect(moved.top, lessThan(initial.top - 100));
    expect(find.text('去配置'), findsNothing);
    await tester.binding.setSurfaceSize(const Size(900, 620));
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    final panel = tester.getRect(card);
    expect(panel.right, lessThanOrEqualTo(900));
    expect(panel.bottom, lessThanOrEqualTo(620));
    expect(find.text('去配置'), findsOneWidget);
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(tester.getSize(card).width, lessThan(160));
  });

  for (final completed in [false, true]) {
    testWidgets('使用引导可重看四步，保留记录，已完成=$completed', (tester) async {
      if (completed) { SharedPreferences.setMockInitialValues({newUserTasksStorageKey: [
        ...taskEvidenceIds, 'dismissed',
      ]}); }
      final setup = await mount(tester);
      final before = setup.container.read(newUserTasksProvider).value!;
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(newUserTasksStorageKey);
      await tester.tap(find.byKey(const ValueKey('usage-guide-button')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('认识本地开发工具'), findsOneWidget);
      expect(find.text('使用引导 1/4'), findsOneWidget);
      expect(setup.router.routeInformationProvider.value.uri.path, RoutePaths.localCodingTools);
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('配置模型服务'), findsOneWidget);
      expect(setup.router.routeInformationProvider.value.uri.path, RoutePaths.modelService);
      await tester.tap(find.text('上一步'));
      await tester.pumpAndSettle();
      expect(find.text('认识本地开发工具'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.text('下一步'));
        await tester.pumpAndSettle();
      }
      expect(find.text('打开桌面端'), findsOneWidget);
      expect(find.text('使用引导 4/4'), findsOneWidget);
      expect(find.text('下一步'), findsNothing);
      await tester.tap(find.text('退出引导'));
      await tester.pumpAndSettle();
      expect(find.text('使用引导 4/4'), findsNothing);
      expect(setup.container.read(newUserTasksProvider).value!.evidence, before.evidence);
      expect(setup.container.read(newUserTasksProvider).value!.dismissed, before.dismissed);
      expect(prefs.getStringList(newUserTasksStorageKey), saved);
      await tester.tap(find.byKey(const ValueKey('usage-guide-button')));
      await tester.pumpAndSettle();
      expect(find.text('认识本地开发工具'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('使用引导 1/4'), findsNothing);
    });
  }

  testWidgets(
      'spotlight passes target clicks, blocks other actions and yields to existing dialog',
      (tester) async {
    var others = 0;
    final setup = await mount(tester, onOther: () => others++);
    expect(find.text('新手任务'), findsOneWidget);
    await openGuide(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('退出引导'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(900, 620));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('其他操作'), warnIfMissed: false);
    expect(others, 0);
    await tester.tap(find.text('本地开发工具'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(setup.router.routeInformationProvider.value.uri.path,
        RoutePaths.localCodingTools);
    await tester.tap(find.text('安装 Codex'));
    await tester.pumpAndSettle();
    expect(find.text('原有安装确认'), findsOneWidget);
    await tester.tap(find.text('取消安装'));
    await tester.pumpAndSettle();
    expect(setup.container.read(newUserTasksProvider).value!.completed, 0);
    await tester.tap(find.byTooltip('退出引导'));
    await tester.pumpAndSettle();
    expect(find.text('新手任务'), findsOneWidget);
  });

  testWidgets(
      'exit and collapse preserve progress and resume first unfinished task',
      (tester) async {
    final setup = await mount(tester);
    await setup.container
        .read(newUserTasksProvider.notifier)
        .record('install.codex', true);
    await tester.pumpAndSettle();
    await openGuide(tester);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('退出引导'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新手任务'));
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('进度自动保存，可随时收起'), findsNothing);
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('新手任务'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byTooltip('收起新手任务'), findsNothing);
    expect(setup.container.read(newUserTasksProvider).value!.evidence['install.codex'], isTrue);

  });
  testWidgets('both installation targets remain clickable under the spotlight',
      (tester) async {
    var claudeClicks = 0;
    final setup = await mount(tester, onClaude: () => claudeClicks++);
    setup.router.go(RoutePaths.localCodingTools);
    await tester.pumpAndSettle();
    await openGuide(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('待检测'), findsNWidgets(2));
    final progress = setup.container.read(newUserTasksProvider.notifier);
    await progress.record('install.codex', true);
    await progress.record('install.claude', false);
    await tester.pumpAndSettle();
    expect(find.text('已安装'), findsOneWidget);
    expect(find.text('待安装'), findsOneWidget);
    await tester.tap(find.text('安装 Claude'));
    await tester.pumpAndSettle();
    expect(claudeClicks, 1);
    expect(setup.container.read(newUserTasksProvider).value!.completed, 0);
  });

  for (final vendor in ['codex', 'claude']) {
    testWidgets(
        '$vendor popup is reachable and one successful application completes tasks',
        (tester) async {
      String? selected;
      final setup = await mount(tester, onSelect: (value) => selected = value);
      for (final id in ['install.codex', 'install.claude', 'service.bee']) {
        await setup.container
            .read(newUserTasksProvider.notifier)
            .record(id, true);
      }
      setup.router.go(RoutePaths.localCodingTools);
      await tester.pumpAndSettle();
      await openGuide(tester);
      await tester.pump(const Duration(milliseconds: 400));
      await tester
          .tap(find.text('${vendor == 'codex' ? 'Codex' : 'Claude'} 官方账号'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('选择蜂桥模型服务'), findsOneWidget);
      expect(find.text('蜂桥 BeeBridge'), findsOneWidget);
      expect(find.text('新手任务'), findsNothing);
      // Real menu barrier still closes on an outside click.
      await tester.tapAt(const Offset(850, 450));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('蜂桥 BeeBridge'), findsNothing);
      await tester
          .tap(find.text('${vendor == 'codex' ? 'Codex' : 'Claude'} 官方账号'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('蜂桥 BeeBridge'));
      await tester.pumpAndSettle();
      expect(selected, 'bee');
      expect(find.text('选择蜂桥模型服务'), findsNothing);
      expect(setup.container.read(newUserTasksProvider).value!.completed, 2);
      // Selecting a provider alone is insufficient; only the verified apply signal counts.
      await setup.container
          .read(newUserTasksProvider.notifier)
          .record('apply.$vendor', true);
      await tester.pumpAndSettle();
      expect(setup.container.read(newUserTasksProvider).value!.completed, 3);
      expect(find.text('新手任务已完成'), findsNothing);
      expect(find.text('打开桌面端'), findsOneWidget);
      expect(find.text('4/4'), findsOneWidget);
      // Opening the other tool does not finish this task.
      await setup.container.read(newUserTasksProvider.notifier)
          .record('open.${vendor == 'codex' ? 'claude' : 'codex'}', true);
      expect(setup.container.read(newUserTasksProvider).value!.completed, 3);
      await setup.container.read(newUserTasksProvider.notifier).record('open.$vendor', true);
      await tester.pumpAndSettle();
      expect(setup.container.read(newUserTasksProvider).value!.completed, 4);
      expect(find.text('新手任务已完成'), findsOneWidget);
      expect(find.text('开始使用'), findsNothing);
      expect(find.text('完成任务'), findsNothing);
      expect(find.text('退出引导'), findsNothing);
      expect(setup.container.read(newUserTasksProvider).value!.dismissed, isTrue);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('新手任务已完成'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(newUserTasksStorageKey), contains('dismissed'));
      setup.router.go(RoutePaths.chat);
      await tester.pumpAndSettle();
      setup.router.go(RoutePaths.localCodingTools);
      await tester.pumpAndSettle();
      expect(find.text('新手任务已完成'), findsNothing);
      expect(find.text('新手任务'), findsNothing);
    });
  }
}

class _TestServiceSelector extends StatelessWidget {
  const _TestServiceSelector({this.onSelect, this.vendor = 'codex'});
  final String vendor;
  final ValueChanged<String?>? onSelect;
  @override
  Widget build(BuildContext context) {
    final scope = TaskGuideScope.maybeOf(context);
    return SizedBox(
        width: 180,
        child: TaskGuideTarget(
            id: 'tool.$vendor.service',
            child: UiSelect<String>(
              value: 'official',
              options: [
                UiSelectOption(
                    value: 'official',
                    label: '${vendor == 'codex' ? 'Codex' : 'Claude'} 官方账号'),
                UiSelectOption(value: 'bee', label: '蜂桥 BeeBridge'),
              ],
              menuWrapper: (child) => TaskGuideTarget(
                  id: 'tool.$vendor.service.menu', scope: scope, child: child),
              optionWrapper: (value, child) => value == 'bee'
                  ? TaskGuideTarget(
                      id: 'tool.$vendor.service.bee',
                      scope: scope,
                      child: child)
                  : child,
              onChanged: (value) => onSelect?.call(value),
            )));
  }
}
