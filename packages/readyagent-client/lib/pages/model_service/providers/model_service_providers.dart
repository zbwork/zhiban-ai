import 'package:flutter/foundation.dart' show mapEquals;
import '../services/model_service_usage.dart';
import '../services/provider_key_tester.dart';
import 'package:readyagent_client/services/conversation_models.dart';
import '../../../config/app_config.dart';
import 'package:readyagent_client/services/session_service.dart';
import 'dart:convert';
import 'package:bot_toast/bot_toast.dart';
import 'package:readyagent_client/services/conversation_model_sources.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:uuid/uuid.dart';

import '../models/ai_model_config.dart';
import '../models/ai_provider_config.dart';
import '../models/catalog_entry.dart';
import '../services/model_catalog_loader.dart';
import '../services/beebridge_authorization.dart';
import '../services/model_modality_classifier.dart';
import '../services/provider_model_fetcher.dart';
import '../services/model_service_store.dart';

const _uuid = Uuid();
final providerKeyTesterProvider = Provider((ref) => const ProviderKeyTester());

class ModelServiceValidation implements Exception {
  const ModelServiceValidation(this.message);
  final String message;
  @override
  String toString() => message;
}

final modelServiceStoreProvider = Provider<ModelServiceStore>((ref) {
  return const ModelServiceStore();
});
final providerModelFetcherProvider = Provider<ProviderModelFetcher>(
  (ref) => const ProviderModelFetcher(),
);

/// 内置模型目录（厂商/模型数据 + Logo），只读一次加载，见
/// assets/model_catalog/SOURCE.md 了解数据来源。
final modelCatalogProvider = FutureProvider<ModelCatalog>((ref) {
  return const ModelCatalogLoader().load();
});

/// 当前配置的全部模型服务商列表，来源是本地存储，不发起任何网络请求。
final modelProvidersProvider =
    AsyncNotifierProvider<ModelProvidersNotifier, List<AiProviderConfig>>(
  ModelProvidersNotifier.new,
);

/// 左侧服务商列表的本地拖动顺序（row key 数组，见 [ProviderRow.key]）。
final providerOrderProvider =
    AsyncNotifierProvider<ProviderOrderNotifier, List<String>>(
  ProviderOrderNotifier.new,
);

/// PC 端服务商排序手势是否正在进行。详情表单用它区分普通失焦与拖动手柄
/// 导致的失焦：两者都保存已编辑内容，但排序时不显示“API 密钥已保存”。
final modelServiceReorderGestureProvider = StateProvider<bool>((ref) => false);

class ProviderOrderNotifier extends AsyncNotifier<List<String>> {
  ModelServiceStore get _store => ref.read(modelServiceStoreProvider);

  @override
  Future<List<String>> build() => _store.loadProviderOrder();

  Future<void> setOrder(List<String> order) async {
    state = AsyncData(order);
    await _store.saveProviderOrder(order);
  }

  /// 草稿落地成本地记录后，把持久化顺序里的 `catalog:<id>` 占位符换成真正
  /// 的 local id——不然下次渲染时这个 key 谁都对不上，会被当成"没见过的新
  /// 行"追加到末尾，用户刚拖到前面的位置就白拖了。
  Future<void> replaceKey(String oldKey, String newKey) async {
    final current = state.value ?? const <String>[];
    if (!current.contains(oldKey)) return;
    await setOrder([for (final k in current) k == oldKey ? newKey : k]);
  }

  /// 服务商从未启用切到启用时，把它挪到列表最前面（照抄 Cherry Studio
  /// `ProviderService.update` 的 `isEnabled: false->true` 分支）。列表不再
  /// 强制"已启用整体在前"，所以这一步是唯一让"刚启用"这件事在排序上可见
  /// 的地方——只在真正发生 false->true 跳变时调用一次，重复启用/单纯改配
  /// 置不应该再把它挪一次。
  Future<void> moveToFront(String key) async {
    final current = state.value ?? const <String>[];
    await setOrder([
      key,
      for (final k in current)
        if (k != key) k,
    ]);
  }
}

class ModelProvidersNotifier extends AsyncNotifier<List<AiProviderConfig>> {
  ModelServiceStore get _store => ref.read(modelServiceStoreProvider);

  @override
  Future<List<AiProviderConfig>> build() {
    void refresh() => ref.invalidateSelf();
    ConversationModelSources.managedRevision.addListener(refresh);
    ref.onDispose(
      () => ConversationModelSources.managedRevision.removeListener(refresh),
    );
    return _store.loadProviders();
  }

