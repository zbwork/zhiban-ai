import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexwork/layout/widgets/sidebar_provider_balances.dart';
import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/model_service/providers/model_service_providers.dart';
import 'package:readyagent_client/pages/model_service/providers/provider_balance_provider.dart';
import 'package:readyagent_client/pages/model_service/services/model_catalog_loader.dart';

class _Providers extends ModelProvidersNotifier {
  @override
  Future<List<AiProviderConfig>> build() async => [
        for (int i = 1; i <= 5; i++)
          AiProviderConfig(
              id: '$i',
              name: ['蜂桥', '深度求索 DeepSeek', '四字名称', '服务商4', '服务商5'][i - 1],
              catalogId: i == 1 ? 'beebridge' : null,
              enabled: i < 5),
      ];
}

class _BeeOnly extends ModelProvidersNotifier {
  _BeeOnly(this.account);
  final String account;

  @override
  Future<List<AiProviderConfig>> build() async => [
        AiProviderConfig(
            id: 'bee',
            name: '蜂桥',
            catalogId: 'beebridge',
            enabled: true,
            authorizedAccountId: account),
      ];
}

void main() {
  for (final account in ['', 'connected']) {
    testWidgets(
        'hides BeeBridge when no account balance is available ($account)',
        (tester) async {
      var queries = 0;
      await tester.pumpWidget(ProviderScope(
        overrides: [
          modelProvidersProvider.overrideWith(() => _BeeOnly(account)),
          providerBalanceProvider.overrideWith((ref, p) async {
            queries++;
            return const BalanceStatus('需重新连接');
          }),
        ],
        child: const MaterialApp(
            home: Scaffold(
          body: SidebarProviderBalances(collapsed: false),
        )),
      ));
      await tester.pumpAndSettle();
      expect(queries, 1);
      expect(find.text('蜂桥'), findsNothing);
      expect(find.text('剩余额度'), findsNothing);
    });
  }

  testWidgets(
      'sidebar only queries enabled visible rows and opens the full list',
      (tester) async {
    final queried = <String>{};
    await tester.pumpWidget(ProviderScope(
        overrides: [
          modelProvidersProvider.overrideWith(_Providers.new),
          modelCatalogProvider.overrideWith((ref) async =>
              const ModelCatalog(providers: [], modelsByProviderId: {})),
          providerBalanceProvider.overrideWith((ref, p) async {
            queried.add(p.id);
            if (p.catalogId == 'beebridge') {
              return const BalanceStatus('',
                  reading: (amount: r'-$0.0148', kind: '账户余额'));
            }
            if (p.id == '2') {
              return const BalanceStatus('',
                  reading: (amount: '¥45.39', kind: '账户余额'));
            }
            return const BalanceStatus('',
                reading: (amount: '未设限', kind: 'Key 额度'));
          }),
        ],
        child: const MaterialApp(
            home: Scaffold(
                body: Align(
                    alignment: Alignment.bottomLeft,
                    child: SizedBox(
                        width: 176,
                        child: SidebarProviderBalances(collapsed: false)))))));
    await tester.pumpAndSettle();
    expect(queried, {'1', '2', '3'});
    expect(find.text('未设限'), findsOneWidget);
    expect(find.text('深度求索…'), findsOneWidget);
    expect(find.text('四字名称'), findsOneWidget);
    expect(find.text('¥45.39'), findsOneWidget);
    expect(find.text(r'−$0.0148'), findsOneWidget);
    expect(find.text('账户余额'), findsNothing);
    await tester.tap(find.text('查看全部（4）'));
    await tester.pumpAndSettle();
    expect(queried, {'1', '2', '3', '4'});
    expect(find.text('服务商4'), findsOneWidget);
    expect(find.text('深度求索 DeepSeek'), findsOneWidget);
    expect(find.text('服务商5'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
