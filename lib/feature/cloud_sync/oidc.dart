import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// Opens [authorizationUrl] in a browser and returns the url the provider
/// redirected back to, the one starting with [callbackUrlScheme].
///
/// This is the only part of signing in which differs per platform; on a phone
/// it is a custom tab which a custom-scheme redirect closes again.
typedef AuthorizeInBrowser = Future<String> Function(
  Uri authorizationUrl,
  String callbackUrlScheme,
);

/// The tokens a sign-in, or a refresh, hands out.
class OidcTokens {
  const OidcTokens({
    required this.accessToken,
    required this.expiresAt,
    required this.refreshToken,
    required this.idToken,
  });

  factory OidcTokens.fromJsonMap(Map<String, dynamic> json) {
    return OidcTokens(
      accessToken: json['accessToken'] as String,
      expiresAt: DateTime.parse(json['expiresAt'] as String),
      refreshToken: json['refreshToken'] as String?,
      idToken: json['idToken'] as String?,
    );
  }

  final String accessToken;
  final DateTime expiresAt;

  /// Null when the provider handed out none, in which case the user has to
  /// sign in again once [accessToken] expires.
  final String? refreshToken;

  final String? idToken;

  /// Whether [accessToken] is (about to be) expired at [now]. A token with
  /// less than a minute left counts as expired, so it does not run out while
  /// a sync is underway.
  bool isExpiredAt(DateTime now) {
    return !now.add(const Duration(minutes: 1)).isBefore(expiresAt);
  }

  /// A name for the signed-in user to show, taken from the id token. It is
  /// only shown, never trusted: the id token is not verified.
  String? get displayName {
    final idToken = this.idToken;
    if (idToken == null) {
      return null;
    }
    final parts = idToken.split('.');
    if (parts.length != 3) {
      return null;
    }
    try {
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      ) as Map<String, dynamic>;
      return (claims['email'] ?? claims['preferred_username'] ?? claims['name'])
          as String?;
    } on FormatException {
      return null;
    }
  }

  Map<String, dynamic> toJsonMap() {
    return {
      'accessToken': accessToken,
      'expiresAt': expiresAt.toUtc().toIso8601String(),
      if (refreshToken != null) 'refreshToken': refreshToken,
      if (idToken != null) 'idToken': idToken,
    };
  }
}

/// Signing in failed, or a refresh was refused.
class OidcException implements Exception {
  const OidcException(this.message, {this.error});

  final String message;

  /// The `error` code the provider answered with, e.g. `invalid_grant`.
  final String? error;

  /// The provider no longer accepts the refresh token: the session ended, was
  /// revoked, or the user was removed. Only signing in again helps.
  bool get isInvalidGrant => error == 'invalid_grant';

  @override
  String toString() => message;
}

/// Signs in with the OAuth 2.0 authorization code flow and PKCE, the flow for
/// apps which cannot keep a secret (RFC 8252, RFC 7636).
class OidcClient {
  OidcClient({
    required http.Client httpClient,
    required AuthorizeInBrowser authorizeInBrowser,
    Random? random,
  })  : _http = httpClient,
        _authorizeInBrowser = authorizeInBrowser,
        _random = random ?? Random.secure();

  final http.Client _http;
  final AuthorizeInBrowser _authorizeInBrowser;
  final Random _random;

  /// What the app asks for: an openid-connect sign-in, and a refresh token so
  /// syncing goes on without signing in again every time the access token
  /// expires.
  static const scopes = ['openid', 'offline_access'];

  Future<OidcTokens> signIn({
    required Uri issuer,
    required String clientId,
    required Uri redirectUri,
  }) async {
    final endpoints = await _discover(issuer);

    final codeVerifier = _randomString(64);
    final state = _randomString(32);
    final authorizationUrl = endpoints.authorization.replace(
      queryParameters: {
        ...endpoints.authorization.queryParameters,
        'response_type': 'code',
        'client_id': clientId,
        'redirect_uri': redirectUri.toString(),
        'scope': scopes.join(' '),
        'state': state,
        'code_challenge': _codeChallenge(codeVerifier),
        'code_challenge_method': 'S256',
      },
    );

    final redirect = Uri.parse(
      await _authorizeInBrowser(authorizationUrl, redirectUri.scheme),
    );
    final params = redirect.queryParameters;

    // the state ties the redirect to this sign-in: without the check another
    // app or page could hand this one a code of its own choosing.
    if (params['state'] != state) {
      throw const OidcException(
        'The sign-in answered for another request. Please try again.',
      );
    }
    final error = params['error'];
    if (error != null) {
      throw OidcException(
        params['error_description'] ?? 'Signing in failed ($error).',
        error: error,
      );
    }
    final code = params['code'];
    if (code == null) {
      throw const OidcException('The sign-in did not return a code.');
    }

    return _requestTokens(endpoints.token, {
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': redirectUri.toString(),
      'client_id': clientId,
      'code_verifier': codeVerifier,
    });
  }

