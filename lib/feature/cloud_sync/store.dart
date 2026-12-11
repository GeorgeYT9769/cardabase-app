import 'dart:convert';

import 'package:cardabase/feature/cloud_sync/oidc.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_ce/hive.dart';

/// The server the cards are synced with.
class CloudSyncServer {
  const CloudSyncServer({
    required this.url,
    required this.issuer,
    required this.clientId,
    required this.account,
  });

  factory CloudSyncServer.fromJsonMap(Map<String, dynamic> json) {
    return CloudSyncServer(
      url: Uri.parse(json['url'] as String),
      issuer: Uri.parse(json['issuer'] as String),
      clientId: json['clientId'] as String,
      account: json['account'] as String?,
    );
  }

  final Uri url;

  /// The openid-connect provider whose tokens the server accepts.
  final Uri issuer;

  /// The public client this app signs in as at [issuer].
  final String clientId;

  /// Who is signed in, to show. Null when the provider did not say.
  final String? account;

  Map<String, dynamic> toJsonMap() {
    return {
      'url': url.toString(),
      'issuer': issuer.toString(),
      'clientId': clientId,
      if (account != null) 'account': account,
    };
  }
}

/// What the app remembers about syncing.
///
/// Everything lives in two hive boxes of its own, except the tokens: those are
/// kept in the secure storage of the platform (the Android keystore), so they
/// do not end up in a backup of the app's files.
class CloudSyncStore {
  CloudSyncStore({
    required Box<String> stateBox,
    required this.syncedCards,
    required FlutterSecureStorage secureStorage,
  })  : _state = stateBox,
        _secureStorage = secureStorage;

  static const stateBoxName = 'cloudSync';
  static const syncedCardsBoxName = 'cloudSyncSyncedCards';

  static const _serverKey = 'server';
  static const _cursorKey = 'cursor';
  static const _lastSyncAtKey = 'lastSyncAt';
  static const _tokensKey = 'cloudSyncTokens';

  final Box<String> _state;
  final FlutterSecureStorage _secureStorage;

  /// Every card as it was when it was last synced, as the json the server got
  /// (or gave), by cloud id. A card whose json differs from this was changed
  /// on this device since; a cloud id which is in here but not among the cards
  /// was deleted on this device since.
  final Box<String> syncedCards;

  /// The server the cards are synced with, or null when sync is off.
  CloudSyncServer? get server {
    final json = _state.get(_serverKey);
    if (json == null) {
      return null;
    }
    return CloudSyncServer.fromJsonMap(
      jsonDecode(json) as Map<String, dynamic>,
    );
  }

  Future<void> saveServer(CloudSyncServer server) {
    return _state.put(_serverKey, jsonEncode(server.toJsonMap()));
  }

  /// Where the next sync continues the list of changes of the server. Null
  /// before the first sync, which then lists everything.
  DateTime? get cursor => _readDateTime(_cursorKey);

  Future<void> saveCursor(DateTime cursor) {
    return _state.put(_cursorKey, cursor.toUtc().toIso8601String());
  }

  DateTime? get lastSyncAt => _readDateTime(_lastSyncAtKey);

  Future<void> saveLastSyncAt(DateTime lastSyncAt) {
    return _state.put(_lastSyncAtKey, lastSyncAt.toUtc().toIso8601String());
  }

  /// The tokens of the current sign-in, or null when there is none (anymore).
  Future<OidcTokens?> readTokens() async {
    final String? json;
    try {
      json = await _secureStorage.read(key: _tokensKey);
    } on PlatformException {
      // Android restores the app's data from a backup onto a new phone, but
      // not the keystore key it was encrypted with. Such tokens can never be
      // read again; signing in again replaces them.
      await deleteTokens();
      return null;
    }
    if (json == null) {
      return null;
    }
    return OidcTokens.fromJsonMap(jsonDecode(json) as Map<String, dynamic>);
  }

  Future<void> saveTokens(OidcTokens tokens) {
    return _secureStorage.write(
      key: _tokensKey,
      value: jsonEncode(tokens.toJsonMap()),
    );
  }

  Future<void> deleteTokens() => _secureStorage.delete(key: _tokensKey);

  /// Forgets the server and everything about syncing with it. The cards
  /// themselves stay.
  Future<void> clear() async {
    await deleteTokens();
    await syncedCards.clear();
    await _state.clear();
  }

  DateTime? _readDateTime(String key) {
    final value = _state.get(key);
    return value == null ? null : DateTime.parse(value);
  }
}
