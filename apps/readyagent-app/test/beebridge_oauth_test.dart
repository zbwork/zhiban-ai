import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/pages/model_service/services/local_api_key_file_store.dart';
import 'package:readyagent_client/pages/model_service/services/beebridge_authorization.dart';
import 'package:readyagent_client/pages/model_service/services/beebridge_oauth.dart';

class FakeTransport implements BeeBridgeOAuthTransport {
  final calls = <({Uri uri, Map<String, String>? form, String? bearer})>[];
  bool closed = false;
  bool revoked = false;
  final overrides = <String, Map<String, dynamic>>{};
  String? failAt;
  Map<String, dynamic>? tokenOverride;
  Completer<Map<String, dynamic>>? delayedToken;
  @override
  Future<Map<String, dynamic>> request(Uri uri,
      {Map<String, String>? form, String? bearer}) async {
    calls.add((uri: uri, form: form, bearer: bearer));
    if (revoked && uri.path == '/api/user/self') {
      throw const BeeBridgeOAuthFailure(status: 401);
    }
    if (uri.path == failAt) throw StateError('sensitive-fixture-do-not-expose');
    if (overrides.containsKey(uri.path)) return overrides[uri.path]!;
    return switch (uri.path) {
      '/oauth/token' => delayedToken != null
          ? await delayedToken!.future
          : tokenOverride ??
              {
                'access_token': 'nap_fixture',
                'token_type': 'Bearer',
                'expires_in': 300,
                'scope': BeeBridgeOAuthConfig.scope +
                    (form!.containsKey('existing_access_token')
                        ? ' api_key:reveal'
                        : ''),
              },
      '/api/user/self' => {
          'success': true,
          'data': {'id': 123, 'display_name': '测试账号'}
        },
      '/oauth/authorize/upgrade' => {
          'authorization_url':
              'https://accounts.example/oauth/consent?request_id=${'a' * 43}'
        },
      '/api/token/' => {
          'success': true,
          'data': {
            'total': 2,
            'items': [
              {'id': 42, 'name': 'fixture', 'status': 1, 'expired_time': -1},
              {'id': 2, 'name': 'disabled', 'status': 2}
            ]
          }
        },
      '/api/token/42/key' => {
          'success': true,
          'data': {'key': 'inference-fixture'}
        },
      '/v1/models' => {
          'data': [
            {'id': 'model-fixture'},
            {'id': 'model-fixture'}
          ]
        },
      _ => throw StateError('Unexpected endpoint'),
    };
  }

  @override
  void close() => closed = true;
}

final config = BeeBridgeOAuthConfig(
    issuer: Uri.parse('https://accounts.example'),
    clientId: 'public-client',
    apiBase: Uri.parse('https://inference.example/v1'));

Future<int> callback(BeeBridgeAuthorizationAttempt attempt,
    {Map<String, String>? query,
    String? path,
    Map<String, String>? authParams,
    String method = 'GET'}) async {
  final auth = authParams ?? attempt.authorizationUri.queryParameters;
  final redirect = Uri.parse(auth['redirect_uri']!);
  final client = HttpClient();
  try {
    final request = await client.openUrl(
        method,
        redirect.replace(
            path: path,
            queryParameters: query ??
                {
                  'state': auth['state']!,
                  'iss': config.issuerId,
                  'code': 'code-fixture',
                }));
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    client.close(force: true);
  }
}