  Future<void> _persist(List<AiProviderConfig> next) async {
    final tokenFuture = const SessionService().getToken();
    final previous = state.value ?? const <AiProviderConfig>[];
    final before = {for (final p in previous) p.id: jsonEncode(p.toJson())};
    final ids = next.map((p) => p.id).toSet();
    final changes = [
      for (final p in next)
        if (before[p.id] != jsonEncode(p.toJson())) p,
      for (final p in previous)
        if (!ids.contains(p.id)) p.copyWith(enabled: false),
    ];
    state = AsyncData(next);
    final token = await tokenFuture;
    if (!ref.mounted) return;
    try {
      await _store.saveProviders(next);
    } catch (_) {
      if (ref.mounted && identical(state.value, next))
        state = AsyncData(previous);
      rethrow;
    }
    if (changes.isNotEmpty) await _publishConfiguration(changes, token);
  }

  Future<void> _publishConfiguration(
    List<AiProviderConfig> changes,
    String? token,
  ) async {
    try {
      if ((AppConfig.communityEdition && !AppConfig.serverWorkspace) ||
          token == null ||
          !ref.mounted) {
        return;
      }
      final models = await ConversationModelSources(store: _store).sync(
        publishLocalConfiguration: true,
        changes: changes,
        expectedToken: token,
      );
      if (ref.mounted) ConversationModels.instance.applyCatalog(models);
    } catch (_) {
      BotToast.showText(text: '配置已保存在本机，服务端同步失败，请重新保存后再使用');
    }
  }

  Future<void> initializeManagedProvider(
    CatalogProviderEntry entry,
    List<AiModelConfig> models,
    String scope,
  ) async {
    if (!ref.mounted) return;
    final current = state.value ?? const <AiProviderConfig>[];
    final matches = current.where((p) => p.catalogId == entry.id);
    final existing = matches.isEmpty ? null : matches.first;
    final provider = existing ??
        AiProviderConfig(
          // Managed providers have one stable local identity per catalog. The
          // Bus also canonicalizes this identity for cross-device convergence.
          id: 'managed:${entry.id}',
          name: entry.name,
          baseUrl: entry.baseUrl,
          catalogId: entry.id,
        );
    final existingByModel = {
      for (final model in provider.models) model.modelId: model,
    };
    final seen = <String>{};
    final currentModels = <AiModelConfig>[];
    for (final model in models) {
      if (!seen.add(model.modelId)) continue;
      final old = existingByModel[model.modelId];
      currentModels.add(
        old == null
            ? model
            : old.copyWith(
                groupName: model.groupName,
                capabilities: model.capabilities,
                displayName: old.displayName == old.modelId
                    ? model.displayName
                    : old.displayName,
              ),
      );
    }
    final initialized = provider.copyWith(
      enabled: existing == null ? true : provider.enabled,
      models: currentModels,
      managedSetupScopes: {...provider.managedSetupScopes, scope},
    );
    final next = [
      for (final p in current) p.id == initialized.id ? initialized : p,
      if (existing == null) initialized,
    ];
    final changed = existing == null ||
        jsonEncode(provider.toJson()) != jsonEncode(initialized.toJson());
    if (!changed) {
      state = AsyncData(next);
      return;
    }
    final token = await const SessionService().getToken();
    final saved = await _store.saveManagedSetup(next, scope);
    if (!ref.mounted || !saved) return;
    state = AsyncData(next);
    await _publishConfiguration([initialized], token);
    if (existing == null) {
      await ref
          .read(providerOrderProvider.notifier)
          .replaceKey('catalog:${entry.id}', initialized.id);
    }
  }

  bool get _local => AppConfig.communityEdition && !AppConfig.serverWorkspace;

  Future<ProviderKeyTestResult> _verify(
    AiProviderConfig provider,
    String key,
  ) async {
    if (key.trim().isEmpty)
      throw const ModelServiceValidation('请先填写 API 密钥，再启用服务商');
    final catalog = await ref.read(modelCatalogProvider.future);
    final result = await ref.read(providerKeyTesterProvider).test(
          endpointType: catalog.endpointTypeFor(provider),
          baseUrl: provider.baseUrl,
          apiKey: key,
          customHeaders: provider.customHeaders,
        );
    if (!result.ok) throw ModelServiceValidation(result.message);
    return result;
  }

