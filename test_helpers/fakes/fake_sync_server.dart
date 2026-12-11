import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:uuid/uuid.dart';

/// A Cardabase sync server in memory, which answers the way `backend/` does:
/// one collection of cards shared by every user, deletions kept as tombstones,
/// a change feed whose cursor skips no change, and saves of an edit older than
/// the one it has refused with a 409.
///
/// Like the server, it only takes uuids as the id of a card.
///
/// Any bearer token is accepted, except one in [rejectedTokens], which gets a
/// 401.
class FakeSyncServer {
  FakeSyncServer();

  static final baseUrl = Uri.parse('https://sync.example.com/cardabase');

  /// Tokens which are refused with a 401.
  final Set<String> rejectedTokens = {};

  final Map<String, _StoredCard> _cards = {};
  DateTime _clock = DateTime.utc(2026, 1, 1);

  /// How many requests changed cards: every save and delete.
  int writes = 0;

  /// Called once a list of changes was made, before it is answered: what it
  /// changes is what another device does while a sync is underway.
  void Function()? afterList;

  late final http.Client client = MockClient(handle);

  /// Puts a card in place directly, as if a device saved it.
  void putCard(String id, Map<String, dynamic> data) {
    _cards[id] = _StoredCard(_tick(), false, {...data, 'id': id});
  }

  /// The cards on the server, deleted ones left out.
  Map<String, Map<String, dynamic>> get cards {
    return {
      for (final MapEntry(:key, :value) in _cards.entries)
        if (!value.deleted) key: value.data!,
    };
  }

  /// Answers [request] as the server would.
  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (!path.startsWith(baseUrl.path)) {
      return http.Response('not found', 404);
    }
    final route = path.substring(baseUrl.path.length);

    if (route == '/healthz') {
      return _json(200, {'status': 'ok'});
    }

    final authorization = request.headers['Authorization'] ?? '';
    final token = authorization.startsWith('Bearer ')
        ? authorization.substring('Bearer '.length)
        : '';
    if (token.isEmpty || rejectedTokens.contains(token)) {
      return _json(401, {'detail': 'token not valid'});
    }
    final cards = _cards;

    if (route == '/cards' && request.method == 'GET') {
      final since = request.url.queryParameters['Changes-Since'];
      final sinceTime = since == null ? null : DateTime.parse(since);
      // the moment of the last change: like the server, which gives the
      // cursor to the second, the most recent changes come back once more.
      final cursor = _clock;
      final changes = cards.entries
          .where(
            (e) => sinceTime == null || !e.value.modifiedAt.isBefore(sinceTime),
          )
          .toList()
        ..sort((a, b) => a.value.modifiedAt.compareTo(b.value.modifiedAt));
      final answer = {
        'changes': [
          for (final MapEntry(:key, :value) in changes)
            {
              'id': key,
              'modifiedAt': value.modifiedAt.toIso8601String(),
              'deleted': value.deleted,
              if (!value.deleted) 'data': value.data,
            },
        ],
        'cursor': cursor.toIso8601String(),
      };
      afterList?.call();
      return _json(200, answer);
    }

    if (route.startsWith('/cards/')) {
      final id = Uri.decodeComponent(route.substring('/cards/'.length));
      if (!Uuid.isValidUUID(fromString: id)) {
        return _json(
            400, {'detail': 'decode params: path: "id": invalid UUID'});
      }
      switch (request.method) {
        case 'PUT':
          writes++;
          final data = jsonDecode(request.body) as Map<String, dynamic>;
          final existing = cards[id];
          final existingEdit = _lastModifiedAt(existing?.data);
          final edit = _lastModifiedAt(data);
          if (existing != null &&
              !existing.deleted &&
              existingEdit != null &&
              edit != null &&
              existingEdit.isAfter(edit)) {
            return _json(409, {
              'detail': 'a more recent edit of the card was saved already',
            });
          }
          cards[id] = _StoredCard(_tick(), false, {...data, 'id': id});
          return http.Response('', 204);
        case 'DELETE':
          writes++;
          cards[id] = _StoredCard(_tick(), true, null);
          return http.Response('', 204);
        case 'GET':
          final card = cards[id];
          if (card == null || card.deleted) {
            return _json(404, {'detail': 'no card found with the given id'});
          }
          return _json(200, card.data!);
      }
    }

    return http.Response('not found', 404);
  }

  /// Every change happens a second after the previous one, so the order of
  /// the feed does not depend on how fast a test runs.
  DateTime _tick() {
    _clock = _clock.add(const Duration(seconds: 1));
    return _clock;
  }

  static DateTime? _lastModifiedAt(Map<String, dynamic>? card) {
    final value = card?['lastModifiedAt'];
    return value is String ? DateTime.tryParse(value) : null;
  }

  static http.Response _json(int status, Object body) {
    return http.Response(
      jsonEncode(body),
      status,
      headers: {'Content-Type': 'application/json'},
    );
  }
}

class _StoredCard {
  _StoredCard(this.modifiedAt, this.deleted, this.data);

  final DateTime modifiedAt;
  final bool deleted;
  final Map<String, dynamic>? data;
}
