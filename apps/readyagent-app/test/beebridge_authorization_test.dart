import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:readyagent_client/routes/route_paths.dart';
import 'package:readyagent_client/pages/model_service/services/local_api_key_file_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:readyagent_client/pages/model_service/models/ai_model_config.dart';
import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/model_service/models/ai_endpoint_type.dart';
import 'package:readyagent_client/pages/model_service/models/catalog_entry.dart';
import 'package:readyagent_client/pages/model_service/services/beebridge_authorization.dart';
import 'package:readyagent_client/pages/model_service/services/beebridge_oauth.dart';
import 'package:readyagent_client/pages/model_service/services/model_catalog_loader.dart';
import 'package:readyagent_client/pages/model_service/services/model_service_store.dart';
import 'package:readyagent_client/pages/model_service/providers/model_service_providers.dart';
import 'package:readyagent_client/pages/model_service/widgets/beebridge_account_card.dart';
import 'package:readyagent_client/pages/model_service/widgets/beebridge_authorization_browser.dart';

const result = BeeBridgeAuthorizationResult(
    accountId: 'account-fixture',
    accountName: '测试账号',
    keyId: 42,
    apiBase: 'https://api.beeaicloud.com/v1',
    apiKey: 'inference-fixture',
    models: [
      AiModelConfig(
          id: 'remote', modelId: 'test-model', displayName: 'Test model'),
    ]);

final session = BeeBridgeSession('account-fixture', '测试账号', 'nap_fixture',
    {'api_key:reveal'}, DateTime(2099));

class Attempt implements BeeBridgeAuthorizationAttempt {
  final completer = Completer<BeeBridgeSession>();
  bool cancelled = false;
  @override
  Uri get redirect => Uri.parse('http://127.0.0.1:54120/beebridge/callback');
  @override
  Uri get authorizationUri => Uri.parse('https://bee.example/authorize');
  @override
  Future<BeeBridgeSession> get result => completer.future;
  @override
  void cancel() {
    cancelled = true;
  }
}

class Auth implements BeeBridgeAuthorization {
  Attempt attempt;
  Auth(this.attempt, {this.upgradeAttempt});
  final Attempt? upgradeAttempt;
  int begins = 0;
  BeeBridgeSession? savedSession;
  @override
  Future<BeeBridgeSession?> restore() async => savedSession;
  @override
  Future<String?> accountBalance(String accountId) async => null;
  List<BeeBridgeKey> keys = [const BeeBridgeKey(42, '测试 Key', 'default', '不限额度')];
  @override
  Future<List<BeeBridgeKey>> listKeys(BeeBridgeSession s) async => keys;
  @override
  Future<BeeBridgeAuthorizationResult> configure(
          BeeBridgeSession s, int id) async =>
      result;
  @override
  Future<BeeBridgeAuthorizationAttempt> begin(
      {BeeBridgeSession? upgrade}) async {
    begins++;
    return upgrade == null ? attempt : upgradeAttempt!;
  }
}

class Store extends ModelServiceStore {
  Store(LocalApiKeyFileStore files) : super(fileStore: files);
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
  bool failSave = false;
  @override
  Future<List<AiProviderConfig>> loadProviders() async => providers;
  @override
  Future<void> saveProviders(List<AiProviderConfig> next) async {
    if (failSave) throw StateError('fixture failure');
    providers = next;
  }
}