void main() {
  late LocalApiKeyFileStore files;
  setUp(() async {
    final root = await Directory.systemTemp.createTemp('bee-session-test-');
    addTearDown(() => root.delete(recursive: true));
    files = LocalApiKeyFileStore(root: root);
  });
  test(
    'wallet uses the connected account and public USD conversion scale',
    () async {
      final fake = FakeTransport();
      final service = PkceBeeBridgeAuthorization(
        config,
        fileStore: files,
        transportFactory: () => fake,
      );
      await files.write(
        'community-local.beebridge.session.${config.issuerId}.${config.clientId}.${config.apiBase}',
        jsonEncode({
          'id': '123',
          'name': 'test',
          'pat': 'nap_fixture',
          'scopes': ['profile:read'],
          'expires': DateTime.now()
              .add(const Duration(minutes: 5))
              .millisecondsSinceEpoch,
        }),
      );
      expect(await service.accountBalance('another-account'), isNull);
      expect(fake.calls, isEmpty);
      fake.overrides['/api/user/self'] = {
        'success': true,
        'data': {'id': 123, 'quota': -7388},
      };
      fake.overrides['/api/status'] = {
        'success': true,
        'data': {'quota_per_unit': 500000},
      };
      expect(await service.accountBalance('123'), r'-$0.0148');
      expect(fake.calls.map((c) => c.bearer), ['nap_fixture', null]);
      fake.overrides['/api/status'] = {
        'success': true,
        'data': {'quota_per_unit': 0},
      };
      await expectLater(
        service.accountBalance('123'),
        throwsA(isA<BeeBridgeOAuthFailure>()),
      );
      fake.overrides['/api/user/self'] = {
        'success': true,
        'data': {'id': 456, 'quota': 99999},
      };
      expect(await service.accountBalance('123'), isNull);
    },
  );
  test('reject unsafe registration before any network activity', () {
    for (final issuer in [
      'http://accounts.example',
      'https://user:pass@accounts.example',
      'https://accounts.example/path',
      'https://accounts.example/#fragment'
    ]) {
      expect(
          () => BeeBridgeOAuthConfig(
              issuer: Uri.parse(issuer),
              clientId: 'id',
              apiBase: config.apiBase),
          throwsFormatException);
    }
  });

  test(
      'complete loopback PKCE exchange uses isolated tokens and one-time callback',
      () async {
    final transport = FakeTransport();
    final service =
        PkceBeeBridgeAuthorization(config, fileStore: files, transportFactory: () => transport);
    expect(await service.restore(), isNull);
    final attempt = await service.begin();
    addTearDown(attempt.cancel);
    final query = attempt.authorizationUri.queryParameters;
    final redirect = Uri.parse(query['redirect_uri']!);
    expect(redirect.host, '127.0.0.1');
    expect(redirect.port, greaterThan(0));
    expect(query['code_challenge_method'], 'S256');
    expect(query['state']!.length, greaterThanOrEqualTo(43));
    expect(query.containsKey('client_secret'), isFalse);
    expect(query.containsKey('code_verifier'), isFalse);
    expect(await callback(attempt, query: {'state': 'forged'}), 400);
    expect(
        await callback(attempt, query: {
          'state': query['state']!,
          'iss': 'https://other.example',
          'code': 'unused'
        }),
        400);
    expect(await callback(attempt, path: '/wrong'), 400);
    expect(await callback(attempt, method: 'POST'), 400);
    expect(transport.calls, isEmpty);
    expect(await callback(attempt), 200);
    final result = await attempt.result;
    expect(result.accountId, '123');
    final reopened = PkceBeeBridgeAuthorization(config, fileStore: files,
        transportFactory: () => transport);
    expect((await reopened.restore())!.accountId, '123');
    expect((await service.listKeys(result)).single.id, 42);
    expect(transport.calls.any((c) => c.uri.path.endsWith('/key')), isFalse);
    final upgrade = await service.begin(upgrade: result);
    final parameters = transport.calls.last.form!;
    expect(parameters['scope'], 'api_key:reveal');
    expect(parameters['state'], isNot(query['state']));
    expect(transport.calls.last.bearer, 'nap_fixture');
    await callback(upgrade, authParams: parameters);
    final upgraded = await upgrade.result;
    expect(upgraded.pat, result.pat);
    expect(upgraded.expiresAt, result.expiresAt);
    final imported = await service.configure(upgraded, 42);
    expect(imported.apiKey, 'sk-inference-fixture');
    expect(imported.models.single.modelId, 'model-fixture');
    expect(
        transport.calls
            .where((c) => c.uri.path == '/oauth/token')
            .last
            .form!['existing_access_token'],
        result.pat);
    final tokenCall = transport.calls.first;
    final verifier = tokenCall.form!['code_verifier']!;
    expect(
        base64Url
            .encode(sha256.convert(ascii.encode(verifier)).bytes)
            .replaceAll('=', ''),
        query['code_challenge']);
    expect(tokenCall.form!['redirect_uri'], redirect.toString());
    expect(tokenCall.bearer, isNull);
    expect(tokenCall.form!.containsKey('client_secret'), isFalse);
    expect(transport.calls[1].bearer, 'nap_fixture');
    expect(transport.calls[2].bearer, 'nap_fixture');
    expect(transport.calls.last.bearer, 'sk-inference-fixture');
    expect(transport.calls.last.uri.host, 'inference.example');
    expect(transport.closed, isTrue);
    await expectLater(callback(attempt), throwsA(isA<SocketException>()));
  });

  test(
      'each attempt has fresh state and PKCE challenge; cancel closes listener',
      () async {
    final first = await PkceBeeBridgeAuthorization(config, fileStore: files,
            transportFactory: FakeTransport.new)
        .begin();
    final second = await PkceBeeBridgeAuthorization(config, fileStore: files,
            transportFactory: FakeTransport.new)
        .begin();
    expect(first.authorizationUri.queryParameters['state'],
        isNot(second.authorizationUri.queryParameters['state']));
    expect(first.authorizationUri.queryParameters['code_challenge'],
        isNot(second.authorizationUri.queryParameters['code_challenge']));
    final failures = [
      expectLater(first.result, throwsA(isA<BeeBridgeOAuthFailure>())),
      expectLater(second.result, throwsA(isA<BeeBridgeOAuthFailure>()))
    ];
    first.cancel();
    first.cancel();
    second.cancel();
    await Future.wait(failures);
    await expectLater(callback(first), throwsA(isA<SocketException>()));
  });

  for (final kind in ['issuer', 'denied', 'missing-code', 'duplicate-code']) {
    test('$kind callback cannot exchange credentials', () async {
      final transport = FakeTransport();
      final attempt = await PkceBeeBridgeAuthorization(config, fileStore: files,
          transportFactory: () => transport).begin();
      addTearDown(attempt.cancel);
      final failure =
          expectLater(attempt.result, throwsA(isA<BeeBridgeOAuthFailure>()));
      final query = {
        'state': attempt.authorizationUri.queryParameters['state']!,
        'iss': kind == 'issuer' ? 'https://attacker.example' : config.issuerId,
        if (kind != 'missing-code' && kind != 'denied') 'code': 'code-fixture',
        if (kind == 'denied') 'error': 'access_denied'
      };
      if (kind == 'duplicate-code') {
        final client = HttpClient();
        final uri =
            Uri.parse(attempt.authorizationUri.queryParameters['redirect_uri']!)
                .replace(
                    query: '${Uri(queryParameters: query).query}&code=second');
        final response = await (await client.getUrl(uri)).close();
        await response.drain<void>();
        client.close(force: true);
      } else {
        expect(await callback(attempt, query: query),
            kind == 'denied' ? 200 : 400);
      }
      if (kind != 'denied') {
        expect(transport.closed, isFalse);
        attempt.cancel();
      }
      await failure;
      expect(transport.calls, isEmpty);
      expect(transport.closed, isTrue);
    });
  }

  test('profile failure never returns partial success or raw errors', () async {
    final transport = FakeTransport()..failAt = '/api/user/self';
    final attempt = await PkceBeeBridgeAuthorization(config, fileStore: files,
        transportFactory: () => transport).begin();
    final failure = expectLater(
        attempt.result,
        throwsA(predicate((e) =>
            e is BeeBridgeOAuthFailure &&
            !e.toString().contains('sensitive-fixture'))));
    await callback(attempt);
    await failure;
    expect(transport.closed, isTrue);
  });

  test('timeout closes listener and transport', () async {
    final transport = FakeTransport();
    final attempt = await PkceBeeBridgeAuthorization(config, fileStore: files,
            transportFactory: () => transport,
            timeout: const Duration(milliseconds: 30))
        .begin();
    await expectLater(attempt.result, throwsA(isA<BeeBridgeAuthorizationTimedOut>()));
    expect(transport.closed, isTrue);
    await expectLater(callback(attempt), throwsA(isA<SocketException>()));
  });

  test(
      'cancel during exchange ignores late token and never requests credentials',
      () async {
    final transport = FakeTransport()
      ..delayedToken = Completer<Map<String, dynamic>>();
    final attempt = await PkceBeeBridgeAuthorization(config, fileStore: files,
        transportFactory: () => transport).begin();
    final failure =
        expectLater(attempt.result, throwsA(isA<BeeBridgeOAuthFailure>()));
    await callback(attempt);
    attempt.cancel();
    transport.delayedToken!.complete({'access_token': 'late-fixture'});
    await failure;
    await Future<void>.delayed(Duration.zero);
    expect(transport.calls.length, 1);
  });

  test('insufficient scope stops before issuing inference credential',
      () async {
    final transport = FakeTransport()
      ..tokenOverride = {
        'access_token': 'fixture',
        'token_type': 'Bearer',
        'expires_in': 300,
        'scope': 'profile:read'
      };
    final attempt = await PkceBeeBridgeAuthorization(config, fileStore: files,
        transportFactory: () => transport).begin();
    final failure =
        expectLater(attempt.result, throwsA(isA<BeeBridgeOAuthFailure>()));
    await callback(attempt);
    await failure;
    expect(transport.calls.length, 1);
  });
  test(
      'denying reveal preserves the verified session and a revoked PAT is discarded',
      () async {
    final transport = FakeTransport();
    final service =
        PkceBeeBridgeAuthorization(config, fileStore: files, transportFactory: () => transport);
    final login = await service.begin();
    await callback(login);
    final session = await login.result;
    final upgrade = await service.begin(upgrade: session);
    final params = transport.calls.last.form!;
    await callback(upgrade, authParams: params, query: {
      'state': params['state']!,
      'iss': config.issuerId,
      'error': 'access_denied'
    });
    await expectLater(upgrade.result, throwsA(isA<BeeBridgeConsentDeclined>()));
    expect(
        (await service.restore())!.scopes, isNot(contains('api_key:reveal')));
    transport.revoked = true;
    expect(await service.restore(), isNull);
    transport.revoked = false;
    expect(await service.restore(), isNull);
  });
  for (final invalid in [
    'wrong-consent-host',
    'extra-parameter',
    'changed-pat',
    'business-failure',
    'empty-models',
    'key-control-char'
  ]) {
    test('$invalid cannot import a model credential', () async {
      final transport = FakeTransport();
      final service =
          PkceBeeBridgeAuthorization(config, fileStore: files, transportFactory: () => transport);
      final initial = await service.begin();
      await callback(initial);
      final session = await initial.result;
      if (invalid == 'wrong-consent-host' || invalid == 'extra-parameter') {
        transport.overrides['/oauth/authorize/upgrade'] = {
          'authorization_url':
              'https://${invalid == 'wrong-consent-host' ? 'other.example' : 'accounts.example'}/oauth/consent?request_id=${'a' * 43}${invalid == 'extra-parameter' ? '&extra=1' : ''}'
        };
        await expectLater(service.begin(upgrade: session),
            throwsA(isA<BeeBridgeOAuthFailure>()));
        return;
      }
      final upgrade = await service.begin(upgrade: session);
      if (invalid == 'changed-pat') {
        transport.tokenOverride = {
          'access_token': 'nap_other',
          'scope': '${BeeBridgeOAuthConfig.scope} api_key:reveal',
          'token_type': 'Bearer',
          'expires_in': 100
        };
      }
      await callback(upgrade, authParams: transport.calls.last.form!);
      if (invalid == 'changed-pat') {
        await expectLater(
            upgrade.result, throwsA(isA<BeeBridgeOAuthFailure>()));
        return;
      }
      final upgraded = await upgrade.result;
      if (invalid == 'empty-models') {
        transport.overrides['/v1/models'] = {'data': []};
      } else {
        transport.overrides['/api/token/42/key'] = {
          'success': invalid != 'business-failure',
          'data': {'key': 'bad\r\nvalue'}
        };
      }
      await expectLater(service.configure(upgraded, 42),
          throwsA(isA<BeeBridgeOAuthFailure>()));
    });
  }
}
