import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/model_service/models/catalog_entry.dart';
import 'package:readyagent_client/pages/model_service/providers/model_service_providers.dart';
import 'package:readyagent_client/pages/model_service/providers/provider_balance_provider.dart';
import 'package:readyagent_client/pages/model_service/services/model_catalog_loader.dart';
import 'package:readyagent_client/pages/model_service/services/model_service_store.dart';

class _Store extends ModelServiceStore {
  @override
  Future<String?> getApiKey(String providerId) async => 'test-key';
}

void main() {
  test(
      'refresh retains the last confirmed quota on failure and clears it on loss of access',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    int status = 200;
    server.listen((r) {
      expect(r.uri.path, '/api/usage/token/');
      expect(r.headers.value('Authorization'), 'Bearer test-key');
      r.response.statusCode = status;
      r.response.headers.contentType = ContentType.json;
      r.response
          .write('{"data":{"unlimited_quota":false,"total_available":1500}}');
      r.response.close();
    });
    final config = AiProviderConfig(
        id: '1',
        catalogId: 'new-api',
        name: 'New API',
        enabled: true,
        baseUrl: 'http://127.0.0.1:${server.port}/v1');
    final entry = CatalogProviderEntry.fromJson({'id': 'new-api'});
    final container = ProviderContainer(overrides: [
      modelServiceStoreProvider.overrideWithValue(_Store()),
      modelCatalogProvider.overrideWith((ref) async =>
          ModelCatalog(providers: [entry], modelsByProviderId: {})),
    ]);
    addTearDown(container.dispose);
    final provider = providerBalanceProvider(config);
    container.listen(provider, (_, __) {});
    final first = await container.read(provider.future);
    expect(first.reading?.amount, '1,500');
    status = 503;
    final stale = await container.refresh(provider.future);
    expect(stale.reading, first.reading);
    expect(stale.updated, first.updated);
    expect(stale.label, '暂未更新');
    status = 403;
    final denied = await container.refresh(provider.future);
    expect(denied.reading, isNull);
    expect(denied.label, '需查询权限');
  });
}
