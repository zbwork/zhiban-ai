import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../models/ai_model_config.dart';
import 'beebridge_authorization.dart';
import 'local_api_key_file_store.dart';

/// Public, build-time registration data. Never contains a client secret.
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
        apiBase.path != '/v1' ||
        clientId.trim().isEmpty) {
      throw const FormatException('Invalid BeeBridge registration');
    }
  }

  final Uri issuer;
  final String clientId;
  final Uri apiBase;
  static const scope = 'profile:read usage:read api_key:read';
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
    } on BeeBridgeOAuthFailure {
      rethrow;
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
      throw BeeBridgeOAuthFailure(status: response.statusCode);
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
  const BeeBridgeOAuthFailure({this.status, this.message});
  final int? status;
  final String? message;
  @override
  String toString() => 'BeeBridge authorization did not complete';
}

class BeeBridgeAuthorizationTimedOut extends BeeBridgeOAuthFailure {
  const BeeBridgeAuthorizationTimedOut();
}

class BeeBridgeConsentDeclined extends BeeBridgeOAuthFailure {
  const BeeBridgeConsentDeclined();
}

class PkceBeeBridgeAuthorization implements BeeBridgeAuthorization {
  PkceBeeBridgeAuthorization(
    this.config, {
    BeeBridgeOAuthTransport Function()? transportFactory,
    LocalApiKeyFileStore fileStore = const LocalApiKeyFileStore(),
    this.timeout = const Duration(minutes: 5),
  }) : _storage = fileStore,
       _transportFactory = transportFactory ?? _HttpTransport.new;

  final BeeBridgeOAuthConfig config;
  final BeeBridgeOAuthTransport Function() _transportFactory;
  final Duration timeout;

  final LocalApiKeyFileStore _storage;
  String get _sessionKey =>
      'community-local.beebridge.session.${config.issuerId}.${config.clientId}.${config.apiBase}';
  _PkceAttempt? _active;
  int _revision = 0;

  void dispose() {
    _revision++;
    _active?.cancel();
  }

  Future<BeeBridgeSession?> _storedSession() async {
    final raw = await _storage.read(_sessionKey);
    if (raw == null) return null;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final expiresAt =
        DateTime.fromMillisecondsSinceEpoch(data['expires'] as int);
    if (!expiresAt.isAfter(DateTime.now())) {
      await _storage.delete(_sessionKey);
      return null;
    }
    return BeeBridgeSession(
        data['id'] as String,
        data['name'] as String,
        data['pat'] as String,
        Set<String>.from(data['scopes'] as List),
        expiresAt);
  }

  @override
  Future<BeeBridgeSession?> restore() async {
    final session = await _storedSession();
    if (session == null) return null;
    // Reconfirm the identity before showing a restored connection.
    try {
      final profile = await _withTransport((t) => _profile(t, session.pat));
      if (profile.id != session.accountId) throw const BeeBridgeOAuthFailure();
      return session;
    } on BeeBridgeOAuthFailure catch (e) {
      if (e.status != 401) rethrow;
      await _storage.delete(_sessionKey);
      return null;
    }
  }

  @override
  Future<String?> accountBalance(String accountId) async {
    final session = await _storedSession();
    if (session == null || session.accountId != accountId) return null;
    return _withTransport((t) async {
      final profile = _data(await t.request(config.apiBase.resolve('/api/user/self'),
          bearer: session.pat));
      if (profile['id']?.toString() != accountId) return null;
      final status = _data(await t.request(config.apiBase.resolve('/api/status')));
      final quota = profile['quota'];
      final unit = status['quota_per_unit'];
      if (quota is! num || unit is! num || unit <= 0) {
        throw const BeeBridgeOAuthFailure();
      }
      // The server specifies quota units per USD; always label that currency
      // explicitly, independent of the console's local display preference.
      final dollars = quota / unit;
      if (!dollars.isFinite) throw const BeeBridgeOAuthFailure();
      final absolute = dollars.abs();
      final precision = absolute > 0 && absolute < 1 ? 4 : 2;
      final amount = absolute.toStringAsFixed(precision);
      if (absolute > 0 && double.parse(amount) == 0) {
        return dollars < 0 ? '>-\$0.0001' : '<\$0.0001';
      }
      return '${dollars < 0 ? '-' : ''}\$$amount';
    });
  }

  Future<void> _remember(BeeBridgeSession session) => _storage.write(
      _sessionKey,
      jsonEncode({
        'id': session.accountId,
        'name': session.name,
        'pat': session.pat,
        'scopes': session.scopes.toList(),
        'expires': session.expiresAt.millisecondsSinceEpoch
      }));

  Future<T> _withTransport<T>(
      Future<T> Function(BeeBridgeOAuthTransport) run) async {
    final transport = _transportFactory();
    try {
      return await run(transport);
    } finally {
      transport.close();
    }
  }

