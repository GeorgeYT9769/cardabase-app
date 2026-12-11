import 'dart:async';

import 'package:cardabase/feature/cards/loyalty_card.dart';
import 'package:cardabase/feature/cloud_sync/api_client.dart';
import 'package:cardabase/feature/cloud_sync/card_sync.dart';
import 'package:cardabase/feature/cloud_sync/oidc.dart';
import 'package:cardabase/feature/cloud_sync/store.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;

/// Cloud sync as the rest of the app sees it: whether it is on, with which
/// server, and how the last sync went.
///
/// It is off until the user adds a server. While it is on, the cards are
/// synced when the app starts, when it comes back to the foreground, and a
/// few seconds after a card was changed on this device.
class CloudSync extends ChangeNotifier with WidgetsBindingObserver {
  CloudSync({
    required CloudSyncStore store,
    required LoyaltyCardsBox cards,
    required http.Client httpClient,
    required OidcClient oidc,
    required Uri redirectUri,
  })  : _store = store,
        _cards = cards,
        _http = httpClient,
        _oidc = oidc,
        _redirectUri = redirectUri;

  /// How long after a change to a card the sync it causes starts. Editing a
  /// card often comes in bursts (the card, then its points, ...), which this
  /// sends as one.
  static const changeDebounce = Duration(seconds: 5);

  final CloudSyncStore _store;
  final LoyaltyCardsBox _cards;
  final http.Client _http;
  final OidcClient _oidc;

  /// Where the identity provider sends the user back to after signing in.
  final Uri _redirectUri;

  StreamSubscription<BoxEvent>? _cardChanges;
  Timer? _debounce;
  Future<void>? _running;
  bool _syncAgain = false;

  bool _isConnecting = false;
  bool _needsSignIn = false;
  String? _error;

  /// The server the cards are synced with, or null when cloud sync is off.
  CloudSyncServer? get server => _store.server;

  bool get isConnecting => _isConnecting;

  bool get isSyncing => _running != null;

  /// Whether the server or the identity provider no longer accepts the
  /// sign-in, so syncing waits until the user signs in again.
  bool get needsSignIn => _needsSignIn;

  /// What went wrong the last time something was tried, to show the user.
  String? get error => _error;

  DateTime? get lastSyncAt => _store.lastSyncAt;

