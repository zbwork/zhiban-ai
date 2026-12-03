import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:readyagent_core/chat/chat_models.dart';

import '../../services/conversation_model_order.dart';
import '../model_service/providers/model_service_providers.dart';
import '../model_service/services/model_modality_classifier.dart';

/// The picker and automatic selection share the same configured, enabled list.
final localChatModelsProvider =
    FutureProvider<List<LlmModelOption>>((ref) async {
  final providersFuture = ref.watch(modelProvidersProvider.future);
  final catalogFuture = ref.watch(modelCatalogProvider.future);
  final providers = await providersFuture;
  final catalog = await catalogFuture;
  return orderConversationModels([
    for (final provider in providers.where((p) => p.enabled))
      for (final model in provider.models.where((m) =>
          m.enabled &&
          m.modelId.trim().isNotEmpty &&
          classifyModelId(m.modelId) == ModelModality.text))
        LlmModelOption(
          id: jsonEncode([provider.id, model.modelId]),
          label: model.displayName,
          modelId: model.modelId,
          providerId: provider.id,
          providerName: provider.name,
          providerIconAssetPath: catalog.providers
              .where((entry) => entry.id == provider.catalogId)
              .firstOrNull
              ?.iconAssetPath,
        ),
  ]);
});