  static Map<String, dynamic> _data(Map<String, dynamic> response) {
    if (response['success'] != true ||
        response['data'] is! Map<String, dynamic>) {
      throw const BeeBridgeOAuthFailure();
    }
    return response['data'] as Map<String, dynamic>;
  }

  Future<({String id, String name})> _profile(
      BeeBridgeOAuthTransport t, String pat) async {
    final data = _data(
        await t.request(config.apiBase.resolve('/api/user/self'), bearer: pat));
    final id = data['id'];
    if (id is! int || id <= 0) throw const BeeBridgeOAuthFailure();
    final name = [data['display_name'], data['username']]
        .whereType<String>()
        .where((s) => s.trim().isNotEmpty)
        .firstOrNull;
    return (id: id.toString(), name: name ?? '蜂桥账号');
  }

  @override
  Future<List<BeeBridgeKey>> listKeys(BeeBridgeSession session) =>
      _withTransport((t) async {
        final keys = <BeeBridgeKey>[];
        final seen = <int>{};
        for (var page = 1;; page++) {
          final uri = config.apiBase
              .resolve('/api/token/')
              .replace(queryParameters: {'p': '$page', 'page_size': '100'});
          final data = _data(await t.request(uri, bearer: session.pat));
          final items = data['items'] as List;
          final total = data['total'] as int;
          for (final item in items.cast<Map<String, dynamic>>()) {
            final id = item['id'] as int;
            if (id <= 0 || !seen.add(id)) throw const BeeBridgeOAuthFailure();
            final expiry = item['expired_time'] as int?;
            if (item['status'] == 1 &&
                (expiry == null ||
                    expiry == -1 ||
                    expiry > DateTime.now().millisecondsSinceEpoch ~/ 1000)) {
              keys.add(BeeBridgeKey(
                  id,
                  item['name'] as String? ?? '',
                  item['group'] as String? ?? '',
                  item['unlimited_quota'] == true
                      ? '不限额度'
                      : '剩余额度 ${item['remain_quota'] ?? 0}'));
            }
          }
          if (items.isEmpty || seen.length >= total) return keys;
        }
      });

  @override
  Future<BeeBridgeAuthorizationResult> configure(
          BeeBridgeSession session, int keyId) =>
      _withTransport((t) async {
        if (!session.scopes.contains('api_key:reveal') || keyId <= 0) {
          throw const BeeBridgeOAuthFailure();
        }
        final data = _data(await t.request(
            config.apiBase.resolve('/api/token/$keyId/key'),
            bearer: session.pat,
            form: {}));
        final raw = _PkceAttempt._string(data, 'key', 8192)
            .replaceFirst(RegExp(r'^(sk-)+'), '');
        if (raw.isEmpty ||
            raw.contains('*') ||
            raw.startsWith('nap_') ||
            RegExp(r'\s').hasMatch(raw)) {
          throw const BeeBridgeOAuthFailure();
        }
        final key = 'sk-$raw';
        final response = await t.request(config.modelsUri, bearer: key);
        final models = <AiModelConfig>[];
        final seen = <String>{};
        for (final item
            in (response['data'] as List).cast<Map<String, dynamic>>()) {
          final id = _PkceAttempt._string(item, 'id', 256);
          if (seen.add(id)) {
            models.add(AiModelConfig(
                id: id,
                modelId: id,
                displayName: item['name'] as String? ?? id));
          }
        }
        if (models.isEmpty) {
          throw const BeeBridgeOAuthFailure(message: '此 Key 没有可用模型，请重新选择。');
        }
        return BeeBridgeAuthorizationResult(
            accountId: session.accountId,
            accountName: session.name,
            apiBase: config.apiBase.toString(),
            keyId: keyId,
            apiKey: key,
            models: models);
      });

  @override
  Future<BeeBridgeAuthorizationAttempt> begin(
      {BeeBridgeSession? upgrade}) async {
    dispose();
    final revision = _revision;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (revision != _revision) {
      await server.close(force: true);
      throw const BeeBridgeOAuthFailure();
    }
    final attempt = _PkceAttempt(
        this, config, server, _transportFactory(), timeout, upgrade);
    _active = attempt;
    try {
      await attempt.prepare();
      return attempt;
    } catch (_) {
      attempt.cancel();
      rethrow;
    }
  }
}