Future<void> pumpDialog(WidgetTester tester, BeeBridgeAuthorization auth,
    Future<void> Function(BeeBridgeAuthorizationResult) save,
    {bool preview = false, String configuredAccountId = '', int? configuredKeyId}) async {
  await tester.pumpWidget(MaterialApp(
      home: Builder(
          builder: (context) => Scaffold(
              body: TextButton(
                  onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => BeeBridgeAuthorizationDialog(
                          authorization: auth,
                          preview: preview,
                          configuredAccountId: configuredAccountId,
                          configuredKeyId: configuredKeyId,
                          onAuthorized: save)),
                  child: const Text('open'))))));
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ModelServiceStore.clearApiKeyMemoryCache();
  });
  test('desktop uses the public client registered with BeeBridge', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final auth = container.read(beeBridgeAuthorizationProvider)
        as PkceBeeBridgeAuthorization;
    expect(auth.config.clientId, 'zhiban-desktop');
  });

  test('the auth webview accepts the issuer and the current loopback callback',
      () {
    final attempt = Attempt();
    bool allowed(String url, {bool mainFrame = true}) =>
        BeeBridgeAuthorizationBrowser.allowsNavigation(Uri.parse(url), attempt,
            isSubframe: !mainFrame);
    expect(allowed('https://bee.example/oauth/consent'), isTrue);
    expect(allowed('${attempt.redirect}?code=fixture'), isTrue);
    expect(allowed('${attempt.redirect}?code=fixture', mainFrame: false), isFalse);
    for (final frame in [
      'https://challenges.cloudflare.com/cdn-cgi/challenge-platform/',
      'about:blank',
      'about:srcdoc',
    ]) {
      expect(allowed(frame, mainFrame: false), isTrue, reason: frame);
      expect(allowed(frame), isFalse, reason: frame);
    }
    for (final url in [
      'https://bee.example.other.test/',
      'https://challenges.cloudflare.com.other.test/',
      'https://challenges.cloudflare.com:8443/',
      'http://challenges.cloudflare.com/',
      'https://name@challenges.cloudflare.com/',
      'http://bee.example/',
      'http://127.0.0.1:1234/beebridge/callback',
      'http://127.0.0.1:54120/other',
      'file:///local',
      'custom://bee.example/',
      'https://name@bee.example/'
    ]) {
      expect(allowed(url), isFalse);
      expect(allowed(url, mainFrame: false), isFalse);
    }
  });
  test(
      'Turnstile can load in a child frame without changing the authorization page',
      () {
    final attempt = Attempt();
    bool allowed(String url, {bool child = false}) =>
        BeeBridgeAuthorizationBrowser.allowsNavigation(Uri.parse(url), attempt,
            isSubframe: child);
    for (final url in [
      'https://challenges.cloudflare.com/cdn-cgi/challenge-platform/turnstile/',
      'about:blank',
      'about:srcdoc',
    ]) {
      expect(allowed(url, child: true), isTrue, reason: url);
      expect(allowed(url), isFalse, reason: url);
    }
    for (final url in [
      'https://challenges.cloudflare.com.example.org/',
      'http://challenges.cloudflare.com/',
      'https://challenges.cloudflare.com:8443/',
      'https://user@challenges.cloudflare.com/',
      'about:config',
      '${attempt.redirect}?code=fixture',
    ]) {
      expect(allowed(url, child: true), isFalse, reason: url);
    }
  });
  testWidgets('unavailable auth exposes manual setup and never claims success',
      (tester) async {
    var saves = 0;
    await pumpDialog(tester, const UnavailableBeeBridgeAuthorization(),
        (_) async {
      saves++;
    });
    expect(find.text('蜂桥登录配置不可用'), findsOneWidget);
    expect(find.text('使用 API Key 配置'), findsOneWidget);
    expect(saves, 0);
  });
  testWidgets('preview rehearses consent and sync without auth or persistence',
      (tester) async {
    final auth = Auth(Attempt());
    var saves = 0;
    await pumpDialog(tester, auth, (_) async {
      saves++;
    }, preview: true);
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
    expect(find.byType(BeeBridgeAuthorizationBrowser), findsNothing);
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
    expect(find.text('取消授权'), findsNothing);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('授权演示完成'), findsNothing);
    expect(auth.begins, 0);
    expect(saves, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets('login entry starts the browser authorization', (tester) async {
    var saves = 0;
    final auth = Auth(Attempt());
    await tester.pumpWidget(ProviderScope(
        overrides: [
          beeBridgeAuthorizationProvider.overrideWithValue(auth),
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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(BeeBridgeAuthorizationBrowser), findsOneWidget);
    expect(find.text('https://bee.example'), findsOneWidget);
    expect(find.text('模拟同意授权'), findsNothing);
    expect(auth.begins, 1);
    expect(saves, 0);
    expect(find.text('取消授权'), findsNothing);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    auth.attempt.completer.complete(session);
    await tester.pump();
  });
  testWidgets('declining on the provider page quietly closes the authorization dialog', (tester) async {
    final attempt = Attempt();
    var saves = 0;
    await pumpDialog(tester, Auth(attempt), (_) async => saves++);
    attempt.completer.completeError(const BeeBridgeConsentDeclined());
    await tester.pumpAndSettle();
    expect(find.byType(BeeBridgeAuthorizationDialog), findsNothing);
    expect(find.text('蜂桥授权未完成'), findsNothing);
    expect(attempt.cancelled, isTrue);
    expect(saves, 0);
  });
  testWidgets('cancel discards a late authorization result', (tester) async {
    final attempt = Attempt();
    var saves = 0;
    await pumpDialog(tester, Auth(attempt), (_) async {
      saves++;
    });
    expect(find.text('取消授权'), findsNothing);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(attempt.cancelled, isTrue);
    attempt.completer.complete(session);
    await tester.pump();
    expect(saves, 0);
  });
  testWidgets(
      'selected Key opens a second embedded authorization and cancellation preserves the configuration',
      (tester) async {
    final first = Attempt();
    final upgrade = Attempt();
    final auth = Auth(first, upgradeAttempt: upgrade);
    var saves = 0;
    await pumpDialog(tester, auth, (_) async {
      saves++;
    });
    first.completer.complete(BeeBridgeSession(session.accountId, session.name,
        session.pat, {'api_key:read'}, session.expiresAt));
    await tester.pumpAndSettle();
    await tester.tap(find.text('请选择模型 Key'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试 Key (#42)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('使用所选 Key'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<BeeBridgeAuthorizationBrowser>(
                find.byType(BeeBridgeAuthorizationBrowser))
            .attempt,
        same(upgrade));
    expect(find.text('取消授权'), findsNothing);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(upgrade.cancelled, isTrue);
    upgrade.completer.complete(session);
    await tester.pump();
    expect(saves, 0);
  });
  testWidgets('success is shown only after credential persistence completes',
      (tester) async {
    final attempt = Attempt();
    final saved = Completer<void>();
    await pumpDialog(tester, Auth(attempt), (_) => saved.future);
    attempt.completer.complete(session);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('选择模型 Key'), findsOneWidget);
    await tester.tap(find.text('请选择模型 Key'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试 Key (#42)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('使用所选 Key'));
    await tester.pump();
    expect(find.text('正在同步配置'), findsOneWidget);
    expect(find.text('蜂桥账号已连接'), findsNothing);
    saved.complete();
    await tester.pumpAndSettle();
    expect(find.text('蜂桥账号已连接'), findsOneWidget);
  });
  for (final openTools in [true, false]) {
    testWidgets('saved connection can ${openTools ? 'open tools' : 'dismiss'}',
        (tester) async {
      final auth = Auth(Attempt())..savedSession = session;
      final router = GoRouter(
        initialLocation: RoutePaths.modelService,
        routes: [
          GoRoute(
            path: RoutePaths.modelService,
            builder: (_, __) => Scaffold(body: BeeBridgeAccountCard(
              onAuthorized: (_) async {},
              onManualConfiguration: () => fail('Unexpected manual setup'),
            )),
          ),
          GoRoute(path: RoutePaths.localCodingTools,
              builder: (_, __) => const Scaffold(body: Text('本地开发工具'))),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(overrides: [
        beeBridgeAuthorizationProvider.overrideWithValue(auth),
      ], child: MaterialApp.router(routerConfig: router)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('使用蜂桥账号登录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('请选择模型 Key'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试 Key (#42)').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('使用所选 Key'));
      await tester.pumpAndSettle();
      expect(find.text(session.name), findsOneWidget);
      expect(find.text('完成'), findsNothing);
      await tester.tap(openTools ? find.text('前往本地开发工具') : find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(BeeBridgeAuthorizationDialog), findsNothing);
      expect(router.routeInformationProvider.value.uri.path,
          openTools ? RoutePaths.localCodingTools : RoutePaths.modelService);
    });
  }

  testWidgets('saved Key is preselected and only a change enables saving', (tester) async {
    final auth = Auth(Attempt())..savedSession = session;
    // The saved Key is second; order must never determine the selection.
    auth.keys.insert(0, const BeeBridgeKey(43, '备用', '', ''));
    await pumpDialog(tester, auth, (_) async {}, configuredAccountId: session.accountId, configuredKeyId: 42);
    FilledButton save() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, '保存更改'));
    expect(find.text('当前使用的 Key'), findsOneWidget);
    expect(find.text('测试 Key (#42)'), findsOneWidget);
    expect(save().onPressed, isNull);
    await tester.tap(find.text('测试 Key (#42)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('备用 (#43)').last);
    await tester.pumpAndSettle();
    expect(save().onPressed, isNotNull);
    await tester.tap(find.text('备用 (#43)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试 Key (#42)').last);
    await tester.pumpAndSettle();
    expect(save().onPressed, isNull);
    await tester.tap(find.text('切换账号'));
    await tester.pump();
    auth.attempt.completer.complete(BeeBridgeSession('other', session.name, 'fixture',
        session.scopes, session.expiresAt));
    await tester.pumpAndSettle();
    expect(find.text('请选择模型 Key'), findsOneWidget);
    expect(save().onPressed, isNull);
  });

  testWidgets('unavailable saved Key leaves available alternatives unselected', (tester) async {
    final auth = Auth(Attempt())..savedSession = session;
    await pumpDialog(tester, auth, (_) async {}, configuredAccountId: session.accountId, configuredKeyId: 99);
    expect(find.text('原 Key 已不可用，请重新选择。'), findsOneWidget);
    expect(find.text('请选择模型 Key'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '保存更改')).onPressed, isNull);
  });

  testWidgets('an unavailable embedded browser can retry inside the dialog',
      (tester) async {
    final attempt = Attempt();
    await pumpDialog(tester, Auth(attempt), (_) async {});
    await tester.pump();
    await tester.tap(find.text('重新加载授权页'));
    await tester.pumpAndSettle();
    expect(find.byType(BeeBridgeAuthorizationBrowser), findsOneWidget);
    attempt.completer.completeError(StateError('secret-fixture'));
    await tester.pumpAndSettle();
    expect(find.text('蜂桥授权未完成'), findsOneWidget);
    expect(find.textContaining('secret-fixture'), findsNothing);
  });
  testWidgets('waiting authorization expires and releases the attempt',
      (tester) async {
    final attempt = Attempt();
    final auth = Auth(attempt);
    await pumpDialog(tester, auth, (_) async {});
    await tester.pump(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    expect(find.text('蜂桥授权已超时'), findsOneWidget);
    expect(find.byTooltip('关闭'), findsOneWidget);
    expect(find.text('关闭'), findsNothing);
    expect(find.text('重新登录蜂桥'), findsNothing);
    expect(attempt.cancelled, isTrue);
    auth.attempt = Attempt();
    await tester.tap(find.text('检查已有连接'));
    await tester.pumpAndSettle();
    expect(auth.begins, 1);
    expect(find.text('本机没有可恢复的蜂桥连接'), findsOneWidget);
    await tester.tap(find.text('发起授权'));
    await tester.pumpAndSettle();
    expect(auth.begins, 2);
    expect(find.byType(BeeBridgeAuthorizationBrowser), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    auth.attempt.completer.complete(session);
    await tester.pump();
  });

  testWidgets('recovering a saved connection skips duplicate first authorization',
      (tester) async {
    final auth = Auth(Attempt());
    await pumpDialog(tester, auth, (_) async {});
    auth.attempt.completer.completeError(const BeeBridgeAuthorizationTimedOut());
    await tester.pumpAndSettle();
    auth.savedSession = session;
    await tester.tap(find.text('检查已有连接'));
    await tester.pumpAndSettle();
    expect(find.text('选择模型 Key'), findsOneWidget);
    expect(auth.begins, 1);
  });

  testWidgets('failed save returns to the selected Key without another login',
      (tester) async {
    final auth = Auth(Attempt());
    var saves = 0;
    await pumpDialog(tester, auth, (_) async {
      if (++saves == 1) throw StateError('fixture');
    });
    auth.attempt.completer.complete(session);
    await tester.pumpAndSettle();
    await tester.tap(find.text('请选择模型 Key'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试 Key (#42)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('使用所选 Key'));
    await tester.pumpAndSettle();
    expect(find.text('模型配置未保存'), findsOneWidget);
    await tester.tap(find.text('返回 Key 列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('使用所选 Key'));
    await tester.pumpAndSettle();
    expect(find.text('蜂桥账号已连接'), findsOneWidget);
    expect(auth.begins, 1);
    expect(saves, 2);
  });
  for (final fail in [false, true]) {
    test(
        'account import ${fail ? 'rolls back on failed save' : 'uses existing provider and isolated key store'}',
        () async {
      final root = await Directory.systemTemp.createTemp('bee-key-test-');
      addTearDown(() => root.delete(recursive: true));
      final store = Store(LocalApiKeyFileStore(root: root))..failSave = fail;
      await store.setApiKey('bee', 'old-key-fixture');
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
        expect(await store.getApiKey('bee'), 'old-key-fixture');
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
      expect(provider.baseUrl, 'https://api.beeaicloud.com/v1');
      expect(provider.customHeaders, isEmpty);
      expect(provider.models.single.modelId, 'test-model');
      expect(provider.authorizedAccountId, 'account-fixture');
      expect(AiProviderConfig.fromJson(provider.toJson()).authorizedAccountName,
          '测试账号');
      ModelServiceStore.clearApiKeyMemoryCache();
      expect(await store.getApiKey('bee'), 'inference-fixture');
      expect(
          jsonEncode(provider.toJson()), isNot(contains('inference-fixture')));
    });
  }
}
