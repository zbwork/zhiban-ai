import '../../local_coding_tools/models/local_coding_models.dart';
import '../../local_coding_tools/services/local_coding_bridge_client.dart';
import '../../local_coding_tools/services/local_coding_model_provider.dart';
import '../../model_service/models/ai_provider_config.dart';
import '../../model_service/services/model_catalog_loader.dart';
import '../../model_service/services/model_modality_classifier.dart';
import '../../model_service/services/model_service_store.dart';
import 'community_runtime.dart';
import 'local_model_client.dart';

typedef EmployeeModelChoice = ({String source, String id, String label});

class EmployeeModelCatalog {
  const EmployeeModelCatalog(
    this.source,
    this.models, {
    this.claudeService,
    this.providerId,
  });
  final ({String providerId, String baseUrl})? claudeService;
  final String source;
  final String? providerId;
  String? get defaultModel => models.keys.firstOrNull;
  String? resolve(EmployeeModelChoice? choice) =>
      choice != null && contains(choice) ? choice.id : defaultModel;
  final Map<String, String> models;

  bool contains(EmployeeModelChoice choice) =>
      choice.source == source && models.containsKey(choice.id);

  static Future<EmployeeModelCatalog> load(String engine) async {
    final managed = await managedCatalog(engine);
    if (managed != null) return managed;
    final menu = await CommunityRuntime.officialModels(engine);
    return EmployeeModelCatalog('$engine:cli', menu.models);
  }

  static Future<String?> checkEngine(String engine) async {
    final managed = await managedCatalog(engine);
    final login = await CommunityRuntime.checkEngine(
      engine,
      official: managed == null,
    );
    if (managed != null) {
      if (managed.defaultModel == null) {
        throw const LocalModelException('请在「模型服务」启用适用于该引擎的文本模型。');
      }
      await managed.claudeRoute();
    }
    return login;
  }

  Future<({String baseUrl, String apiKey})?> claudeRoute() async {
    final service = claudeService;
    if (service == null) return null;
    final key = await const ModelServiceStore().getApiKey(service.providerId);
    if (key == null || key.trim().isEmpty) {
      throw const LocalModelException('所选模型服务缺少 API Key，请检查模型服务配置');
    }
    return (baseUrl: service.baseUrl, apiKey: key);
  }

  static Future<EmployeeModelCatalog?> managedCatalog(String engine) async {
    final vendor = LocalCodingVendor.values.byName(engine);
    try {
      return await _readManaged(vendor);
    } on LocalCodingBridgeException catch (error) {
      throw LocalModelException(error.userMessage);
    }
  }

  static Future<EmployeeModelCatalog?> _readManaged(
    LocalCodingVendor vendor,
  ) async {
    final session = await ProcessLocalCodingBridgeSessionFactory().open();
    late final Map<String, dynamic> info;
    try {
      // Claude Desktop has an independent configuration. Its service picker
      // applies there, while BYOK profiles are stored under the vendor's CLI target.
      var status = await session.configurationStatus(vendor.desktopTarget);
      if (status.currentService == LocalCodingCurrentService.official &&
          !status.pathUnsafe &&
          !status.globalDrifted &&
          !status.policyConflict) {
        status = await session.configurationStatus(vendor.cliTarget);
      }
      if (status.pathUnsafe ||
          status.globalDrifted ||
          status.policyConflict ||
          status.currentService == LocalCodingCurrentService.unknown) {
        throw const LocalModelException('无法确认当前服务，请在本地开发工具中检查引擎配置');
      }
      if (!status.switchedToReadyAgent) return null;
      if (!status.globalSwitched) {
        throw const LocalModelException('请先在本地开发工具中应用模型服务');
      }
      info = await session.byokSettings(target: vendor.cliTarget);
      if (info['key_configured'] != true) {
        throw const LocalModelException('所选模型服务缺少 API Key，请在本地开发工具中重新应用服务。');
      }
    } finally {
      await session.close();
    }
    final revision = info['profile_version'] as String? ?? '';
    final provider = matchLocalCodingModelProvider(
      vendor,
      revision,
      info,
      await const ModelCatalogLoader().load(),
      await const ModelServiceStore().loadProviders(),
    );
    if (provider == null) {
      throw const LocalModelException('无法匹配当前模型服务，请在本地开发工具中重新选择服务');
    }
    return fromProvider(vendor, provider, revision, info['base_url'] as String);
  }

  static EmployeeModelCatalog fromProvider(
    LocalCodingVendor vendor,
    AiProviderConfig provider,
    String revision,
    String baseUrl,
  ) {
    // BeeBridge's account catalogue spans several model families. Its Claude
    // Desktop picker exposes the Claude family, including dated versions.
    final claude = vendor == LocalCodingVendor.claude;
    final claudeFamilyOnly = claude && provider.catalogId == 'beebridge';
    final models = {
      for (final m in provider.models)
        if (m.enabled &&
            m.modelId.isNotEmpty &&
            classifyModelId(m.modelId) == ModelModality.text &&
            (!claudeFamilyOnly ||
                m.modelId.split('/').last.toLowerCase().startsWith('claude-')))
          m.modelId: m.displayName.trim().isEmpty ? m.modelId : m.displayName,
    };
    return EmployeeModelCatalog(
      '${vendor.name}:${provider.id}:$revision',
      models,
      providerId: provider.id,
      claudeService:
          claude ? (providerId: provider.id, baseUrl: baseUrl) : null,
    );
  }
}
