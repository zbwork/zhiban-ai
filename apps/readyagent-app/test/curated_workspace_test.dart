import 'package:readyagent_client/pages/local_workspace/employee_engine_select.dart';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:readyagent_client/pages/digital_employee/widgets/agent_card.dart';
import 'package:readyagent_client/pages/local_workspace/local_workspace_controller.dart';
import 'package:readyagent_client/pages/local_workspace/local_workspace_page.dart';
import 'package:readyagent_client/pages/local_workspace/services/builtin_employee.dart';
import 'package:readyagent_client/pages/local_workspace/services/community_employee_catalog.dart';
import 'package:readyagent_client/pages/local_workspace/services/community_skill_catalog.dart';
import 'package:readyagent_client/pages/local_workspace/services/community_skill_installer.dart';
import 'package:readyagent_client/pages/local_workspace/services/local_workspace_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('official Xiaozhi refresh preserves user preferences and chat history', () async {
    final store = await LocalWorkspaceStore.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(store.db.close);
    await store.ensureBuiltinEmployee();
    final before = (await store.employees()).single;
    await store.saveEmployee({...before, 'provider_id': 'chosen', 'model_id': 'model',
      'metadata': jsonEncode({...jsonDecode(before['metadata'] as String), 'workspace': '/keep', 'permission_mode': 'ask'})});
    await store.addMessage(BuiltinEmployee.id, 'user', 'history');
    await store.saveEmployee({...BuiltinEmployee.row(), 'id': 'custom', 'name': '我的员工'});
    await store.syncBuiltinProfile({...BuiltinEmployee.catalogItem,
      'intro': '来自仓库的简介', 'system_prompt': '来自仓库的人设',
      'avatar_url': 'https://lightarrives.github.io/agents/assets/agents/avatar.png'});
    await store.ensureBuiltinEmployee();
    final row = (await store.employees()).firstWhere((row) => row['id'] == BuiltinEmployee.id);
    expect(row['provider_id'], 'chosen');
    expect(row['model_id'], 'model');
    expect(row['prompt'], '来自仓库的人设');
    final metadata = jsonDecode(row['metadata'] as String);
    expect(metadata['workspace'], '/keep');
    expect(metadata['permission_mode'], 'ask');
    expect(metadata['avatar_url'], contains('https://'));
    expect(metadata['description'], '来自仓库的简介');
    expect((await store.messages(BuiltinEmployee.id)).single['content'], 'history');
    expect((await store.employees()).length, 2);
  });

  test('repository catalogs reject old releases and use the last valid cache offline', () async {
    SharedPreferences.setMockInitialValues({});
    final dio = Dio(BaseOptions(baseUrl: 'https://catalog.example/'));
    var revision = 2;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      handler.resolve(Response(requestOptions: options, data: {
        'format_version': 1, 'collection_version': revision, 'success': true,
        'data': options.path.endsWith('employees.json')
            ? {'total': 1, 'items': [{...BuiltinEmployee.catalogItem, 'avatar_url': '', 'intro': '仓库资料'}]}
            : {'total': 1, 'categories': [], 'items': [{'code': 'remote', 'skill_uuid': 'remote', 'name': '来自仓库'}]},
      }));
    }));
    final employees = CommunityEmployeeCatalog(dio: dio, offlineFallback: true);
    final skills = CommunitySkillCatalog(dio: dio, offlineFallback: true);
    expect((await employees.fetch()).single['intro'], '仓库资料');
    expect((await skills.fetch())['items'].single['name'], '来自仓库');
    revision = 1;
    await expectLater(CommunitySkillCatalog(dio: dio).fetch(), throwsFormatException);
    await expectLater(CommunityEmployeeCatalog(dio: dio).fetch(), throwsFormatException);
    expect((await employees.fetch()).single['intro'], '仓库资料');
    expect((await skills.fetch())['items'].single['name'], '来自仓库');
  });

  test('published and cached catalogs use bundled icons only for identical artwork', () async {
    SharedPreferences.setMockInitialValues({});
    const base = 'https://catalog.example/skills/';
    const digest = 'a55f3c4330fbe4a1c37e436fc528bc5d23be728b6990c6dd7ef7e2a37c0c3939';
    final urls = [
      'assets/skills/$digest/skill-baoyu-slide-deck.png',
      'assets/skills/${'0' * 64}/skill-baoyu-slide-deck.png',
      'assets/skills/$digest/skill-new.png',
    ];
    final dio = Dio(BaseOptions(baseUrl: base));
    var online = true;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (!online) return handler.reject(DioException(requestOptions: options));
      handler.resolve(Response(requestOptions: options, data: {
        'format_version': 1, 'collection_version': 2, 'success': true,
        'data': {'total': urls.length, 'categories': [], 'items': [
          for (var i = 0; i < urls.length; i++)
            {'code': 's$i', 'skill_uuid': 's$i', 'name': 's$i', 'icon_url': urls[i]},
        ]},
      }));
    }));
    final client = CommunitySkillCatalog(dio: dio, offlineFallback: true);
    for (final connected in [true, false]) {
      online = connected;
      final items = (await client.fetch())['items'] as List;
      expect(items.map((item) => item['icon_url']), [
        'asset://assets/images/skill-baoyu-slide-deck.png', '$base${urls[1]}', '$base${urls[2]}',
      ]);
    }
  });

  test('an offline cached skill uses the version and digest of its available bundle', () async {
    SharedPreferences.setMockInitialValues({});
    final dio = Dio(BaseOptions(baseUrl: 'https://catalog.example/skills/'));
    var offline = false;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (offline) return handler.reject(DioException(requestOptions: options));
      handler.resolve(Response(requestOptions: options, data: {
        'format_version': 1, 'collection_version': 2, 'success': true,
        'data': {'total': 1, 'categories': [], 'items': [{
          'code': 'dashi-ppt', 'skill_uuid': 'curated-dashi-ppt', 'name': 'dashi-ppt',
          'latest_version': 'cached-version', 'bundle_url': 'packages/missing.zip',
          'bundle_sha256': '0' * 64,
        }]},
      }));
    }));
    final client = CommunitySkillCatalog(dio: dio, offlineFallback: true);
    expect((await client.fetch())['items'].single['latest_version'], 'cached-version');
    offline = true;
    final item = (await client.fetch())['items'].single;
    final archive = await client.downloadBundle(item['skill_uuid']);
    final parsed = parseCommunitySkillBundle({
      'bytes': archive.bytes, 'sha256': archive.sha256,
      'code': item['code'] as String, 'version': item['latest_version'] as String,
    });
    expect((parsed['files'] as Map).containsKey('SKILL.md'), isTrue);
  });

  test('Xiaozhi seed is idempotent and preserves conversations and settings', () async {
    final dir = await Directory.systemTemp.createTemp('xiaozhi-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/db';
    var store = await LocalWorkspaceStore.open(factory: databaseFactoryFfi, path: path);
    await store.ensureBuiltinEmployee();
    final row = (await store.employees()).single;
    expect(row['name'], '小知');
    expect(jsonDecode(row['metadata'] as String)['local_engine'], 'codex');
    expect(jsonDecode(row['metadata'] as String)['avatar_url'], BuiltinEmployee.avatarUrl);
    await store.saveEmployee({...row, 'provider_id': 'chosen'});
    // Simulate a legacy database, before the built-in profile became read-only.
    final legacyMetadata = jsonDecode(row['metadata'] as String) as Map<String, dynamic>;
    legacyMetadata.remove('avatar_url');
    legacyMetadata['workspace'] = '/tmp/retained';
    await store.db.update('employees', {'skills': '["retained"]', 'metadata': jsonEncode(legacyMetadata)}, where: 'id = ?', whereArgs: [BuiltinEmployee.id]);
    await store.addMessage(BuiltinEmployee.id, 'user', '保留对话');
    await store.saveEmployee({...BuiltinEmployee.row(), 'id': 'custom', 'name': '自建助手'});
    await store.db.close();
    store = await LocalWorkspaceStore.open(factory: databaseFactoryFfi, path: path);
    await store.ensureBuiltinEmployee();
    await store.ensureBuiltinEmployee();
    expect((await store.employees()).length, 2);
    final saved = (await store.employees()).firstWhere((e) => e['id'] == BuiltinEmployee.id);
    expect(saved['provider_id'], 'chosen');
    expect(jsonDecode(saved['metadata'] as String)['avatar_url'], BuiltinEmployee.avatarUrl);
    expect(jsonDecode(saved['metadata'] as String)['workspace'], '/tmp/retained');
    expect(saved['skills'], '["retained"]');
    expect((await store.messages(BuiltinEmployee.id)).single['content'], '保留对话');
    final c = LocalWorkspaceController(store);
    await expectLater(c.deleteEmployee(BuiltinEmployee.id), throwsStateError);
    c.dispose();
    await store.db.close();
    expect((await CommunityEmployeeCatalog.bundled().fetch()).single['name'], '小知');
  });

  test('built-in profile is immutable while chat preferences and custom employees remain editable', () async {
    final store = await LocalWorkspaceStore.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(store.db.close);
    await store.ensureBuiltinEmployee();
    final row = (await store.employees()).single;
    final metadata = jsonDecode(row['metadata'] as String) as Map<String, dynamic>;
    for (final change in <Map<String, Object?>>[
      {'name': '改名'}, {'prompt': '改人设'}, {'skills': '["s"]'},
      for (final field in ['avatar_url', 'welcome_msg', 'description', 'local_engine', 'builtin'])
        {'metadata': jsonEncode({...metadata, field: 'changed'})},
    ]) {
      await expectLater(store.saveEmployee({...row, ...change}), throwsStateError);
    }
    await expectLater(store.deleteEmployee(BuiltinEmployee.id), throwsStateError);
    final controller = LocalWorkspaceController(store);
    addTearDown(controller.dispose);
    await controller.saveEmployee({...row, 'provider_id': 'p', 'model_id': 'm',
      'metadata': jsonEncode({...metadata, 'workspace': '/tmp/work'})});
    await controller.setPermission(controller.employees.single, 'ask');
    final saved = (await store.employees()).single;
    expect(saved['name'], '小知'); expect(saved['prompt'], BuiltinEmployee.prompt);
    expect(saved['model_id'], 'm');
    expect(jsonDecode(saved['metadata'] as String)['workspace'], '/tmp/work');
    expect(controller.permissionMode(saved), 'ask');
    await controller.saveEmployee({...row, 'id': 'custom', 'name': '自建'});
    await controller.saveEmployee({...row, 'id': 'custom', 'name': '已修改'});
    expect(controller.employees.firstWhere((e) => e['id'] == 'custom')['name'], '已修改');
  });

  test('six complete bundles install offline and reject tampered files', () async {
    final dir = await Directory.systemTemp.createTemp('curated-skills-');
    addTearDown(() => dir.delete(recursive: true));
    final store = await LocalWorkspaceStore.open(factory: databaseFactoryFfi, path: '${dir.path}/db');
    final c = LocalWorkspaceController(store);
    addTearDown(() async { c.dispose(); await store.db.close(); });
    await store.cacheSkillCatalog({'items': [], 'categories': [], 'total': 0}, [
      {'id': 'old-skill', 'name': '旧技能', 'description': '', 'prompt': 'existing', 'executable': 1}
    ]);
    final client = CommunitySkillCatalog.bundled();
    await c.syncSkillCatalog(client: client);
    expect(c.catalogError, isNull);
    expect(c.marketSkillIds.length, 6);
    expect(c.marketSkillIds, isNot(contains('old-skill')));
    final catalog = await client.fetch();
    final installer = CommunitySkillInstaller(store, client: client, root: '${dir.path}/packages');
    for (final raw in catalog['items'] as List) {
      final item = Map<String, dynamic>.from(raw as Map);
      expect(item['name'], item['code']);
      expect(item['scenarios'], isNotEmpty);
      expect(item['tags'], isNotEmpty);
      final id = 'server-${item['skill_uuid']}';
      await installer.install(id, item);
      final meta = (await store.installedSkill(id))!;
      final files = await CommunitySkillInstaller.verifiedFiles(meta);
      expect(files, contains('SKILL.md'));
      expect(files, contains('READYAGENT_INTEGRATION.md'));
      expect(files.keys.any((p) => p.startsWith('scripts/')), isTrue);
      expect(files.keys.any((p) => p.contains('node_modules/') || p.endsWith('.env')), isFalse);
      if (item['code'] == 'gorden-ppt-skill') {
        expect(files.keys.any((p) => p.startsWith('templates/')), isFalse);
        expect(files, contains('NOTICE.md'));
      }
      if (item['code'] == 'ppt-master') {
        expect(files.length, greaterThan(2000));
        expect(files, contains('scripts/attribution_guard.py'));
      }
      if (item['code'] == 'baoyu-slide-deck') {
        expect(files, contains('dependencies/baoyu-image-gen/SKILL.md'));
      }
    }
    final meta = (await store.installedSkill(c.marketSkillIds.first))!;
    await File('${meta['root']}/SKILL.md').writeAsString('tampered');
    await expectLater(CommunitySkillInstaller.verifiedFiles(meta), throwsStateError);
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('local employee gallery filters all platform and personal without old catalog', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = (await tester.runAsync(() => LocalWorkspaceStore.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath)))!;
    final c = LocalWorkspaceController(store);
    await tester.runAsync(() async {
      await store.ensureBuiltinEmployee();
      await store.saveEmployee({...BuiltinEmployee.row(), 'id': 'custom', 'name': '自建助手'});
      await store.saveEmployee({...BuiltinEmployee.row(), 'id': 'old', 'name': '旧目录员工', 'metadata': '{"source_template_uuid":"old"}'});
      await c.refresh();
    });
    await tester.pumpWidget(ProviderScope(overrides: [
      employeeEngineCheckProvider.overrideWithValue((_) async => null),
      localWorkspaceProvider.overrideWith((ref) async => c),
    ], child: const MaterialApp(home: Scaffold(body: LocalWorkspacePage(section: '/digital-employee')))));
    await tester.pumpAndSettle();
    expect(find.text('小知'), findsOneWidget);
    final grid = find.ancestor(of: find.text('定制数字员工'), matching: find.byType(Wrap)).first;
    final slots = tester.widget<Wrap>(grid).children;
    expect(find.descendant(of: find.byWidget(slots[0]), matching: find.text('小知')), findsOneWidget);
    expect(find.descendant(of: find.byWidget(slots[1]), matching: find.text('定制数字员工')), findsOneWidget);
    expect(find.descendant(of: find.byWidget(slots[2]), matching: find.text('自建助手')), findsOneWidget);
    expect(find.text('新建数字员工'), findsOneWidget);
    await tester.tap(find.text('联系商务'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('ReadyAgent 官方社群二维码'), findsOneWidget);
    Navigator.of(tester.element(find.text('微信扫码加入 ReadyAgent 官方社群，咨询数字员工定制。'))).pop();
    await tester.pumpAndSettle();
    final cards = tester.widgetList<AgentCard>(find.byType(AgentCard));
    expect(cards.firstWhere((c) => c.agent.agentId == BuiltinEmployee.id).canEdit, isFalse);
    expect(cards.firstWhere((c) => c.agent.agentId == 'custom').canEdit, isTrue);
    cards.firstWhere((c) => c.agent.agentId == BuiltinEmployee.id).onTap();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('builtin-engine-select')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Claude Code').last);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    final builtin = c.employees.firstWhere((e) => e['id'] == BuiltinEmployee.id);
    expect(jsonDecode(builtin['metadata'] as String)['local_engine'], 'claude');
    Navigator.of(tester.element(find.text('数字员工详情'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('自建助手'), findsOneWidget);
    expect(find.text('旧目录员工'), findsNothing);
    expect(find.byType(AgentCard), findsNWidgets(2));
    for (final label in ['全部', '平台', '我的']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('官方'), findsNothing);
    expect(find.text('组织'), findsNothing);
    await tester.tap(find.text('平台'));
    await tester.pumpAndSettle();
    expect(find.text('小知'), findsOneWidget);
    expect(find.text('自建助手'), findsNothing);
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('定制数字员工'), findsNothing);
    expect(find.text('小知'), findsNothing);
    expect(find.text('自建助手'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '自建助手');
    await tester.pumpAndSettle();
    expect(find.byType(AgentCard), findsOneWidget);
    expect(tester.widget<AgentCard>(find.byType(AgentCard)).agent.agentId, 'custom');
    await tester.tap(find.text('平台'));
    await tester.pumpAndSettle();
    expect(find.byType(AgentCard), findsNothing);
    expect(find.text('暂无匹配的数字员工'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '定制');
    await tester.pumpAndSettle();
    expect(find.text('定制数字员工'), findsOneWidget);
    expect(find.text('暂无匹配的数字员工'), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.byType(AgentCard), findsNWidgets(2));
    expect(find.text('新建数字员工'), findsOneWidget);
    expect(c.employeeCatalogAttempted, isFalse);
    expect(c.availableEmployees.map((e) => e['id']), isNot(contains('old')));
    expect(c.employees.map((e) => e['id']), contains('old'));
    expect(find.text('添加更多'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await tester.runAsync(() => store.db.close());
  });
}
