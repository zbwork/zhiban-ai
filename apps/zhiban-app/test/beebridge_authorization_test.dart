import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhiban_client/pages/model_service/models/ai_model_config.dart';
import 'package:zhiban_client/pages/model_service/models/ai_provider_config.dart';
import 'package:zhiban_client/pages/model_service/models/ai_endpoint_type.dart';
import 'package:zhiban_client/pages/model_service/models/catalog_entry.dart';
import 'package:zhiban_client/pages/model_service/services/beebridge_authorization.dart';
import 'package:zhiban_client/pages/model_service/services/model_catalog_loader.dart';
import 'package:zhiban_client/pages/model_service/services/model_service_store.dart';
import 'package:zhiban_client/pages/model_service/providers/model_service_providers.dart';
import 'package:zhiban_client/pages/model_service/widgets/beebridge_account_card.dart';

const result = BeeBridgeAuthorizationResult(
    accountId: 'account-fixture',
    accountName: '测试账号',
    apiKey: 'inference-fixture',
    models: [
      AiModelConfig(
          id: 'remote', modelId: 'test-model', displayName: 'Test model'),
    ]);

class Attempt implements BeeBridgeAuthorizationAttempt {
  final completer = Completer<BeeBridgeAuthorizationResult>();
  bool cancelled = false;
  @override
  Uri get authorizationUri => Uri.parse('https://bee.example/authorize');
  @override
  Future<BeeBridgeAuthorizationResult> get result => completer.future;
  @override
  void cancel() {
    cancelled = true;
  }
}

class Auth implements BeeBridgeAuthorization {
  final Attempt attempt;
  Auth(this.attempt);
  int begins = 0;
  @override
  Future<BeeBridgeAuthorizationAttempt> begin() async {
    begins++;
    return attempt;
  }
}

class Store extends ModelServiceStore {
  List<AiProviderConfig> providers = [
    const AiProviderConfig(
        id: 'bee',
        name: '蜂桥',
        catalogId: 'beebridge',
        baseUrl: 'https://old.example',
        customHeaders: {
          'X-Old': 'old'
        },
        models: [
          AiModelConfig(id: 'old', modelId: 'old-model', displayName: 'Old')
        ])
  ];
  final keys = <String, String>{'bee': 'old-key-fixture'};
  bool failSave = false;
  @override
  Future<List<AiProviderConfig>> loadProviders() async => providers;
  @override
  Future<void> saveProviders(List<AiProviderConfig> next) async {
    if (failSave) throw StateError('fixture failure');
    providers = next;
  }

  @override
  Future<String?> getApiKey(String id) async => keys[id];
  @override
  Future<void> setApiKey(String id, String key) async {
    keys[id] = key;
  }

  @override
  Future<void> deleteApiKey(String id) async {
    keys.remove(id);
  }
}

