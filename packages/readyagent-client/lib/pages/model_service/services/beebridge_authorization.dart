import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/ai_model_config.dart';
import 'beebridge_oauth.dart';

final beeBridgeAuthorizationProvider = Provider<BeeBridgeAuthorization>((ref) {
  const enabled =
      bool.fromEnvironment('BEEBRIDGE_OAUTH_ENABLED', defaultValue: true);
  const issuer = String.fromEnvironment('BEEBRIDGE_OAUTH_ISSUER',
      defaultValue: 'https://beeaicloud.com');
  // Registered by BeeBridge independently of the desktop product name.
  const clientId = String.fromEnvironment('BEEBRIDGE_OAUTH_CLIENT_ID',
      defaultValue: 'zhiban-desktop');
  const apiBase = String.fromEnvironment('BEEBRIDGE_OAUTH_API_BASE',
      defaultValue: 'https://api.beeaicloud.com/v1');
  if (!enabled) return const UnavailableBeeBridgeAuthorization();
  try {
    final service = PkceBeeBridgeAuthorization(BeeBridgeOAuthConfig(
        issuer: Uri.parse(issuer),
        clientId: clientId,
        apiBase: Uri.parse(apiBase)));
    ref.onDispose(service.dispose);
    return service;
  } on FormatException {
    return const UnavailableBeeBridgeAuthorization();
  }
});

abstract class BeeBridgeAuthorization {
  Future<BeeBridgeSession?> restore();
  Future<String?> accountBalance(String accountId);
  Future<BeeBridgeAuthorizationAttempt> begin({BeeBridgeSession? upgrade});
  Future<List<BeeBridgeKey>> listKeys(BeeBridgeSession session);
  Future<BeeBridgeAuthorizationResult> configure(
      BeeBridgeSession session, int keyId);
}

abstract class BeeBridgeAuthorizationAttempt {
  Uri get authorizationUri;
  Uri get redirect;
  Future<BeeBridgeSession> get result;
  void cancel();
}

class BeeBridgeSession {
  const BeeBridgeSession(
      this.accountId, this.name, this.pat, this.scopes, this.expiresAt);
  final String accountId;
  final String name;
  final String pat;
  final Set<String> scopes;
  final DateTime expiresAt;
}

class BeeBridgeKey {
  const BeeBridgeKey(this.id, this.name, this.group, this.quota);
  final int id;
  final String name;
  final String group;
  final String quota;
}

class BeeBridgeAuthorizationResult {
  const BeeBridgeAuthorizationResult({
    required this.accountId,
    required this.accountName,
    required this.keyId,
    required this.apiBase,
    required this.apiKey,
    required this.models,
  });
  final String accountId;
  final String accountName;
  final int keyId;
  final String apiBase;
  final String apiKey;
  final List<AiModelConfig> models;
}

class BeeBridgeAuthorizationUnavailable implements Exception {
  const BeeBridgeAuthorizationUnavailable();
}

class UnavailableBeeBridgeAuthorization implements BeeBridgeAuthorization {
  const UnavailableBeeBridgeAuthorization();
  @override
  Future<BeeBridgeSession?> restore() async => null;
  @override
  Future<String?> accountBalance(String accountId) async => null;
  @override
  Future<BeeBridgeAuthorizationAttempt> begin(
          {BeeBridgeSession? upgrade}) async =>
      throw const BeeBridgeAuthorizationUnavailable();
  @override
  Future<List<BeeBridgeKey>> listKeys(BeeBridgeSession session) async =>
      throw const BeeBridgeAuthorizationUnavailable();
  @override
  Future<BeeBridgeAuthorizationResult> configure(
          BeeBridgeSession session, int keyId) async =>
      throw const BeeBridgeAuthorizationUnavailable();
}
