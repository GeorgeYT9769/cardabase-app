import 'dart:convert';

import 'package:http/http.dart' as http;

/// The last thing that happened to a card on the server.
class CardChange {
  const CardChange({
    required this.id,
    required this.modifiedAt,
    required this.deleted,
    required this.data,
  });

  factory CardChange.fromJsonMap(Map<String, dynamic> json) {
    return CardChange(
      id: json['id'] as String,
      modifiedAt: DateTime.parse(json['modifiedAt'] as String),
      deleted: json['deleted'] as bool,
      data: json['data'] as Map<String, dynamic>?,
    );
  }

  final String id;

  /// When the server saved or deleted the card.
  final DateTime modifiedAt;
  final bool deleted;

  /// The card as the app sent it. Null when the card was deleted.
  final Map<String, dynamic>? data;
}

/// An answer of `GET /cards`.
class CardChanges {
  const CardChanges({required this.changes, required this.cursor});

  factory CardChanges.fromJsonMap(Map<String, dynamic> json) {
    return CardChanges(
      changes: (json['changes'] as List)
          .cast<Map<String, dynamic>>()
          .map(CardChange.fromJsonMap)
          .toList(growable: false),
      cursor: DateTime.parse(json['cursor'] as String),
    );
  }

  /// The changes, oldest first.
  final List<CardChange> changes;

  /// What to pass as `since` to list only what changed after this answer.
  final DateTime cursor;
}

/// A request to the sync server which the server answered with an error.
class CloudSyncApiException implements Exception {
  const CloudSyncApiException(this.statusCode, this.detail);

  final int statusCode;

  /// The `detail` of the problem details the server answered with, if any.
  final String? detail;

  bool get isUnauthorized => statusCode == 401;

  /// Whether the server refused to save a card because it has a more recent
  /// edit of it.
  bool get isConflict => statusCode == 409;

  @override
  String toString() {
    return 'The sync server answered with status $statusCode'
        '${detail == null ? '' : ': $detail'}';
  }
}

/// The api of a Cardabase sync server, as `backend/openapi.yaml` describes it.
class CloudSyncApi {
  CloudSyncApi({
    required this.baseUrl,
    required http.Client httpClient,
    this.accessToken,
  }) : _http = httpClient;

  /// The url the user entered for the server. Everything is resolved relative
  /// to it, so a server behind a reverse proxy may live under a path.
  final Uri baseUrl;

  /// Hands out the access token to send along. Only the operations which need
  /// one ask for it.
  final Future<String> Function()? accessToken;

  final http.Client _http;

  /// Throws when the server does not answer like a Cardabase server does.
  Future<void> checkHealth() async {
    final response = await _http.get(_uri('healthz'));
    _throwOnError(response);
    // any web server answers something: only a cardabase server answers this.
    final health = jsonDecode(utf8.decode(response.bodyBytes));
    if (health is! Map || health['status'] != 'ok') {
      throw const FormatException('not the health of a cardabase server');
    }
  }

  /// Lists what changed at or after [since], or everything when it is null.
  Future<CardChanges> listChanges({DateTime? since}) async {
    final response = await _http.get(
      _uri('cards', {
        if (since != null) 'Changes-Since': since.toUtc().toIso8601String(),
      }),
      headers: await _authorization(),
    );
    _throwOnError(response);
    return CardChanges.fromJsonMap(_decodeObject(response));
  }

  Future<void> saveCard(String id, Map<String, dynamic> card) async {
    final response = await _http.put(
      _uri('cards/${Uri.encodeComponent(id)}'),
      headers: {
        ...await _authorization(),
        'Content-Type': 'application/json',
      },
      body: jsonEncode(card),
    );
    _throwOnError(response);
  }

  Future<void> deleteCard(String id) async {
    final response = await _http.delete(
      _uri('cards/${Uri.encodeComponent(id)}'),
      headers: await _authorization(),
    );
    _throwOnError(response);
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final basePath = baseUrl.path.endsWith('/')
        ? baseUrl.path.substring(0, baseUrl.path.length - 1)
        : baseUrl.path;
    return baseUrl.replace(
      path: '$basePath/$path',
      queryParameters: query == null || query.isEmpty ? null : query,
    );
  }

  Future<Map<String, String>> _authorization() async {
    final accessToken = this.accessToken;
    if (accessToken == null) {
      throw StateError('this api client was created without access tokens');
    }
    return {'Authorization': 'Bearer ${await accessToken()}'};
  }

  static Map<String, dynamic> _decodeObject(http.Response response) {
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  static void _throwOnError(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return;
    }

    String? detail;
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is Map<String, dynamic>) {
        detail = body['detail'] as String?;
      }
    } on FormatException {
      // not a problem details document, e.g. a proxy answering in html.
    }
    throw CloudSyncApiException(response.statusCode, detail);
  }
}
