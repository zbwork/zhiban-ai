import '../models/local_coding_models.dart';
import '../../model_service/models/ai_endpoint_type.dart';
import '../../model_service/models/ai_model_capability.dart';
import '../../model_service/models/ai_provider_config.dart';
import '../../model_service/services/model_catalog_loader.dart';
import '../../model_service/services/model_modality_classifier.dart';
import '../../model_service/services/model_service_store.dart';
import 'local_coding_bridge_client.dart';

export '../models/local_coding_models.dart' show WorkBuddyStatus;

bool workBuddyCompatible(ModelCatalog catalog, AiProviderConfig provider) =>
    provider.enabled && provider.keyVerified &&
    provider.models.any((m) => m.enabled && classifyModelId(m.modelId) == ModelModality.text && !m.capabilities.contains(AiModelCapability.embedding)) &&
    provider.customHeaders.isEmpty &&
    catalog.endpointTypeFor(provider) == AiEndpointType.openaiCompatible;

class WorkBuddyService {
  WorkBuddyService(this.factory);
  final LocalCodingBridgeSessionFactory factory;

  Future<WorkBuddyStatus> _run(Map<String, dynamic> request) async {
    final session = await factory.open();
    try {
      if (session is! WorkBuddyBridgeSession ||
          !session.supportedMethods.contains('workbuddy.models')) {
        throw const LocalCodingBridgeException('unsupported', '请更新本地连接组件后再试');
      }
      final data =
          await (session as WorkBuddyBridgeSession).workBuddyModels(request);
      return WorkBuddyStatus.fromJson(data);
    } finally {
      await session.close();
    }
  }

  Future<WorkBuddyStatus> inspect() => _run({'action': 'status'});
  Future<WorkBuddyStatus> remove() => _run({'action': 'remove'});
  Future<void> open() async {
    await _run({'action': 'open'});
  }

  Future<WorkBuddyStatus> apply(
      ModelServiceStore store, ModelCatalog catalog, String id) async {
    final providers = await store.loadProviders();
    final provider = providers.where((p) => p.id == id).firstOrNull;
    if (provider == null || !workBuddyCompatible(catalog, provider)) {
      throw const LocalCodingBridgeException(
          'protocol', '请选择已启用的 OpenAI Chat Completions 兼容服务');
    }
    final models = provider.models.where((m) =>
        m.enabled &&
        classifyModelId(m.modelId) == ModelModality.text &&
        !m.capabilities.contains(AiModelCapability.embedding));
    if (models.isEmpty) {
      throw const LocalCodingBridgeException('models', '请先在模型服务中启用文本模型');
    }
    final key = await store.getApiKey(id);
    if (key == null || key.trim().isEmpty) {
      throw const LocalCodingBridgeException('key', '请先在模型服务中配置 API Key');
    }
    return _run({
      'action': 'apply',
      'provider_id': id,
      'name': provider.name,
      'base_url': provider.baseUrl.trim(),
      'api_key': key,
      'models': [
        for (final model in models)
          {
            'id': model.modelId,
            'supportsToolCall':
                model.capabilities.contains(AiModelCapability.toolUse),
            'supportsImages':
                model.capabilities.contains(AiModelCapability.vision),
            'supportsReasoning':
                model.capabilities.contains(AiModelCapability.reasoning),
          },
      ],
    });
  }
}
