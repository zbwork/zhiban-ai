import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../models/ai_model_config.dart';
import 'beebridge_authorization.dart';

/// Public, build-time registration data. Never contains a client secret.
/// Paths implement the proposed contract; keep disabled until BeeBridge agrees.
class BeeBridgeOAuthConfig {
  BeeBridgeOAuthConfig({
    required this.issuer,
    required this.clientId,
    required this.apiBase,
  }) {
    if (!_https(issuer) ||
        issuer.path.isNotEmpty && issuer.path != '/' ||
        issuer.hasQuery ||
        !_https(apiBase) ||
        apiBase.hasQuery ||
        clientId.trim().isEmpty) {
      throw const FormatException('Invalid BeeBridge registration');
    }
  }

  final Uri issuer;
  final String clientId;
  final Uri apiBase;
  static const scope = 'profile:read models:read inference:credential';
  String get issuerId => issuer.origin;
  Uri get modelsUri => Uri.parse(
    '${apiBase.toString().replaceFirst(RegExp(r'/+$'), '')}/models',
  );

  static bool _https(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment;
}

/// Injectable transport for protocol tests. Production uses an isolated client,
/// without application interceptors, cookies, shared authorization, or redirects.
abstract class BeeBridgeOAuthTransport {
  Future<Map<String, dynamic>> request(
    Uri uri, {
    Map<String, String>? form,
    String? bearer,
  });
  void close();
}

class _HttpTransport implements BeeBridgeOAuthTransport {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);

  @override
  Future<Map<String, dynamic>> request(
    Uri uri, {
    Map<String, String>? form,
    String? bearer,
  }) async {
    if (!BeeBridgeOAuthConfig._https(uri)) throw const BeeBridgeOAuthFailure();
    try {
      return await _request(
        uri,
        form: form,
        bearer: bearer,
      ).timeout(const Duration(seconds: 30));
    } catch (_) {
      // Network exceptions can contain URLs and credentials; never expose them.
      throw const BeeBridgeOAuthFailure();
    }
  }

  Future<Map<String, dynamic>> _request(
    Uri uri, {
    Map<String, String>? form,
    String? bearer,
  }) async {
    final request = await _client.openUrl(form == null ? 'GET' : 'POST', uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (bearer != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    }
    if (form != null) {
      request.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      request.write(Uri(queryParameters: form).query);
    }
    final response = await request.close();
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw const BeeBridgeOAuthFailure();
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 1024 * 1024) {
        throw const BeeBridgeOAuthFailure();
      }
      bytes.addAll(chunk);
    }
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) throw const BeeBridgeOAuthFailure();
    return decoded;
  }

  @override
  void close() => _client.close(force: true);
}

/// Deliberately contains no remote exception text or credential material.
class BeeBridgeOAuthFailure implements Exception {
  const BeeBridgeOAuthFailure();
  @override
  String toString() => 'BeeBridge authorization did not complete';
}

class PkceBeeBridgeAuthorization implements BeeBridgeAuthorization {
  PkceBeeBridgeAuthorization(
    this.config, {
    BeeBridgeOAuthTransport Function()? transportFactory,
    this.timeout = const Duration(minutes: 5),
  }) : _transportFactory = transportFactory ?? _HttpTransport.new;

  final BeeBridgeOAuthConfig config;
  final BeeBridgeOAuthTransport Function() _transportFactory;
  final Duration timeout;

  @override
  Future<BeeBridgeAuthorizationAttempt> begin() async {
    // IPv4 loopback only, ephemeral port; never listen on all interfaces.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      return _PkceAttempt(config, server, _transportFactory(), timeout);
    } catch (_) {
      await server.close(force: true);
      rethrow;
    }
  }
}