Future<void> pumpDialog(WidgetTester tester, BeeBridgeAuthorization auth,
    Future<void> Function(BeeBridgeAuthorizationResult) save,
    {Future<bool> Function(Uri)? open, bool preview = false}) async {
  await tester.pumpWidget(MaterialApp(
      home: Builder(
          builder: (context) => Scaffold(
              body: TextButton(
                  onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => BeeBridgeAuthorizationDialog(
                          authorization: auth,
                          preview: preview,
                          openBrowser: open ?? (_) async => true,
                          onAuthorized: save)),
                  child: const Text('open'))))));
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('unavailable auth exposes manual setup and never claims success',
      (tester) async {
    var saves = 0;
    await pumpDialog(tester, const UnavailableBeeBridgeAuthorization(),
        (_) async {
      saves++;
    });
    expect(find.text('蜂桥账号登录暂未开放'), findsOneWidget);
    expect(find.text('使用 API Key 配置'), findsOneWidget);
    expect(saves, 0);
  });
  testWidgets('preview rehearses consent and sync without auth or persistence',
      (tester) async {
    final auth = Auth(Attempt());
    var saves = 0;
    var launches = 0;
    await pumpDialog(
        tester,
        auth,
        (_) async {
          saves++;
        },
        preview: true,
        open: (_) async {
          launches++;
          return true;
        });
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('模拟同意授权'), findsOneWidget);
    expect(find.textContaining('交互演示'), findsOneWidget);
    await tester.tap(find.text('模拟同意授权'));
    await tester.pump();
    expect(find.text('正在确认授权'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('正在同步配置'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('授权演示完成'), findsOneWidget);
    expect(find.text('蜂桥账号已连接'), findsNothing);
    expect(auth.begins, 0);
    expect(saves, 0);
    expect(launches, 0);
  });
  testWidgets('preview cancellation discards pending animation',
      (tester) async {
    final auth = Auth(Attempt());
    var saves = 0;
    await pumpDialog(tester, auth, (_) async {
      saves++;
    }, preview: true);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('模拟同意授权'));
    await tester.pump();
    await tester.tap(find.text('取消授权'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('授权演示完成'), findsNothing);
    expect(auth.begins, 0);
    expect(saves, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets('login entry only shows notice without starting authorization',
      (tester) async {
    var saves = 0;
    final auth = Auth(Attempt());
    await tester.pumpWidget(ProviderScope(
        overrides: [
          beeBridgeAuthorizationProvider.overrideWithValue(auth),
          beeBridgeBrowserLauncherProvider.overrideWithValue(
              (_) async => throw StateError('must not launch')),
        ],
        child: MaterialApp(
            home: Scaffold(
                body: BeeBridgeAccountCard(
          onAuthorized: (_) async {
            saves++;
          },
          onManualConfiguration: () {},
        )))));
    await tester.tap(find.text('使用蜂桥账号登录'));
    await tester.pumpAndSettle();
    expect(find.text('暂未开放'), findsOneWidget);
    expect(find.text('模拟同意授权'), findsNothing);
    expect(auth.begins, 0);
    expect(saves, 0);
    await tester.tap(find.text('我知道了'));
    await tester.pumpAndSettle();
    expect(find.text('暂未开放'), findsNothing);
  });
  testWidgets('cancel discards a late authorization result', (tester) async {
    final attempt = Attempt();
    var saves = 0;
    await pumpDialog(tester, Auth(attempt), (_) async {
      saves++;
    });
    await tester.tap(find.text('取消授权'));
    await tester.pumpAndSettle();
    expect(attempt.cancelled, isTrue);
    attempt.completer.complete(result);
    await tester.pump();
    expect(saves, 0);
  });
  testWidgets('success is shown only after credential persistence completes',
      (tester) async {
    final attempt = Attempt();
    final saved = Completer<void>();
    await pumpDialog(tester, Auth(attempt), (_) => saved.future);
    attempt.completer.complete(result);
    await tester.pump();
    expect(find.text('正在同步配置'), findsOneWidget);
    expect(find.text('蜂桥账号已连接'), findsNothing);
    saved.complete();
    await tester.pumpAndSettle();
    expect(find.text('蜂桥账号已连接'), findsOneWidget);
  });
  testWidgets(
      'browser launch error can retry; raw authorization errors stay private',
      (tester) async {
    final attempt = Attempt();
    var launches = 0;
    await pumpDialog(tester, Auth(attempt), (_) async {}, open: (_) async {
      launches++;
      return false;
    });
    expect(find.text('浏览器未能打开，请点击下方按钮重试'), findsOneWidget);
    await tester.tap(find.text('重新打开浏览器'));
    await tester.pump();
    expect(launches, 2);
    attempt.completer.completeError(StateError('secret-fixture'));
    await tester.pumpAndSettle();
    expect(find.text('连接未完成'), findsOneWidget);
    expect(find.textContaining('secret-fixture'), findsNothing);
  });
  testWidgets('waiting authorization expires and releases the attempt',
      (tester) async {
    final attempt = Attempt();
    await pumpDialog(tester, Auth(attempt), (_) async {});
    await tester.pump(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    expect(find.text('连接未完成'), findsOneWidget);
    expect(attempt.cancelled, isTrue);
  });
  for (final fail in [false, true]) {
    test(
        'account import ${fail ? 'rolls back on failed save' : 'uses existing provider and isolated key store'}',
        () async {
      final store = Store()..failSave = fail;
      final container = ProviderContainer(overrides: [
        modelServiceStoreProvider.overrideWithValue(store),
        modelCatalogProvider
            .overrideWith((ref) async => const ModelCatalog(providers: [
                  CatalogProviderEntry(
                      id: 'beebridge',
                      name: '蜂桥 BeeBridge',
                      endpointType: AiEndpointType.openaiCompatible,
                      baseUrl: 'https://api.bee.example/v1')
                ], modelsByProviderId: {})),
      ]);
      addTearDown(container.dispose);
      await container.read(modelProvidersProvider.future);
      final save = container
          .read(modelProvidersProvider.notifier)
          .connectBeeBridgeAccount(result);
      if (fail) {
        await expectLater(save, throwsStateError);
        expect(store.keys['bee'], 'old-key-fixture');
        expect(
            container
                .read(modelProvidersProvider)
                .value!
                .single
                .authorizedAccountId,
            isEmpty);
        return;
      }
      expect(await save, 'bee');
      expect(store.providers, hasLength(1));
      final provider = store.providers.single;
      expect(provider.enabled, isTrue);
      expect(provider.baseUrl, 'https://api.bee.example/v1');
      expect(provider.customHeaders, isEmpty);
      expect(provider.models.single.modelId, 'test-model');
      expect(provider.authorizedAccountId, 'account-fixture');
      expect(AiProviderConfig.fromJson(provider.toJson()).authorizedAccountName,
          '测试账号');
      expect(store.keys['bee'], 'inference-fixture');
      expect(
          jsonEncode(provider.toJson()), isNot(contains('inference-fixture')));
    });
  }
}