  /// 新建一个 Provider；[apiKey] 非空时一并写入安全存储。
  Future<AiProviderConfig> addProvider({
    required String name,
    String baseUrl = '',
    String remark = '',
    String website = '',
    bool enabled = false,
    String? apiKey,
    String? catalogId,
  }) async {
    var provider = AiProviderConfig(
      id: _uuid.v4(),
      name: name,
      baseUrl: baseUrl,
      enabled: enabled,
      remark: remark,
      website: website,
      models: const <AiModelConfig>[],
      catalogId: catalogId,
    );
    if (_local && enabled) {
      final verified = await _verify(provider, apiKey ?? '');
      final first = verified.firstTextModel;
      provider = provider.copyWith(
        keyVerified: true,
        models: [
          if (first != null)
            AiModelConfig(id: _uuid.v4(), modelId: first, displayName: first),
        ],
      );
    }
    if (apiKey != null && apiKey.trim().isNotEmpty) {
      await _store.setApiKey(provider.id, apiKey.trim());
    }
    try {
      await _persist([...?state.value, provider]);
    } catch (_) {
      await _store.deleteApiKey(provider.id);
      rethrow;
    }
    return provider;
  }

  /// 目录里的厂商在左侧列表默认全部展示，但**光点开看看不落地**——只有用户
  /// 真正做了一次配置动作（保存密钥/地址、勾选启用、添加模型……）才调用这个
  /// 方法把草稿落成本地记录。已经落过地（本地已有同 catalogId 的记录）直接
  /// 复用，不会重复创建。
  Future<String> materializeFromCatalog(CatalogProviderEntry entry) async {
    final current = state.value ?? const <AiProviderConfig>[];
    for (final p in current) {
      if (p.catalogId == entry.id) return p.id;
    }
    final created = await addProvider(
      name: entry.name,
      baseUrl: entry.baseUrl,
      catalogId: entry.id,
    );
    await ref
        .read(providerOrderProvider.notifier)
        .replaceKey('catalog:${entry.id}', created.id);
    return created.id;
  }

  Future<void> updateProvider(AiProviderConfig updated) =>
      ModelServiceUsage.change('provider:${updated.id}', () async {
        final old = state.requireValue.firstWhere((p) => p.id == updated.id);
        var next = updated;
        if (_local) {
          final endpointChanged = old.baseUrl != updated.baseUrl ||
              !mapEquals(old.customHeaders, updated.customHeaders);
          if (endpointChanged) {
            if (old.authorizedKeyId != null) {
              await _store.setApiKey(old.id, '');
              next = next.copyWith(
                authorizedAccountId: '',
                authorizedAccountName: '',
              );
            }
            next = next.copyWith(enabled: false, keyVerified: false);
          } else if (updated.enabled && !old.enabled) {
            await _verify(updated, await _store.getApiKey(old.id) ?? '');
            next = next.copyWith(keyVerified: true);
          } else {
            next = next.copyWith(keyVerified: old.keyVerified);
          }
        }
        await _replace(next);
      });

  Future<void> _replace(AiProviderConfig updated) async {
    final current = state.value ?? const <AiProviderConfig>[];
    await _persist([for (final p in current) p.id == updated.id ? updated : p]);
  }

  /// Applies a verified browser authorization to the existing single provider
  /// store. A failed metadata save restores the previous inference credential.
  Future<String> connectBeeBridgeAccount(
    BeeBridgeAuthorizationResult result,
  ) async {
    if (!AppConfig.communityEdition || AppConfig.serverWorkspace) {
      throw StateError('Account authorization is local-workspace only');
    }
    if (result.apiKey.trim().isEmpty || result.accountId.trim().isEmpty) {
      throw const FormatException('Incomplete authorization result');
    }
    final catalog = await ref.read(modelCatalogProvider.future);
    if (!ref.mounted) throw StateError('Configuration scope changed');
    final entry = catalog.providers.firstWhere((p) => p.id == 'beebridge');
    final current = state.value ?? const <AiProviderConfig>[];
    final existing =
        current.where((p) => p.catalogId == 'beebridge').firstOrNull;
    final provider = existing ??
        AiProviderConfig(id: _uuid.v4(), name: entry.name, catalogId: entry.id);
    return ModelServiceUsage.change('provider:${provider.id}', () async {
      final seen = <String>{};
      final connected = provider.copyWith(
        baseUrl: result.apiBase,
        keyVerified: true,
        authorizedKeyId: result.keyId,
        customHeaders: const {},
        imageGenerationBaseUrl: '',
        imageEditBaseUrl: '',
        enabled: true,
        authorizedAccountId: result.accountId,
        authorizedAccountName:
            result.accountName.trim().isEmpty ? '蜂桥账号' : result.accountName,
        // Do not retain models belonging to the previously authorized account.
        models: [
          for (final model in result.models)
            if (model.modelId.trim().isNotEmpty && seen.add(model.modelId))
              AiModelConfig(
                id: _uuid.v4(),
                modelId: model.modelId,
                displayName: model.displayName,
                groupName: model.groupName,
                capabilities: model.capabilities,
              ),
        ],
      );
      final next = [
        for (final p in current) p.id == provider.id ? connected : p,
        if (existing == null) connected,
      ];
      await _store.saveBeeBridgeConfiguration(next, connected, result.apiKey);
      if (ref.mounted) state = AsyncData(next);
      return provider.id;
    });
  }