class _PkceAttempt implements BeeBridgeAuthorizationAttempt {
  _PkceAttempt(this.config, this.server, this.transport, Duration timeout) {
    // Install an error observer before returning the attempt to its caller.
    unawaited(
      _completion.future.then<void>(
        (_) {},
        onError: (Object _, StackTrace __) {},
      ),
    );
    redirect = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: server.port,
      path: '/beebridge/callback',
    );
    authorizationUri = config.issuer
        .resolve('/oauth/authorize')
        .replace(
          queryParameters: {
            'response_type': 'code',
            'client_id': config.clientId,
            'redirect_uri': redirect.toString(),
            'scope': BeeBridgeOAuthConfig.scope,
            'state': _state,
            'code_challenge': base64Url
                .encode(sha256.convert(ascii.encode(_verifier)).bytes)
                .replaceAll('=', ''),
            'code_challenge_method': 'S256',
          },
        );
    _timer = Timer(timeout, cancel);
    server.listen(
      (request) => unawaited(_callback(request)),
      onError: (Object _) => cancel(),
    );
  }

  final BeeBridgeOAuthConfig config;
  final HttpServer server;
  final BeeBridgeOAuthTransport transport;
  final _completion = Completer<BeeBridgeAuthorizationResult>();
  String _state = _random();
  String _verifier = _random();
  late final Uri redirect;
  @override
  late final Uri authorizationUri;
  Timer? _timer;
  bool _consumed = false;
  bool _closed = false;

  static String _random() {
    final random = Random.secure();
    return base64Url
        .encode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  @override
  Future<BeeBridgeAuthorizationResult> get result => _completion.future;

  Future<void> _reply(HttpRequest request, int status, String message) async {
    try {
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.text;
      request.response.headers.set('Cache-Control', 'no-store');
      request.response.headers.set('Referrer-Policy', 'no-referrer');
      request.response.headers.set('X-Content-Type-Options', 'nosniff');
      request.response.headers.set(
        'Content-Security-Policy',
        "default-src 'none'; frame-ancestors 'none'",
      );
      request.response.write(message);
      await request.response.close();
    } catch (_) {
      /* A browser disconnect must not expose protocol errors. */
    }
  }

  Future<void> _callback(HttpRequest request) async {
    if (_closed || _consumed) {
      await _reply(request, 410, 'Authorization attempt no longer available.');
      return;
    }
    if (request.method != 'GET' ||
        request.uri.path != redirect.path ||
        (request.headers[HttpHeaders.hostHeader]?.length != 1 ||
            request.headers[HttpHeaders.hostHeader]!.single !=
                redirect.authority) ||
        request.uri.query.length > 8192) {
      await _reply(request, 400, 'Invalid callback.');
      return;
    }
    Map<String, List<String>> query;
    try {
      query = request.uri.queryParametersAll;
    } catch (_) {
      await _reply(request, 400, 'Invalid callback.');
      return;
    }
    final states = query['state'];
    if (states == null || states.length != 1 || states.single != _state) {
      // An unrelated or forged callback must not consume the real attempt.
      await _reply(request, 400, 'Invalid callback.');
      return;
    }
    _consumed = true;
    final issuer = query['iss'];
    final codes = query['code'];
    if (issuer == null ||
        issuer.length != 1 ||
        issuer.single != config.issuerId ||
        query.containsKey('error') ||
        codes == null ||
        codes.length != 1 ||
        !_safe(codes.single, 4096)) {
      await _reply(
        request,
        400,
        'Authorization was not completed. Return to the app.',
      );
      cancel();
      return;
    }
    await _reply(
      request,
      200,
      'Callback received. Return to Zhiban to see the connection result.',
    );
    unawaited(server.close(force: true));
    try {
      _ensureActive();
      final token = await transport.request(
        config.issuer.resolve('/oauth/token'),
        form: {
          'grant_type': 'authorization_code',
          'code': codes.single,
          'client_id': config.clientId,
          'redirect_uri': redirect.toString(),
          'code_verifier': _verifier,
        },
      );
      _ensureActive();
      final accessToken = _string(token, 'access_token', 8192);
      if ((token['token_type'] as String?)?.toLowerCase() != 'bearer' ||
          token['expires_in'] is! num ||
          (token['expires_in'] as num) <= 0) {
        throw const BeeBridgeOAuthFailure();
      }
      final granted = (token['scope'] as String? ?? '').split(' ').toSet();
      if (!granted.containsAll(BeeBridgeOAuthConfig.scope.split(' '))) {
        throw const BeeBridgeOAuthFailure();
      }
      final account = await transport.request(
        config.issuer.resolve('/oauth/userinfo'),
        bearer: accessToken,
      );
      _ensureActive();
      final accountId = _string(account, 'sub', 256);
      final credential = await transport.request(
        config.issuer.resolve('/api/integrations/zhiban/credential'),
        bearer: accessToken,
        form: {'client_id': config.clientId},
      );
      _ensureActive();
      if (_string(credential, 'account_id', 256) != accountId) {
        throw const BeeBridgeOAuthFailure();
      }
      final apiKey = _string(credential, 'api_key', 8192);
      final response = await transport.request(
        config.modelsUri,
        bearer: apiKey,
      );
      _ensureActive();
      final raw = response['data'];
      if (raw is! List || raw.isEmpty || raw.length > 2000) {
        throw const BeeBridgeOAuthFailure();
      }
      final models = <AiModelConfig>[];
      final seen = <String>{};
      for (final item in raw) {
        if (item is! Map<String, dynamic>) throw const BeeBridgeOAuthFailure();
        final id = _string(item, 'id', 256);
        if (seen.add(id)) {
          models.add(
            AiModelConfig(
              id: id,
              modelId: id,
              displayName:
                  item['name'] is String && _safe(item['name'] as String, 256)
                  ? item['name'] as String
                  : id,
            ),
          );
        }
      }
      _completion.complete(
        BeeBridgeAuthorizationResult(
          accountId: accountId,
          accountName:
              account['name'] is String && _safe(account['name'] as String, 256)
              ? account['name'] as String
              : '蜂桥账号',
          apiKey: apiKey,
          models: models,
        ),
      );
      _dispose();
    } catch (_) {
      cancel();
    }
  }

  static bool _safe(String value, int max) =>
      value.trim().isNotEmpty &&
      value.length <= max &&
      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value);
  static String _string(Map<String, dynamic> data, String key, int max) {
    final value = data[key];
    if (value is! String || !_safe(value, max)) {
      throw const BeeBridgeOAuthFailure();
    }
    return value;
  }

  void _ensureActive() {
    if (_closed) throw const BeeBridgeOAuthFailure();
  }

  void _dispose() {
    if (_closed) return;
    _closed = true;
    _state = '';
    _verifier = '';
    _timer?.cancel();
    transport.close();
    unawaited(server.close(force: true));
  }

  @override
  void cancel() {
    if (_closed) return;
    if (!_completion.isCompleted) {
      _completion.completeError(const BeeBridgeOAuthFailure());
    }
    _dispose();
  }
}