  /// Starts syncing on its own whenever there is reason to. Called once, when
  /// the app starts; while cloud sync is off it does nothing but wait.
  void start() {
    WidgetsBinding.instance.addObserver(this);
    _cardChanges = _cards.watch().listen(_onCardChanged);
    if (server != null) {
      unawaited(sync());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_cardChanges?.cancel());
    _debounce?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && server != null) {
      unawaited(sync());
    }
  }

  /// Adds the server at [url] and signs in to it as [clientId] at [issuer],
  /// the identity provider whose tokens the server accepts. Then syncs.
  /// Returns whether that worked; when it did not, [error] says why.
  Future<bool> connect({
    required String url,
    required String issuer,
    required String clientId,
  }) async {
    _isConnecting = true;
    _error = null;
    notifyListeners();

    try {
      final serverUrl = _parseUrl(url, 'The server url');
      final issuerUrl = _parseUrl(issuer, 'The issuer');
      final trimmedClientId = clientId.trim();
      if (trimmedClientId.isEmpty) {
        throw const FormatException('Please fill in the client id.');
      }

      // before the user is sent off to sign in, which is pointless when the
      // url is wrong.
      try {
        await CloudSyncApi(baseUrl: serverUrl, httpClient: _http).checkHealth();
      } on CloudSyncApiException catch (e) {
        if (e.statusCode == 404) {
          throw const _NotACardabaseServer();
        }
        rethrow;
      } on FormatException {
        throw const _NotACardabaseServer();
      }

      final tokens = await _oidc.signIn(
        issuer: issuerUrl,
        clientId: trimmedClientId,
        redirectUri: _redirectUri,
      );

      // a new server starts from scratch: what was synced with a previous one
      // says nothing about this one.
      await _store.clear();
      await _store.saveTokens(tokens);
      await _store.saveServer(
        CloudSyncServer(
          url: serverUrl,
          issuer: issuerUrl,
          clientId: trimmedClientId,
          account: tokens.displayName,
        ),
      );
      _needsSignIn = false;
    } catch (e) {
      _error = _messageFor(e);
      return false;
    } finally {
      _isConnecting = false;
      notifyListeners();
    }

    unawaited(sync());
    return true;
  }

  /// Signs in to the current server again, after [needsSignIn] turned true.
  Future<bool> signInAgain() async {
    final server = this.server;
    if (server == null) {
      return false;
    }

    _isConnecting = true;
    _error = null;
    notifyListeners();

    try {
      final tokens = await _oidc.signIn(
        issuer: server.issuer,
        clientId: server.clientId,
        redirectUri: _redirectUri,
      );
      await _store.saveTokens(tokens);
      await _store.saveServer(
        CloudSyncServer(
          url: server.url,
          issuer: server.issuer,
          clientId: server.clientId,
          account: tokens.displayName ?? server.account,
        ),
      );
      _needsSignIn = false;
    } catch (e) {
      _error = _messageFor(e);
      return false;
    } finally {
      _isConnecting = false;
      notifyListeners();
    }

    unawaited(sync());
    return true;
  }

  /// Turns cloud sync off. The cards stay on this device, and on the server.
  Future<void> disconnect() async {
    _debounce?.cancel();
    // a sync which is underway finishes first, so it does not write the state
    // of the old server back after it was cleared.
    await _running;
    await _store.clear();
    _needsSignIn = false;
    _error = null;
    notifyListeners();
  }

  /// Syncs the cards with the server. A sync which is asked for while one is
  /// underway runs right after it, so no change is left behind.
  Future<void> sync() {
    final running = _running;
    if (running != null) {
      _syncAgain = true;
      return running;
    }

    final future = _syncUntilNothingIsLeft();
    _running = future;
    notifyListeners();
    return future;
  }

  Future<void> _syncUntilNothingIsLeft() async {
    try {
      do {
        _syncAgain = false;
        await _syncOnce();
      } while (_syncAgain && _error == null);
    } finally {
      _running = null;
      notifyListeners();
    }
  }

  Future<void> _syncOnce() async {
    final server = this.server;
    if (server == null || _needsSignIn) {
      return;
    }

    try {
      final api = CloudSyncApi(
        baseUrl: server.url,
        httpClient: _http,
        accessToken: () => _accessToken(server),
      );
      final result = await CardSync(
        api: api,
        cards: _cards,
        syncedCards: _store.syncedCards,
      ).run(since: _store.cursor);

      await _store.saveCursor(result.cursor);
      await _store.saveLastSyncAt(DateTime.now());
      _error = result.unreadable == 0
          ? null
          : '${result.unreadable} card(s) on the server could not be read. '
              'Is this app up to date?';
    } on _SignInRequired {
      _needsSignIn = true;
      _error = 'Please sign in again to keep syncing.';
    } on CloudSyncApiException catch (e) {
      if (e.isUnauthorized) {
        _needsSignIn = true;
        _error = 'The server no longer accepts the sign-in. '
            'Please sign in again to keep syncing.';
      } else {
        _error = _messageFor(e);
      }
    } catch (e) {
      _error = _messageFor(e);
    }
  }

  Future<String> _accessToken(CloudSyncServer server) async {
    final tokens = await _store.readTokens();
    if (tokens == null) {
      throw const _SignInRequired();
    }
    if (!tokens.isExpiredAt(DateTime.now().toUtc())) {
      return tokens.accessToken;
    }

    try {
      final refreshed = await _oidc.refresh(
        issuer: server.issuer,
        clientId: server.clientId,
        tokens: tokens,
      );
      await _store.saveTokens(refreshed);
      return refreshed.accessToken;
    } on OidcException catch (e) {
      if (e.isInvalidGrant) {
        throw const _SignInRequired();
      }
      rethrow;
    }
  }

  void _onCardChanged(BoxEvent event) {
    if (server == null) {
      return;
    }

    // syncing writes to the cards too. Those writes leave the cards as they
    // were synced, which is what tells them apart from an edit: only a card
    // which now differs from what was synced has something to send. What was
    // synced is kept by cloud id, which a deleted card no longer tells, so a
    // deletion always leads to a sync; it finds out whether there is anything
    // to send.
    final value = event.value;
    if (!event.deleted && value is LoyaltyCard) {
      final cloudId = value.cloudId;
      if (cloudId != null &&
          _store.syncedCards.get(cloudId) == CardSync.jsonForServer(value)) {
        return;
      }
    }

    _debounce?.cancel();
    _debounce = Timer(changeDebounce, () => unawaited(sync()));
  }

  /// The url of a server as the user typed it, made absolute. Without a
  /// scheme it is https.
  /// [what] names the field in the message when [input] is not a url.
  static Uri _parseUrl(String input, String what) {
    var text = input.trim();
    if (!text.contains('://')) {
      text = 'https://$text';
    }
    final url = Uri.tryParse(text);
    if (url == null ||
        url.host.isEmpty ||
        (url.scheme != 'https' && url.scheme != 'http')) {
      throw FormatException('$what is not a valid url.');
    }
    return url;
  }

  static String _messageFor(Object error) {
    return switch (error) {
      _NotACardabaseServer() =>
        'This does not look like a Cardabase sync server. Is the url right?',
      FormatException(:final message) => message,
      PlatformException(code: 'CANCELED') => 'Signing in was cancelled.',
      OidcException(:final message) => message,
      CloudSyncApiException() => error.toString(),
      http.ClientException() =>
        'The server could not be reached. Are you online?',
      _ => 'Something went wrong: $error',
    };
  }
}

class _SignInRequired implements Exception {
  const _SignInRequired();
}

class _NotACardabaseServer implements Exception {
  const _NotACardabaseServer();
}
