import 'dart:convert';

import 'package:cardabase/feature/cards/loyalty_card.dart';
import 'package:cardabase/feature/cloud_sync/cloud_sync.dart';
import 'package:cardabase/feature/cloud_sync/oidc.dart';
import 'package:cardabase/feature/cloud_sync/store.dart';
import 'package:faker/faker.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../test_helpers/fakers/loyalty_card.dart';
import '../../../test_helpers/fakes/fake_sync_server.dart';
import '../../../test_helpers/hive.dart';

const _user = 'alice';
const _issuer = 'https://idp.example.com';
const _clientId = 'cardabase-app';
final _redirectUri = Uri.parse('com.example.app:/oauth2redirect');

/// The identity provider of [FakeSyncServer]: its access tokens are the name of
/// the user, which is what the fake server takes them for.
class _FakeProvider {
  final List<String> grants = [];

  /// The client id of every token request.
  final List<String?> clientIds = [];

  /// Makes the token endpoint refuse refresh tokens, as it does once the
  /// session of the user ended.
  bool refuseRefresh = false;

  Future<http.Response> handle(http.Request request) async {
    if (request.url.path == '/.well-known/openid-configuration') {
      return http.Response(
        jsonEncode({
          'authorization_endpoint': 'https://idp.example.com/authorize',
          'token_endpoint': 'https://idp.example.com/token',
        }),
        200,
      );
    }
    if (request.url.path == '/token') {
      final grant = request.bodyFields['grant_type']!;
      grants.add(grant);
      clientIds.add(request.bodyFields['client_id']);
      if (grant == 'refresh_token' && refuseRefresh) {
        return http.Response(jsonEncode({'error': 'invalid_grant'}), 400);
      }
      return http.Response(
        jsonEncode({
          'access_token': _user,
          'expires_in': 3600,
          'refresh_token': 'refresh',
        }),
        200,
      );
    }
    return http.Response('not found', 404);
  }

  Future<String> signInInBrowser(Uri url, String callbackUrlScheme) async {
    return _redirectUri.replace(
      queryParameters: {
        'code': 'code',
        'state': url.queryParameters['state']!,
      },
    ).toString();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(openHive);
  tearDownAll(closeHive);

  var boxCount = 0;
  late FakeSyncServer server;
  late _FakeProvider provider;
  late LoyaltyCardsBox cards;
  late CloudSyncStore store;
  late CloudSync cloudSync;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    server = FakeSyncServer();
    provider = _FakeProvider();
    final n = boxCount++;
    cards = await Hive.openBox<LoyaltyCard>('cloud-sync-$n-cards');
    store = CloudSyncStore(
      stateBox: await Hive.openBox<String>('cloud-sync-$n-state'),
      syncedCards: await Hive.openBox<String>('cloud-sync-$n-synced'),
      secureStorage: const FlutterSecureStorage(),
    );

    final httpClient = MockClient(
      (request) => request.url.host == 'idp.example.com'
          ? provider.handle(request)
          : server.handle(request),
    );
    cloudSync = CloudSync(
      store: store,
      cards: cards,
      httpClient: httpClient,
      oidc: OidcClient(
        httpClient: httpClient,
        authorizeInBrowser: provider.signInInBrowser,
      ),
      redirectUri: _redirectUri,
    );
  });

  /// Connects to the fake server and waits for the sync that follows.
  Future<void> connect() async {
    expect(
      await cloudSync.connect(
        url: FakeSyncServer.baseUrl.toString(),
        issuer: _issuer,
        clientId: _clientId,
      ),
      isTrue,
    );
    await cloudSync.sync();
  }

  test('is off until a server is added', () {
    expect(cloudSync.server, isNull);
  });

  test('connecting signs in and sends the cards which are already here',
      () async {
    final card = faker.loyaltyCards.card();
    await cards.put(card.id, card);

    await connect();

    expect(cloudSync.server!.url, FakeSyncServer.baseUrl);
    expect(cloudSync.server!.issuer, Uri.parse(_issuer));
    expect(cloudSync.server!.clientId, _clientId);
    expect(provider.clientIds, everyElement(_clientId));
    expect(cloudSync.error, isNull);
    expect(cloudSync.lastSyncAt, isNotNull);
    expect(server.cards.keys, [card.id]);
  });

  test('an url without a scheme is taken as https', () async {
    final url = FakeSyncServer.baseUrl;

    expect(
      await cloudSync.connect(
        url: '${url.host}${url.path}',
        issuer: _issuer,
        clientId: _clientId,
      ),
      isTrue,
    );

    expect(cloudSync.server!.url.scheme, 'https');
  });

  test('a server which is not a Cardabase server is refused', () async {
    final connected = await cloudSync.connect(
      url: 'https://sync.example.com/nope',
      issuer: _issuer,
      clientId: _clientId,
    );

    expect(connected, isFalse);
    expect(cloudSync.server, isNull);
    expect(cloudSync.error, contains('does not look like a Cardabase'));
    expect(provider.clientIds, isEmpty, reason: 'nobody should sign in');
  });

  test('an issuer which is not an identity provider is refused', () async {
    final connected = await cloudSync.connect(
      url: FakeSyncServer.baseUrl.toString(),
      issuer: 'https://idp.example.com/nope',
      clientId: _clientId,
    );

    expect(connected, isFalse);
    expect(cloudSync.server, isNull);
    expect(cloudSync.error, contains('Is the issuer right?'));
  });

  test('an expired access token is renewed before syncing', () async {
    await connect();
    await store.saveTokens(
      OidcTokens(
        accessToken: 'expired',
        expiresAt: DateTime.utc(2020),
        refreshToken: 'refresh',
        idToken: null,
      ),
    );
    final card = faker.loyaltyCards.card();
    await cards.put(card.id, card);

    await cloudSync.sync();

    expect(provider.grants.last, 'refresh_token');
    expect(cloudSync.error, isNull);
    expect(server.cards, contains(card.id));
  });

  test('a session which ended asks the user to sign in again', () async {
    await connect();
    await store.saveTokens(
      OidcTokens(
        accessToken: 'expired',
        expiresAt: DateTime.utc(2020),
        refreshToken: 'refresh',
        idToken: null,
      ),
    );
    provider.refuseRefresh = true;

    await cloudSync.sync();

    expect(cloudSync.needsSignIn, isTrue);
    expect(cloudSync.error, isNotNull);

    final card = faker.loyaltyCards.card();
    await cards.put(card.id, card);
    expect(await cloudSync.signInAgain(), isTrue);
    await cloudSync.sync();

    expect(cloudSync.needsSignIn, isFalse);
    expect(server.cards, contains(card.id));
  });

  test('a token the server refuses asks the user to sign in again', () async {
    await connect();
    server.rejectedTokens.add(_user);

    await cloudSync.sync();

    expect(cloudSync.needsSignIn, isTrue);
  });

  test('turning it off forgets the server, but keeps the cards', () async {
    final card = faker.loyaltyCards.card();
    await cards.put(card.id, card);
    await connect();

    await cloudSync.disconnect();

    expect(cloudSync.server, isNull);
    expect(await store.readTokens(), isNull);
    expect(store.syncedCards.isEmpty, isTrue);
    expect(cards.get(card.id), isNotNull);
    expect(server.cards, contains(card.id));
  });
}
