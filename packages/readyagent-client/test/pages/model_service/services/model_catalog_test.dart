import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/pages/model_service/models/ai_endpoint_type.dart';
import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/model_service/models/catalog_entry.dart';
import 'package:readyagent_client/pages/model_service/services/model_catalog_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'bundled catalog features BeeBridge without hard-coded models',
    () async {
      final catalog = await const ModelCatalogLoader().load();

      final provider = catalog.providers.first;
      expect(provider.id, 'beebridge');
      expect(provider.name, '蜂桥 BeeBridge');
      expect(provider.endpointType, AiEndpointType.openaiCompatible);
      expect(provider.baseUrl, 'https://api.beeaicloud.com/v1');
      expect(provider.defaultFirst, isTrue);
      expect(provider.iconAssetPath, 'assets/icons/providers/beebridge.svg');
      expect(catalog.modelsFor(provider.id), isEmpty);
    },
  );

  test('saved BeeBridge defaults move with their Key and model selection', () {
    final saved = {
      'id': 'provider-42',
      'catalogId': 'beebridge',
      'authorizedKeyId': 42,
      'models': [{'id': 'test-model'}],
    };
    for (final path in ['', '/', '/v1', '/v1/']) {
      final provider = AiProviderConfig.fromJson({
        ...saved, 'baseUrl': 'https://api.airick.cn$path',
      });
      expect(provider.baseUrl, 'https://api.beeaicloud.com/v1');
      expect(provider.authorizedKeyId, 42);
      expect(provider.models.single.id, 'test-model');
    }
    const custom = 'https://api.airick.cn/custom';
    expect(AiProviderConfig.fromJson({...saved, 'baseUrl': custom}).baseUrl, custom);
    const old = 'https://api.airick.cn/v1';
    expect(AiProviderConfig.fromJson({
      ...saved, 'catalogId': null, 'baseUrl': old,
    }).baseUrl, old);
  });

  group('ModelCatalog.endpointTypeFor', () {
    const catalog = ModelCatalog(
      providers: [
        CatalogProviderEntry(
          id: 'anthropic',
          name: 'Anthropic',
          endpointType: AiEndpointType.anthropicMessages,
          baseUrl: 'https://api.anthropic.com',
        ),
      ],
      modelsByProviderId: <String, List<CatalogModelEntry>>{},
    );

    test('uses read-only metadata for a catalog provider', () {
      const provider = AiProviderConfig(
        id: 'provider-1',
        name: 'Anthropic',
        catalogId: 'anthropic',
      );

      expect(
        catalog.endpointTypeFor(provider),
        AiEndpointType.anthropicMessages,
      );
    });

    test('defaults a custom provider to OpenAI-compatible', () {
      const provider = AiProviderConfig(
        id: 'provider-2',
        name: 'Private Gateway',
      );

      expect(
        catalog.endpointTypeFor(provider),
        AiEndpointType.openaiCompatible,
      );
    });
  });
}
