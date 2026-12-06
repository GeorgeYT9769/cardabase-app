import 'dart:convert';

import 'package:cardabase/feature/cloud_sync/oidc.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _issuer = Uri.parse('https://idp.example.com/tenant');
const _clientId = 'cardabase-app';
final _redirectUri = Uri.parse('com.example.app:/oauth2redirect');

/// An identity provider which hands out tokens for the code it issued, but
/// only to whoever presents the verifier which matches the challenge.
class _FakeProvider {
  String? challenge;
  Map<String, String>? lastTokenRequest;

  /// What the token endpoint answers with; null for a successful answer.
  http.Response? tokenResponse;

  late final client = MockClient((request) async {
    if (request.url.path == '/tenant/.well-known/openid-configuration') {
      return http.Response(
        jsonEncode({
          'issuer': 'https://idp.example.com/tenant',
          'authorization_endpoint':
              'https://idp.example.com/tenant/authorize?prompt=login',
          'token_endpoint': 'https://idp.example.com/tenant/token',
        }),
        200,
      );
    }
    if (request.url.path == '/tenant/token') {
      final form = request.bodyFields;
      lastTokenRequest = form;
      final response = tokenResponse;
      if (response != null) {
        return response;
      }
      if (form['grant_type'] == 'authorization_code') {
        final verifier = form['code_verifier']!;
        final expected = base64Url
            .encode(sha256.convert(ascii.encode(verifier)).bytes)
            .replaceAll('=', '');
        if (form['code'] != 'the-code' || expected != challenge) {
          return http.Response(jsonEncode({'error': 'invalid_grant'}), 400);
        }
      }
      return http.Response(
        jsonEncode({
          'access_token': 'access-${form['grant_type']}',
          'expires_in': 300,
          if (form['grant_type'] == 'authorization_code')
            'refresh_token': 'refresh-1',
          'id_token': _idToken({'sub': 'u1', 'email': 'alice@example.com'}),
        }),
        200,
      );
    }
    return http.Response('not found', 404);
  });

  /// A browser in which the user signs in and the provider redirects back.
  Future<String> signInInBrowser(Uri url, String callbackUrlScheme) async {
    challenge = url.queryParameters['code_challenge'];
    final redirect = Uri.parse(url.queryParameters['redirect_uri']!);
    expect(redirect.scheme, callbackUrlScheme);
    return redirect.replace(
      queryParameters: {
        'code': 'the-code',
        'state': url.queryParameters['state']!,
      },
    ).toString();
  }

  static String _idToken(Map<String, dynamic> claims) {
    String part(Object json) =>
        base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
    return '${part({'alg': 'none'})}.${part(claims)}.signature';
  }
}

void main() {
  late _FakeProvider provider;
  setUp(() => provider = _FakeProvider());

  group('signIn', () {
    test('asks for a code with PKCE and trades it for tokens', () async {
      Uri? authorizationUrl;
      final client = OidcClient(
        httpClient: provider.client,
        authorizeInBrowser: (url, scheme) {
          authorizationUrl = url;
          return provider.signInInBrowser(url, scheme);
        },
      );

      final tokens = await client.signIn(
        issuer: _issuer,
        clientId: _clientId,
        redirectUri: _redirectUri,
      );

      final params = authorizationUrl!.queryParameters;
      expect(authorizationUrl!.path, '/tenant/authorize');
      expect(
        params['prompt'],
        'login',
        reason: 'what the provider put in its endpoint is kept',
      );
      expect(params['response_type'], 'code');
      expect(params['client_id'], 'cardabase-app');
      expect(params['redirect_uri'], _redirectUri.toString());
      expect(params['scope'], 'openid offline_access');
      expect(params['code_challenge_method'], 'S256');

      expect(
        provider.lastTokenRequest!['redirect_uri'],
        _redirectUri.toString(),
      );
      expect(tokens.accessToken, 'access-authorization_code');
      expect(tokens.refreshToken, 'refresh-1');
      expect(tokens.displayName, 'alice@example.com');
      expect(
        tokens.expiresAt.difference(DateTime.now().toUtc()).inSeconds,
        closeTo(300, 5),
      );
    });

    test('refuses a redirect which answers another request', () async {
      final client = OidcClient(
        httpClient: provider.client,
        authorizeInBrowser: (url, scheme) async =>
            '$_redirectUri?code=the-code&state=somebody-elses',
      );

      await expectLater(
        client.signIn(
          issuer: _issuer,
          clientId: _clientId,
          redirectUri: _redirectUri,
        ),
        throwsA(isA<OidcException>()),
      );
      expect(
        provider.lastTokenRequest,
        isNull,
        reason: 'the code is not traded in',
      );
    });

    test('passes on what the provider says went wrong', () async {
      final client = OidcClient(
        httpClient: provider.client,
        authorizeInBrowser: (url, scheme) async {
          final state = url.queryParameters['state'];
          return '$_redirectUri?error=access_denied'
              '&error_description=Not+for+you&state=$state';
        },
      );

      await expectLater(
        client.signIn(
          issuer: _issuer,
          clientId: _clientId,
          redirectUri: _redirectUri,
        ),
        throwsA(
          isA<OidcException>()
              .having((e) => e.message, 'message', 'Not for you')
              .having((e) => e.error, 'error', 'access_denied'),
        ),
      );
    });
  });

  group('refresh', () {
    OidcClient client() => OidcClient(
          httpClient: provider.client,
          authorizeInBrowser: provider.signInInBrowser,
        );

    final expired = OidcTokens(
      accessToken: 'old',
      expiresAt: DateTime.utc(2020),
      refreshToken: 'refresh-1',
      idToken: 'id-1',
    );

    test('keeps the refresh token when the provider does not rotate it',
        () async {
      final refreshed = await client()
          .refresh(issuer: _issuer, clientId: _clientId, tokens: expired);

      expect(provider.lastTokenRequest, {
        'grant_type': 'refresh_token',
        'refresh_token': 'refresh-1',
        'client_id': 'cardabase-app',
      });
      expect(refreshed.accessToken, 'access-refresh_token');
      expect(refreshed.refreshToken, 'refresh-1');
    });

    test('tells a refused refresh token apart', () async {
      provider.tokenResponse = http.Response(
        jsonEncode({'error': 'invalid_grant'}),
        400,
      );

      await expectLater(
        client().refresh(issuer: _issuer, clientId: _clientId, tokens: expired),
        throwsA(
          isA<OidcException>()
              .having((e) => e.isInvalidGrant, 'isInvalidGrant', isTrue),
        ),
      );
    });

    test('without a refresh token the user has to sign in again', () async {
      final noRefreshToken = OidcTokens(
        accessToken: 'old',
        expiresAt: DateTime.utc(2020),
        refreshToken: null,
        idToken: null,
      );

      await expectLater(
        client().refresh(
          issuer: _issuer,
          clientId: _clientId,
          tokens: noRefreshToken,
        ),
        throwsA(
          isA<OidcException>()
              .having((e) => e.isInvalidGrant, 'isInvalidGrant', isTrue),
        ),
      );
    });
  });

  test('a token with less than a minute left counts as expired', () {
    final now = DateTime.utc(2026, 1, 1, 12);
    OidcTokens expiringAt(DateTime expiresAt) => OidcTokens(
          accessToken: 'a',
          expiresAt: expiresAt,
          refreshToken: null,
          idToken: null,
        );

    expect(
      expiringAt(now.add(const Duration(seconds: 30))).isExpiredAt(now),
      isTrue,
    );
    expect(
      expiringAt(now.add(const Duration(minutes: 5))).isExpiredAt(now),
      isFalse,
    );
  });
}
