import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/ai_model_config.dart';
import 'beebridge_oauth.dart';

/// Service boundary for the BeeBridge-owned browser authorization flow.
/// No endpoints are assumed until BeeBridge deploys the agreed contract.
final beeBridgeAuthorizationProvider = Provider<BeeBridgeAuthorization>((ref) {
  // Registration values are public. No secret belongs in an open-source app.
  const enabled = bool.fromEnvironment('BEEBRIDGE_OAUTH_ENABLED');
  const issuer = String.fromEnvironment('BEEBRIDGE_OAUTH_ISSUER');
  const clientId = String.fromEnvironment('BEEBRIDGE_OAUTH_CLIENT_ID');
  if (!enabled || issuer.isEmpty || clientId.isEmpty) {
    return const UnavailableBeeBridgeAuthorization();
  }
  try {
    return PkceBeeBridgeAuthorization(
      BeeBridgeOAuthConfig(
        issuer: Uri.parse(issuer),
        clientId: clientId,
        // Same trusted inference origin as the built-in BeeBridge catalog.
        apiBase: Uri.parse('https://api.airick.cn/v1'),
      ),
    );
  } on FormatException {
    return const UnavailableBeeBridgeAuthorization();
  }
});

abstract class BeeBridgeAuthorization {
  Future<BeeBridgeAuthorizationAttempt> begin();
}

abstract class BeeBridgeAuthorizationAttempt {
  /// HTTPS consent URL validated by the adapter against the BeeBridge origin.
  Uri get authorizationUri;

  /// Completes only after code/state/PKCE validation and model discovery.
  Future<BeeBridgeAuthorizationResult> get result;

  /// Idempotent: stop callback listening/polling and ignore late responses.
  void cancel();
}

class BeeBridgeAuthorizationResult {
  const BeeBridgeAuthorizationResult({
    required this.accountId,
    required this.accountName,
    required this.apiKey,
    required this.models,
  });

  final String accountId;
  final String accountName;

  /// A dedicated inference credential, never a website session or password.
  final String apiKey;
  final List<AiModelConfig> models;
}

class BeeBridgeAuthorizationUnavailable implements Exception {
  const BeeBridgeAuthorizationUnavailable();
}

class UnavailableBeeBridgeAuthorization implements BeeBridgeAuthorization {
  const UnavailableBeeBridgeAuthorization();

  @override
  Future<BeeBridgeAuthorizationAttempt> begin() async {
    throw const BeeBridgeAuthorizationUnavailable();
  }
}