  /// 未启用->启用这一跳变会把它挪到列表最前面（[ProviderOrderNotifier.
  /// moveToFront]，照抄 Cherry Studio 的行为）；重复启用（本来就是 enabled
  /// 再设一次 true）或者关闭都不触发挪位，维持用户当前手动排好的顺序。
  Future<void> setProviderEnabled(
    String providerId,
    bool enabled,
  ) =>
      ModelServiceUsage.change('provider:$providerId', () async {
        final provider =
            state.requireValue.firstWhere((p) => p.id == providerId);
        if (provider.enabled == enabled) return;
        if (_local && enabled) {
          await _verify(provider, await _store.getApiKey(providerId) ?? '');
        }
        final current =
            state.requireValue.firstWhere((p) => p.id == providerId);
        await _replace(
          current.copyWith(
            enabled: enabled,
            keyVerified: _local && enabled || current.keyVerified,
          ),
        );
        if (enabled)
          await ref
              .read(providerOrderProvider.notifier)
              .moveToFront(providerId);
      });

  Future<void> addModel(String providerId, AiModelConfig model) async {
    final current = state.value ?? const <AiProviderConfig>[];
    await _persist([
      for (final p in current)
        p.id == providerId ? p.copyWith(models: [...p.models, model]) : p,
    ]);
  }

  /// 「获取模型列表」批量添加：一次性 persist，避免逐条 addModel 连续写盘。
  /// 按 [AiModelConfig.modelId] 去重——已经在本地列表里的模型标识直接跳过，
  /// 不产生重复条目。
  Future<void> addModels(String providerId, List<AiModelConfig> models) async {
    if (models.isEmpty) return;
    final current = state.value ?? const <AiProviderConfig>[];
    await _persist([
      for (final p in current)
        if (p.id == providerId)
          p.copyWith(
            models: [
              ...p.models,
              for (final model in models)
                if (!p.models.any((m) => m.modelId == model.modelId)) model,
            ],
          )
        else
          p,
    ]);
  }

  /// Only a complete, successful user-requested catalog may remove stale rows.
  /// Keep the current objects so user names, order and model options survive.
  Future<void> retainAvailableModels(
    AiProviderConfig expected,
    Set<String> availableIds,
    String expectedScope,
  ) async {
    if (!ref.mounted) return;
    final current = state.value ?? const <AiProviderConfig>[];
    final matches = current.where((p) => p.id == expected.id);
    if (matches.isEmpty) return;
    final provider = matches.first;
    if (provider.baseUrl != expected.baseUrl ||
        provider.catalogId != expected.catalogId) {
      return;
    }
    final kept = provider.models
        .where((model) => availableIds.contains(model.modelId))
        .toList();
    if (kept.length == provider.models.length) return;
    final next = [
      for (final p in current)
        p.id == provider.id ? p.copyWith(models: kept) : p,
    ];
    // The store rechecks the captured account/tenant before writing preferences.
    final saved = await _store.saveManagedSetup(next, expectedScope);
    if (ref.mounted && saved) state = AsyncData(next);
  }

  Future<void> updateModel(String providerId, AiModelConfig model) async {
    final current = state.value ?? const <AiProviderConfig>[];
    await _persist([
      for (final p in current)
        if (p.id == providerId)
          p.copyWith(
            models: [for (final m in p.models) m.id == model.id ? model : m],
          )
        else
          p,
    ]);
  }

  Future<void> removeModel(String providerId, String modelId) async {
    final current = state.value ?? const <AiProviderConfig>[];
    await _persist([
      for (final p in current)
        if (p.id == providerId)
          p.copyWith(models: p.models.where((m) => m.id != modelId).toList())
        else
          p,
    ]);
  }

