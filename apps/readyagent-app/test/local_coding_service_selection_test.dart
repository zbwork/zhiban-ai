import 'package:flutter_test/flutter_test.dart';
import 'package:nexwork/pages/local_coding_tools/local_coding_service_selection.dart';
import 'package:readyagent_client/pages/local_coding_tools/models/local_coding_models.dart';
import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/model_service/models/ai_model_config.dart';
import 'package:readyagent_client/pages/model_service/services/model_service_store.dart';
import 'local_coding_api_settings_test.dart' show FakeFactory;

class _Store extends ModelServiceStore {
  AiProviderConfig provider = const AiProviderConfig(
    id: 'test',
    name: '测试服务',
    enabled: true, keyVerified: true,
    baseUrl: 'https://model.example/v1',
    models: [
      AiModelConfig(id: 'first', modelId: 'gpt-first', displayName: 'First'),
      AiModelConfig(
          id: 'previous', modelId: 'gpt-demo', displayName: 'Previous'),
    ],
  );
  String? key = 'fixture-key';
  @override
  Future<List<AiProviderConfig>> loadProviders() async => [provider];
  @override
  Future<String?> getApiKey(String providerId) async => key;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final existing in [false, true]) {
    test('自动选择模型：保留已有模型=$existing', () async {
      final factory = FakeFactory();
      factory.session.existing = existing;
      final name = await prepareLocalCodingService(
        vendor: LocalCodingVendor.codex,
        providerId: 'test',
        store: _Store(),
        sessionFactory: factory,
      );
      expect(name, '测试服务');
      expect(
          factory.session.saved?['model'], existing ? 'gpt-demo' : 'gpt-first');
    });
  }
  for (final issue in [
    'disabled',
    'no-key',
    'no-model',
    'invalid-url',
    'protocol'
  ]) {
    test('无效服务在写入前拒绝：$issue', () async {
      final store = _Store();
      switch (issue) {
        case 'disabled':
          store.provider = store.provider.copyWith(enabled: false);
        case 'no-key':
          store.key = null;
        case 'no-model':
          store.provider = store.provider.copyWith(models: []);
        case 'invalid-url':
          store.provider =
              store.provider.copyWith(baseUrl: 'http://external.example');
      }
      final factory = FakeFactory();
      await expectLater(
          prepareLocalCodingService(
            vendor: issue == 'protocol'
                ? LocalCodingVendor.claude
                : LocalCodingVendor.codex,
            providerId: 'test',
            store: store,
            sessionFactory: factory,
          ),
          throwsA(isA<LocalCodingServiceSelectionException>()));
      expect(factory.session.saved, isNull);
    });
  }
}
