import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/ai_provider_config.dart';
import '../services/provider_balance.dart';
import '../services/beebridge_authorization.dart';
import '../services/beebridge_oauth.dart' show BeeBridgeOAuthFailure;
import 'model_service_providers.dart';

class BalanceStatus {
  const BalanceStatus(this.label, {this.reading, this.updated});
  final String label;
  final BalanceReading? reading;
  final DateTime? updated;
}

// Keep the previous successful reading only for the exact configuration and
// only while this workspace is watching it.
class _BalanceCache {
  BalanceStatus? last;
}

final _cache = Provider.autoDispose
    .family<_BalanceCache, AiProviderConfig>((ref, config) => _BalanceCache());

final providerBalanceProvider = FutureProvider.autoDispose
    .family<BalanceStatus, AiProviderConfig>((ref, config) async {
  final cache = ref.watch(_cache(config));
  final store = ref.watch(modelServiceStoreProvider);
  final catalog = await ref.watch(modelCatalogProvider.future);
  if (!ref.mounted || !config.enabled) return const BalanceStatus('已关闭');
  final entry =
      catalog.providers.where((e) => e.id == config.catalogId).firstOrNull;
  final uri = ProviderBalance.endpoint(config, entry);
  if (uri == null) {
    final host = Uri.tryParse(config.baseUrl)?.host;
    if (const {'ollama', 'lmstudio', 'gpustack', 'ovms'}
            .contains(config.catalogId) &&
        const {'127.0.0.1', '::1', 'localhost'}.contains(host)) {
      return const BalanceStatus('本地服务');
    }
    return const BalanceStatus('官网查看');
  }
  final account =
      config.catalogId == 'beebridge' && config.authorizedAccountId.isNotEmpty
          ? ref.watch(beeBridgeAuthorizationProvider)
          : null;
  final cancel = CancelToken();
  final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 10)));
  final refresh = Timer(const Duration(minutes: 5), ref.invalidateSelf);
  ref.onDispose(() {
    refresh.cancel();
    cancel.cancel();
    dio.close(force: true);
  });
  try {
    final BalanceReading reading;
    if (account != null) {
      final amount = await account.accountBalance(config.authorizedAccountId);
      if (amount == null) {
        if (ref.mounted) cache.last = null;
        return const BalanceStatus('需重新连接');
      }
      reading = (amount: amount, kind: '账户余额');
    } else {
      final key = (await store.getApiKey(config.id))?.trim();
      if (!ref.mounted || key == null || key.isEmpty) {
        return const BalanceStatus('需要密钥');
      }
      reading = await ProviderBalance.fetch(dio, config, uri, key, cancel);
    }
    final result = BalanceStatus('', reading: reading, updated: DateTime.now());
    if (ref.mounted) cache.last = result;
    return result;
  } on BeeBridgeOAuthFailure catch (e) {
    if (e.status == 401 || e.status == 403) {
      if (ref.mounted) cache.last = null;
      return BalanceStatus(e.status == 401 ? '需重新连接' : '需查询权限');
    }
  } on DioException catch (e) {
    if (e.response?.statusCode == 401 || e.response?.statusCode == 403) {
      if (ref.mounted) cache.last = null;
      return const BalanceStatus('需查询权限');
    }
  } catch (_) {
    // Incomplete data and transport failures must never become a zero balance.
  }
  return BalanceStatus('暂未更新',
      reading: cache.last?.reading, updated: cache.last?.updated);
});
