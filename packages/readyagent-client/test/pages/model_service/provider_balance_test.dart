import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/model_service/models/catalog_entry.dart';
import 'package:readyagent_client/pages/model_service/services/provider_balance.dart';

void main() {
  test('manual BeeBridge Key reads account quota independently of Key limits',
      () async {
    const config =
        AiProviderConfig(id: 'bee', name: '蜂桥', catalogId: 'beebridge');
    final uri = Uri.parse('https://api.beeaicloud.com/api/usage/token/');
    final dio = Dio();
    addTearDown(dio.close);
    var unlimited = true;
    num? balance = -7400;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final usage = options.uri == uri;
      if (usage) {
        expect(options.headers['Authorization'], 'Bearer test-key');
      } else {
        expect(options.uri, uri.resolve('/api/status'));
        expect(options.headers.containsKey('Authorization'), isFalse);
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {
        'code': true,
        'data': usage
            ? {
                'total_available': 900000,
                'unlimited_quota': unlimited,
                if (balance != null) 'user_quota': {'total_available': balance},
              }
            : {'quota_per_unit': 500000},
      }));
    }));
    Future<BalanceReading> fetch() =>
        ProviderBalance.fetch(dio, config, uri, 'test-key', CancelToken());
    expect(await fetch(), (amount: r'-$0.0148', kind: '账户余额'));
    unlimited = false;
    balance = 0;
    expect(await fetch(), (amount: r'$0.00', kind: '账户余额'));
    balance = null;
    await expectLater(fetch(), throwsFormatException);
  });

  test('unlimited New API key takes precedence over negative numeric bucket',
      () {
    expect(
        ProviderBalance.parse('new-api', {
          'code': 0,
          'data': {'unlimited_quota': true, 'total_available': -56504860}
        }),
        (amount: '未设限', kind: 'Key 额度'));
    expect(
        ProviderBalance.parse('new-api', {
          'data': {'unlimited_quota': false, 'total_available': 25000}
        }).amount,
        '25,000');
    expect(
        ProviderBalance.parse('new-api', {
          'data': {'unlimited_quota': false, 'total_available': 0}
        }).amount,
        '0');
    expect(
        () => ProviderBalance.parse('new-api', {
              'data': {'unlimited_quota': false}
            }),
        throwsFormatException);
  });
  test('parses provider-specific scopes, currencies and plan windows', () {
    final cases = <String, (Map, String)>{
      'openrouter': (
        {
          'data': {'limit_remaining': null}
        },
        '未设限'
      ),
      'deepseek': (
        {
          'balance_infos': [
            {'currency': 'USD', 'total_balance': '4.23'},
            {'currency': 'CNY', 'total_balance': '10.8'}
          ]
        },
        r'$4.23 / ¥10.80'
      ),
      'moonshot': (
        {
          'data': {'available_balance': 8}
        },
        '¥8.00'
      ),
      'stepfun': ({'balance': 1.25}, '¥1.25'),
      '302ai': (
        {
          'data': {'balance': '2.05'}
        },
        r'$2.05'
      ),
      'gateway': ({'balance': '1.20'}, r'$1.20'),
      'poe': ({'current_point_balance': 30000}, '30,000 点'),
      'new-api': (
        {
          'data': {'unlimited_quota': false, 'total_available': 1000}
        },
        '1,000'
      ),
      'minimax-global': (
        {
          'base_resp': {'status_code': 0},
          'available_amount': '2.54'
        },
        r'$2.54'
      ),
      'minimax': (
        {
          'base_resp': {'status_code': 0},
          'model_remains': [
            {'model_name': 'MiniMax-M*', 'current_interval_usage_count': 228}
          ]
        },
        '228'
      ),
      'zai': (
        {
          'data': {
            'limits': [
              {'type': 'TOKENS_LIMIT', 'percentage': 25}
            ]
          }
        },
        '75%'
      ),
      'zhipu': (
        {
          'data': {'limits': []}
        },
        '无套餐数据'
      ),
    };
    for (final e in cases.entries) {
      expect(ProviderBalance.parse(e.key, e.value.$1).amount, e.value.$2,
          reason: e.key);
    }
    expect(() => ProviderBalance.parse('openrouter', {'data': {}}),
        throwsFormatException);
  });
  test(
      'only enabled configurations query their own origin and retain self-hosted prefixes',
      () {
    final entry = CatalogProviderEntry.fromJson(
        {'id': 'beebridge', 'baseUrl': 'https://api.beeaicloud.com/v1'});
    const bee = AiProviderConfig(
        id: 'id',
        catalogId: 'beebridge',
        name: '蜂桥',
        enabled: true,
        baseUrl: 'https://api.beeaicloud.com/v1');
    expect(ProviderBalance.endpoint(bee, entry)?.path, '/api/usage/token/');
    expect(
        ProviderBalance.endpoint(bee.copyWith(enabled: false), entry), isNull);
    expect(
        ProviderBalance.endpoint(
            bee.copyWith(baseUrl: 'https://elsewhere.example/v1'), entry),
        isNull);
    final self = bee.copyWith(
        catalogId: 'new-api', baseUrl: 'https://example.com/tenant/v1/');
    expect(
        ProviderBalance.endpoint(
            self, CatalogProviderEntry.fromJson({'id': 'new-api'}))?.toString(),
        'https://example.com/tenant/api/usage/token/');
  });
}
