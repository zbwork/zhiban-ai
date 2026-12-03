import '../models/local_coding_models.dart';
import '../../model_service/models/ai_endpoint_type.dart';
import '../../model_service/models/ai_provider_config.dart';
import '../../model_service/services/model_catalog_loader.dart';

AiProviderConfig? matchLocalCodingModelProvider(
    LocalCodingVendor vendor,
    String revision,
    Map<String, dynamic> info,
    ModelCatalog catalog,
    Iterable<AiProviderConfig> providers) {
  if (revision.isEmpty || info['profile_version'] != revision) return null;
  final base = info['base_url'];
  if (base is! String || base.isEmpty) return null;
  final trailingSlashes = RegExp(r'/+$');
  final protocol = vendor == LocalCodingVendor.codex
      ? AiEndpointType.openaiCompatible
      : AiEndpointType.anthropicMessages;
  final matches = providers.where((p) =>
      p.enabled &&
      catalog
              .localToolBaseUrlFor(p, protocol)
              ?.replaceFirst(trailingSlashes, '') ==
          base.replaceFirst(trailingSlashes, '') &&
      p.models.any((m) => m.modelId == info['model']));
  return matches.length == 1 ? matches.single : null;
}