class _PkceAttempt implements BeeBridgeAuthorizationAttempt {
  _PkceAttempt(this.owner, this.config, this.server, this.transport,
      Duration timeout, this.upgrade) {
    unawaited(_completion.future
        .then<void>((_) {}, onError: (Object _, StackTrace __) {}));
    redirect = Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: server.port,
        path: '/beebridge/callback');
    _timer = Timer(timeout, () => _abort(const BeeBridgeAuthorizationTimedOut()));
    server.listen((request) => unawaited(_callback(request)),
        onError: (Object _) => cancel());
  }

  final PkceBeeBridgeAuthorization owner;
  final BeeBridgeSession? upgrade;
  Future<void> prepare() async {
    final params = {
      'response_type': 'code',
      'client_id': config.clientId,
      'redirect_uri': redirect.toString(),
      'scope': upgrade == null ? BeeBridgeOAuthConfig.scope : 'api_key:reveal',
      'state': _state,
      'code_challenge': base64Url
          .encode(sha256.convert(ascii.encode(_verifier)).bytes)
          .replaceAll('=', ''),
      'code_challenge_method': 'S256'
    };
    if (upgrade == null) {
      authorizationUri = config.issuer
          .resolve('/oauth/authorize')
          .replace(queryParameters: params);
    } else {
      final response = await transport.request(
          config.issuer.resolve('/oauth/authorize/upgrade'),
          bearer: upgrade!.pat,
          form: params);
      _ensureActive();
      final uri = Uri.parse(_string(response, 'authorization_url', 4096));
      if (!BeeBridgeOAuthConfig._https(uri) ||
          uri.origin != config.issuerId ||
          uri.path != '/oauth/consent' ||
          uri.queryParametersAll.length != 1 ||
          uri.queryParametersAll['request_id']?.length != 1 ||
          !RegExp(r'^[A-Za-z0-9_-]{43}$')
              .hasMatch(uri.queryParameters['request_id'] ?? '')) {
        throw const BeeBridgeOAuthFailure();
      }
      authorizationUri = uri;
    }
  }

  final BeeBridgeOAuthConfig config;
  final HttpServer server;
  final BeeBridgeOAuthTransport transport;
  final _completion = Completer<BeeBridgeSession>();
  String _state = _random();
  String _verifier = _random();
  @override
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
  Future<BeeBridgeSession> get result => _completion.future;

  Future<void> _reply(HttpRequest request, int status, String message) async {
    try {
      request.response.statusCode = status;
      request.response.headers.contentType =
          ContentType('text', 'plain', charset: 'utf-8');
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
    final issuer = query['iss'];
    final codes = query['code'];
    final errors = query['error'];
    final values = codes ?? errors;
    if (issuer?.length != 1 ||
        issuer!.single != config.issuerId ||
        (codes == null) == (errors == null) ||
        values?.length != 1 ||
        !_safe(values!.single, 4096)) {
      await _reply(request, 400, 'Invalid callback.');
      return;
    }
    _consumed = true;
    await _reply(
      request,
      200,
      '已收到蜂桥授权结果，可以关闭此页面并返回 ReadyAgent。',
    );
    unawaited(server.close(force: true));
    try {
      _ensureActive();
      if (errors != null) {
        if (errors.single == 'access_denied') throw const BeeBridgeConsentDeclined();
        throw const BeeBridgeOAuthFailure(message: '蜂桥未完成授权，请重新连接。');
      }
      final token = await transport.request(
        config.issuer.resolve('/oauth/token'),
        form: {
          'grant_type': 'authorization_code',
          'code': codes!.single,
          if (upgrade != null) 'existing_access_token': upgrade!.pat,
          'client_id': config.clientId,
          'redirect_uri': redirect.toString(),
          'code_verifier': _verifier,
        },
      );
      _ensureActive();
      final accessToken = _string(token, 'access_token', 8192);
      if ((token['token_type'] as String?)?.toLowerCase() != 'bearer' ||
          token['expires_in'] is! int ||
          (token['expires_in'] as int) <= 0) {
        throw const BeeBridgeOAuthFailure();
      }
      final granted = (token['scope'] as String? ?? '').split(' ').toSet();
      if (!granted.containsAll(BeeBridgeOAuthConfig.scope.split(' '))) {
        throw const BeeBridgeOAuthFailure();
      }
      if (!accessToken.startsWith('nap_') ||
          (upgrade != null &&
              (upgrade!.pat != accessToken ||
                  !granted.contains('api_key:reveal')))) {
        throw const BeeBridgeOAuthFailure();
      }
      final profile = await owner._profile(transport, accessToken);
      _ensureActive();
      if (upgrade != null && upgrade!.accountId != profile.id) {
        throw const BeeBridgeOAuthFailure();
      }
      final session = BeeBridgeSession(
          profile.id,
          profile.name,
          accessToken,
          granted,
          upgrade?.expiresAt ??
              DateTime.now()
                  .add(Duration(seconds: token['expires_in'] as int)));
      await owner._remember(session);
      _ensureActive();
      _completion.complete(session);
      _dispose();
    } catch (error) {
      if (!_completion.isCompleted) {
        _completion.completeError(error is BeeBridgeOAuthFailure
            ? error
            : const BeeBridgeOAuthFailure());
      }
      _dispose();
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
  void cancel() => _abort(const BeeBridgeOAuthFailure());

  void _abort(BeeBridgeOAuthFailure reason) {
    if (_closed) return;
    if (!_completion.isCompleted) {
      _completion.completeError(reason);
    }
    _dispose();
  }
}
