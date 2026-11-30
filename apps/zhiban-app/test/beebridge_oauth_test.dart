import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhiban_client/pages/model_service/services/beebridge_authorization.dart';
import 'package:zhiban_client/pages/model_service/services/beebridge_oauth.dart';

class FakeTransport implements BeeBridgeOAuthTransport {
  final calls = <({Uri uri, Map<String, String>? form, String? bearer})>[];
  bool closed = false;
  final overrides = <String, Map<String, dynamic>>{};
  String? failAt;
  Map<String, dynamic>? tokenOverride;
  Completer<Map<String, dynamic>>? delayedToken;
  @override
  Future<Map<String, dynamic>> request(Uri uri,
      {Map<String, String>? form, String? bearer}) async {
    calls.add((uri: uri, form: form, bearer: bearer));
    if (uri.path == failAt) throw StateError('sensitive-fixture-do-not-expose');
    if (overrides.containsKey(uri.path)) return overrides[uri.path]!;
    return switch (uri.path) {
      '/oauth/token' => delayedToken != null
          ? await delayedToken!.future
          : tokenOverride ??
              {
                'access_token': 'access-fixture',
                'token_type': 'Bearer',
                'expires_in': 300,
                'scope': BeeBridgeOAuthConfig.scope,
              },
      '/oauth/userinfo' => {'sub': 'account-fixture', 'name': '测试账号'},
      '/api/integrations/zhiban/credential' => {
          'account_id': 'account-fixture',
          'api_key': 'inference-fixture',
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
    {Map<String, String>? query, String? path, String method = 'GET'}) async {
  final auth = attempt.authorizationUri.queryParameters;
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
    final attempt = await PkceBeeBridgeAuthorization(config,
        transportFactory: () => transport).begin();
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
    expect(await callback(attempt, path: '/wrong'), 400);
    expect(await callback(attempt, method: 'POST'), 400);
    expect(transport.calls, isEmpty);
    expect(await callback(attempt), 200);
    final result = await attempt.result;
    expect(result.accountId, 'account-fixture');
    expect(result.apiKey, 'inference-fixture');
    expect(result.models.single.modelId, 'model-fixture');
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
    expect(transport.calls[1].bearer, 'access-fixture');
    expect(transport.calls[2].bearer, 'access-fixture');
    expect(transport.calls.last.bearer, 'inference-fixture');
    expect(transport.calls.last.uri.host, 'inference.example');
    expect(transport.closed, isTrue);
    await expectLater(callback(attempt), throwsA(isA<SocketException>()));
  });

  test(
      'each attempt has fresh state and PKCE challenge; cancel closes listener',
      () async {
    final first = await PkceBeeBridgeAuthorization(config,
            transportFactory: FakeTransport.new)
        .begin();
    final second = await PkceBeeBridgeAuthorization(config,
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
      final attempt = await PkceBeeBridgeAuthorization(config,
          transportFactory: () => transport).begin();
      addTearDown(attempt.cancel);
      final failure =
          expectLater(attempt.result, throwsA(isA<BeeBridgeOAuthFailure>()));
      final query = {
        'state': attempt.authorizationUri.queryParameters['state']!,
        'iss': kind == 'issuer' ? 'https://attacker.example' : config.issuerId,
        if (kind != 'missing-code') 'code': 'code-fixture',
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
        expect(await callback(attempt, query: query), 400);
      }
      await failure;
      expect(transport.calls, isEmpty);
      expect(transport.closed, isTrue);
    });
  }

  test('model discovery failure never returns partial success or raw errors',
      () async {
    final transport = FakeTransport()..failAt = '/v1/models';
    final attempt = await PkceBeeBridgeAuthorization(config,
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
    final attempt = await PkceBeeBridgeAuthorization(config,
            transportFactory: () => transport,
            timeout: const Duration(milliseconds: 30))
        .begin();
    await expectLater(attempt.result, throwsA(isA<BeeBridgeOAuthFailure>()));
    expect(transport.closed, isTrue);
    await expectLater(callback(attempt), throwsA(isA<SocketException>()));
  });

  test(
      'cancel during exchange ignores late token and never requests credentials',
      () async {
    final transport = FakeTransport()
      ..delayedToken = Completer<Map<String, dynamic>>();
    final attempt = await PkceBeeBridgeAuthorization(config,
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
    final attempt = await PkceBeeBridgeAuthorization(config,
        transportFactory: () => transport).begin();
    final failure =
        expectLater(attempt.result, throwsA(isA<BeeBridgeOAuthFailure>()));
    await callback(attempt);
    await failure;
    expect(transport.calls.length, 1);
  });
  for (final invalid in [
    'account-mismatch',
    'empty-models',
    'key-control-char'
  ]) {
    test('$invalid cannot produce successful authorization', () async {
      final transport = FakeTransport();
      if (invalid == 'empty-models') {
        transport.overrides['/v1/models'] = {'data': []};
      } else {
        transport.overrides['/api/integrations/zhiban/credential'] = {
          'account_id': invalid == 'account-mismatch'
              ? 'other-account'
              : 'account-fixture',
          'api_key': invalid == 'key-control-char'
              ? 'fixture\r\nInjected: value'
              : 'fixture',
        };
      }
      final attempt = await PkceBeeBridgeAuthorization(config,
          transportFactory: () => transport).begin();
      final failure =
          expectLater(attempt.result, throwsA(isA<BeeBridgeOAuthFailure>()));
      await callback(attempt);
      await failure;
      expect(transport.closed, isTrue);
    });
  }
}