  /// Trades the refresh token of [tokens] for new tokens. A provider which
  /// does not rotate refresh tokens hands out no new one, in which case the
  /// old one is kept.
  Future<OidcTokens> refresh({
    required Uri issuer,
    required String clientId,
    required OidcTokens tokens,
  }) async {
    final refreshToken = tokens.refreshToken;
    if (refreshToken == null) {
      throw const OidcException(
        'The session expired and cannot be renewed.',
        error: 'invalid_grant',
      );
    }

    final endpoints = await _discover(issuer);
    final refreshed = await _requestTokens(endpoints.token, {
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
      'client_id': clientId,
    });

    return OidcTokens(
      accessToken: refreshed.accessToken,
      expiresAt: refreshed.expiresAt,
      refreshToken: refreshed.refreshToken ?? refreshToken,
      idToken: refreshed.idToken ?? tokens.idToken,
    );
  }

  Future<OidcTokens> _requestTokens(
    Uri tokenEndpoint,
    Map<String, String> form,
  ) async {
    final requestedAt = DateTime.now().toUtc();
    final response = await _http.post(
      tokenEndpoint,
      headers: {'Accept': 'application/json'},
      body: form,
    );

    Map<String, dynamic> body;
    try {
      body =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    } on FormatException {
      throw OidcException(
        'The identity provider answered with status ${response.statusCode}.',
      );
    }

    if (response.statusCode != 200) {
      final error = body['error'] as String?;
      throw OidcException(
        body['error_description'] as String? ??
            'The identity provider refused the request (${error ?? response.statusCode}).',
        error: error,
      );
    }

    final accessToken = body['access_token'] as String?;
    if (accessToken == null) {
      throw const OidcException(
        'The identity provider did not hand out an access token.',
      );
    }

    // expires_in is optional; an hour is what most providers hand out.
    final expiresIn = (body['expires_in'] as num?)?.toInt() ?? 3600;
    return OidcTokens(
      accessToken: accessToken,
      expiresAt: requestedAt.add(Duration(seconds: expiresIn)),
      refreshToken: body['refresh_token'] as String?,
      idToken: body['id_token'] as String?,
    );
  }

  Future<({Uri authorization, Uri token})> _discover(Uri issuer) async {
    final issuerPath = issuer.path.endsWith('/')
        ? issuer.path.substring(0, issuer.path.length - 1)
        : issuer.path;
    final response = await _http.get(
      issuer.replace(path: '$issuerPath/.well-known/openid-configuration'),
    );
    const notAProvider = OidcException(
      'This does not look like an identity provider. Is the issuer right?',
    );
    if (response.statusCode == 404) {
      throw notAProvider;
    }
    if (response.statusCode != 200) {
      throw OidcException(
        'The identity provider could not be reached '
        '(status ${response.statusCode}).',
      );
    }

    final Object? document;
    try {
      document = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw notAProvider;
    }
    if (document is! Map<String, dynamic>) {
      throw notAProvider;
    }
    final authorization = document['authorization_endpoint'];
    final token = document['token_endpoint'];
    if (authorization is! String || token is! String) {
      throw const OidcException(
        'The identity provider does not support signing in from an app.',
      );
    }

    return (authorization: Uri.parse(authorization), token: Uri.parse(token));
  }

  /// A string of [length] characters from the set PKCE allows in a verifier,
  /// which is also safe to use as a state.
  String _randomString(int length) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    return String.fromCharCodes(
      List.generate(
        length,
        (_) => chars.codeUnitAt(_random.nextInt(chars.length)),
      ),
    );
  }

  static String _codeChallenge(String codeVerifier) {
    final digest = sha256.convert(ascii.encode(codeVerifier));
    return base64Url.encode(digest.bytes).replaceAll('=', '');
  }
}