  Future<void> setApiKey(
    String providerId,
    String apiKey,
  ) =>
      ModelServiceUsage.change('provider:$providerId', () async {
        final token = await const SessionService().getToken();
        final previous =
            state.requireValue.firstWhere((p) => p.id == providerId);
        if (_local &&
            (previous.enabled ||
                previous.keyVerified ||
                previous.authorizedKeyId != null)) {
          // Disable the old route before replacing its credential, even if the app exits mid-save.
          await _replace(
            previous.copyWith(
              enabled: false,
              keyVerified: false,
              authorizedAccountId: '',
              authorizedAccountName: '',
            ),
          );
        }
        await _store.setApiKey(providerId, apiKey);
        if (_local && apiKey.trim().isNotEmpty) {
          final verified = await _verify(previous, apiKey);
          final providers = state.value ?? const <AiProviderConfig>[];
          final catalog = await ref.read(modelCatalogProvider.future);
          for (final provider in providers.where((p) => p.id == providerId)) {
            var models = [...provider.models];
            bool isText(AiModelConfig m) =>
                classifyModelId(m.modelId) == ModelModality.text;
            final defaults = catalog
                .modelsFor(provider.catalogId ?? '')
                .where((m) => classifyModelId(m.modelId) == ModelModality.text);
            final firstAvailable =
                verified.firstTextModel ?? defaults.firstOrNull?.modelId;
            if (!models.any(isText) && firstAvailable != null) {
              models.add(
                AiModelConfig(
                  id: _uuid.v4(),
                  modelId: firstAvailable,
                  displayName: defaults
                          .where((m) => m.modelId == firstAvailable)
                          .firstOrNull
                          ?.displayName ??
                      firstAvailable,
                ),
              );
            }
            final firstText = models.where(isText).firstOrNull;
            if (firstText != null &&
                !models.any((m) => isText(m) && m.enabled)) {
              models = [
                for (final m in models)
                  m.id == firstText.id ? m.copyWith(enabled: true) : m,
              ];
            }
            // A verified key enables the provider. Optional discovery
            // must not turn a successful credential write into a save failure.
            await _replace(
              provider.copyWith(
                  enabled: true, keyVerified: true, models: models),
            );
            if (!models.any(isText)) {
              ProviderModelFetchResult discovered;
              try {
                discovered = await ref.read(providerModelFetcherProvider).fetch(
                      endpointType: catalog.endpointTypeFor(provider),
                      baseUrl: provider.baseUrl,
                      apiKey: apiKey,
                      customHeaders: provider.customHeaders,
                      catalogId: provider.catalogId,
                    );
              } catch (_) {
                discovered = const ProviderModelFetchResult.fail('获取模型列表失败');
              }
              if (!ref.mounted) return;
              final textModels = discovered.models.where(
                (m) => classifyModelId(m.modelId) == ModelModality.text,
              );
              if (textModels.isNotEmpty) {
                final model = textModels.first;
                final current = (state.value ?? const <AiProviderConfig>[])
                    .where((p) => p.id == providerId)
                    .firstOrNull;
                if (current == null || current.baseUrl != provider.baseUrl)
                  return;
                await _replace(
                  current.copyWith(
                    models: [
                      ...current.models,
                      AiModelConfig(
                        id: _uuid.v4(),
                        modelId: model.modelId,
                        displayName: model.displayName,
                      ),
                    ],
                  ),
                );
                continue;
              }
              BotToast.showText(text: '密钥已保存，服务商已启用；未发现聊天模型，请获取模型列表或手动添加');
            }
          }
        }
        await _publishConfiguration(
          (state.value ?? const <AiProviderConfig>[])
              .where((p) => p.id == providerId)
              .toList(),
          token,
        );
      });

  Future<String?> readApiKey(String providerId) {
    return _store.getApiKey(providerId);
  }
}

/// 详情面板当前展示的对象：要么是已经落地的本地记录（[localId]），要么是
/// 用户刚点开、还没做任何配置动作的目录草稿（[catalogEntry]），二选一。
class ModelServiceSelection {
  const ModelServiceSelection.local(String id)
      : localId = id,
        catalogEntry = null;

  const ModelServiceSelection.draft(CatalogProviderEntry entry)
      : localId = null,
        catalogEntry = entry;

  final String? localId;
  final CatalogProviderEntry? catalogEntry;
}

/// 当前在设置页里选中查看/编辑的服务商（仅桌面端左右分栏布局使用）。
final selectedModelServiceSelectionProvider =
    StateProvider<ModelServiceSelection?>((ref) => null);
