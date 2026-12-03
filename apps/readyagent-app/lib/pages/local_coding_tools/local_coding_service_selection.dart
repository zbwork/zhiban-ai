import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/local_coding_tools/models/local_coding_models.dart';
import 'package:readyagent_client/pages/local_coding_tools/services/local_coding_bridge_client.dart';
import 'package:readyagent_client/pages/model_service/models/ai_endpoint_type.dart';
import 'package:readyagent_client/pages/model_service/services/model_catalog_loader.dart';
import 'package:readyagent_client/pages/model_service/services/model_modality_classifier.dart';
import 'package:readyagent_client/pages/model_service/services/model_service_store.dart';

class LocalCodingServiceSelectionException implements Exception {
  const LocalCodingServiceSelectionException(this.message);
  final String message;
}

bool localCodingServiceAvailable(
    LocalCodingVendor vendor, ModelCatalog catalog, AiProviderConfig provider) {
  final protocol = vendor == LocalCodingVendor.codex
      ? AiEndpointType.openaiCompatible
      : AiEndpointType.anthropicMessages;
  final url = catalog.localToolBaseUrlFor(provider, protocol);
  final uri = Uri.tryParse(url ?? '');
  final local = ['localhost', '127.0.0.1', '::1'].contains(uri?.host);
  return provider.enabled &&
      provider.keyVerified &&
      provider.customHeaders.isEmpty &&
      uri != null &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      (uri.scheme == 'https' || uri.scheme == 'http' && local) &&
      provider.models.any((m) =>
          m.enabled &&
          m.modelId.isNotEmpty &&
          classifyModelId(m.modelId) == ModelModality.text);
}

/// Prepare credentials from the selected service without a second picker.
/// Retain its previously selected model, otherwise use its first enabled text model.
Future<String> prepareLocalCodingService({
  required LocalCodingVendor vendor,
  required String providerId,
  required ModelServiceStore store,
  required LocalCodingBridgeSessionFactory sessionFactory,
}) async {
  final providers = await store.loadProviders();
  final provider =
      providers.where((p) => p.id == providerId && p.enabled).firstOrNull;
  if (provider == null) {
    throw const LocalCodingServiceSelectionException('该模型服务已停用或删除，请重新选择');
  }
  final catalog = await const ModelCatalogLoader().load();
  final url = catalog.localToolBaseUrlFor(
      provider,
      vendor == LocalCodingVendor.codex
          ? AiEndpointType.openaiCompatible
          : AiEndpointType.anthropicMessages);
  if (url == null || !localCodingServiceAvailable(vendor, catalog, provider)) {
    throw const LocalCodingServiceSelectionException('请选择已通过密钥检测、且含有兼容文本模型的服务');
  }
  final models = provider.models
      .where(
          (m) => m.enabled && classifyModelId(m.modelId) == ModelModality.text)
      .toList();
  if (models.isEmpty) {
    throw const LocalCodingServiceSelectionException(
        '该服务没有已启用的文本模型，请先在模型服务中配置');
  }
  final apiKey = await store.getApiKey(providerId);
  if (apiKey == null || apiKey.trim().isEmpty) {
    throw const LocalCodingServiceSelectionException(
        '该服务未配置 API Key，请先在模型服务中配置');
  }
  final session = await sessionFactory.open();
  try {
    final previous = await session.byokSettings(target: vendor.cliTarget);
    final model = models
            .where((m) =>
                previous['base_url'] == url && previous['model'] == m.modelId)
            .firstOrNull ??
        models.first;
    await session.byokSettings(
        target: vendor.cliTarget,
        save: true,
        baseUrl: url,
        model: model.modelId,
        apiKey: apiKey);
    return provider.name;
  } finally {
    await session.close();
  }
}
