import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:readyagent_client/pages/local_workspace/local_workspace_controller.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexwork/community_workspace_app.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:readyagent_client/config/app_config.dart';
import 'package:readyagent_client/network/network.dart';
import 'package:readyagent_client/pages/local_workspace/local_workspace_page.dart';
import 'package:readyagent_client/pages/local_workspace/services/local_workspace_store.dart';
import 'package:readyagent_client/services/session_service.dart';
import 'package:readyagent_core/network/request_interceptor.dart';

class _SupportFolder extends PathProviderPlatform {
  _SupportFolder(this.directory);
  final Directory directory;

  @override
  Future<String> getApplicationSupportPath() async => directory.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('only a fresh profile opens the guide, once', () async {
    final original = PathProviderPlatform.instance;
    final directory = await Directory.systemTemp.createTemp('readyagent-launch-');
    PathProviderPlatform.instance = _SupportFolder(directory);
    addTearDown(() async {
      PathProviderPlatform.instance = original;
      await directory.delete(recursive: true);
    });
    SharedPreferences.setMockInitialValues({});
    expect(await claimFirstWorkspaceLaunch(), isTrue);
    expect(await claimFirstWorkspaceLaunch(), isFalse);

    SharedPreferences.setMockInitialValues({'community_server_address_v1': 'old'});
    expect(await claimFirstWorkspaceLaunch(), isFalse);

    SharedPreferences.setMockInitialValues({});
    await File(await LocalWorkspaceStore.databasePath()).create();
    expect(await claimFirstWorkspaceLaunch(), isFalse);
  });

  testWidgets(
      'remembered team server opens the local workspace and retains employees',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'community_server_address_v1':
          'https://remembered.example/api/agent-bus/v1',
      AppConfig.storageTokenKey: 'old-token',
      AppConfig.storageRefreshTokenKey: 'old-refresh',
      'model_service.providers.v1.community-local': '[]',
    });
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final support = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('server-workspace-test-')))!;
    final messenger = tester.binding.defaultBinaryMessenger;
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    const windowChannel = MethodChannel('window_manager');
    const screenChannel =
        MethodChannel('dev.leanflutter.plugins/screen_retriever');
    const secureChannel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    messenger.setMockMethodCallHandler(pathChannel, (_) async => support.path);
    messenger.setMockMethodCallHandler(windowChannel, (call) async {
      if (call.method == 'getBounds') {
        return {'x': 0.0, 'y': 0.0, 'width': 1080.0, 'height': 820.0};
      }
      if (call.method == 'getSize') return {'width': 1080.0, 'height': 820.0};
      if (call.method == 'getPosition') return {'x': 0.0, 'y': 0.0};
      return null;
    });
    messenger.setMockMethodCallHandler(
        screenChannel,
        (_) async => {
              'id': 'test-display',
              'size': {'width': 1440.0, 'height': 900.0},
              'visiblePosition': {'dx': 0.0, 'dy': 0.0},
              'visibleSize': {'width': 1440.0, 'height': 900.0},
            });
    messenger.setMockMethodCallHandler(secureChannel, (_) async => null);
    final rtcChannels = [
      const MethodChannel('easyo/rtc/incoming_panel/events'),
      const MethodChannel('easyo/rtc/meeting/events'),
      const MethodChannel('easyo/rtc/incoming_panel'),
      const MethodChannel('easyo/rtc/meeting'),
    ];
    for (final channel in rtcChannels) {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
    }
    debugRealtimeLogoutOverride = () async {};
    addTearDown(() async {
      messenger.setMockMethodCallHandler(pathChannel, null);
      messenger.setMockMethodCallHandler(windowChannel, null);
      messenger.setMockMethodCallHandler(screenChannel, null);
      messenger.setMockMethodCallHandler(secureChannel, null);
      for (final channel in rtcChannels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
      databaseFactory = null;
      debugRealtimeLogoutOverride = null;
      AppConfig.serverApiUrl = null;
      AppConfig.connectionChanging = false;
      Request.resetForConnection();
      RequestInterceptor.clearTokenCache();
      await support.delete(recursive: true);
      await tester.binding.setSurfaceSize(null);
    });
    final store = (await tester.runAsync(() => LocalWorkspaceStore.open(
          factory: databaseFactoryFfi,
          path: '${support.path}/community_workspace_v1.db',
        )))!;
    await tester.runAsync(() => store.db.insert('employees', {
          'id': 'local-employee',
          'name': '保留的本地员工',
          'prompt': 'local-only',
          'provider_id': '',
          'model_id': '',
          'skills': '[]',
          'created': 1,
        }));
    await tester.binding.setSurfaceSize(const Size(1080, 820));
    final controller = LocalWorkspaceController(store);
    await tester.runAsync(controller.refresh);
    await tester.pumpWidget(ProviderScope(
      overrides: [localWorkspaceProvider.overrideWith((_) async => controller)],
      child: const CommunityWorkspaceApp(),
    ));
    Future<void> settle() async {
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
      }
    }

    await settle();
    expect(find.text('连接服务器'), findsNothing);
    expect(find.text('接入指南'), findsNothing);
    expect(find.byType(LocalWorkspacePage), findsOneWidget);
    final employees = await tester.runAsync(() => store.db.query('employees'));
    expect(employees!.any((row) => row['name'] == '保留的本地员工'), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    controller.dispose();
    await tester.runAsync(() => store.db.close());
    await tester.pump();
  });
}
