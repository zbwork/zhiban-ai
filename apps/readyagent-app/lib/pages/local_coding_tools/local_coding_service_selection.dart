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
  if (url == null || provider.customHeaders.isNotEmpty) {
    throw const LocalCodingServiceSelectionException('该模型服务暂不支持此工具，请选择兼容的服务');
  }
  final uri = Uri.tryParse(url);
  final local = ['localhost', '127.0.0.1', '::1'].contains(uri?.host);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.scheme != 'https' && !(uri.scheme == 'http' && local))) {
    throw const LocalCodingServiceSelectionException('请求地址无效，请先在模型服务中修改');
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
