import 'package:cardabase/data/unique_id.dart';
import 'package:cardabase/feature/cards/loyalty_card.dart';
import 'package:cardabase/feature/cloud_sync/api_client.dart';
import 'package:cardabase/feature/cloud_sync/card_sync.dart';
import 'package:faker/faker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

import '../../../test_helpers/fakers/loyalty_card.dart';
import '../../../test_helpers/fakes/fake_sync_server.dart';
import '../../../test_helpers/hive.dart';

/// One device of a user: its own cards, its own record of what was synced, and
/// its own cursor, against the same server as the other devices of that user.
class _Device {
  _Device(this.server, this.user, this.cards, this.syncedCards);

  static int _boxCount = 0;

  static Future<_Device> open(
    FakeSyncServer server, {
    String user = 'alice',
  }) async {
    final n = _boxCount++;
    return _Device(
      server,
      user,
      await Hive.openBox<LoyaltyCard>('device-$n-cards'),
      await Hive.openBox<String>('device-$n-synced'),
    );
  }

  final FakeSyncServer server;
  final String user;
  final LoyaltyCardsBox cards;
  final Box<String> syncedCards;
  DateTime? cursor;

  Future<CardSyncResult> sync() async {
    final result = await CardSync(
      api: CloudSyncApi(
        baseUrl: FakeSyncServer.baseUrl,
        httpClient: server.client,
        accessToken: () async => user,
      ),
      cards: cards,
      syncedCards: syncedCards,
    ).run(since: cursor);
    cursor = result.cursor;
    return result;
  }

  Future<void> save(LoyaltyCard card) => cards.put(card.id, card);

  /// The cards as the server would see them, by id, to compare devices on.
  Map<String, Map<String, dynamic>> get cardsAsJson {
    return {for (final card in cards.values) card.id: card.toJsonMap()};
  }
}

LoyaltyCard _card({DateTime? lastModifiedAt}) {
  return faker.loyaltyCards.card().copyWith(
        lastModifiedAt: lastModifiedAt ?? DateTime.utc(2026, 1, 1),
      );
}

void main() {
  setUpAll(openHive);
  tearDownAll(closeHive);

  late FakeSyncServer server;
  setUp(() => server = FakeSyncServer());

  group('a single device', () {
    test('sends the cards it has on its first sync', () async {
      final phone = await _Device.open(server);
      final cards = [_card(), _card()];
      for (final card in cards) {
        await phone.save(card);
      }

      final result = await phone.sync();

      expect(result.sent, 2);
      expect(
        server.cards.keys,
        unorderedEquals(cards.map((c) => c.id)),
      );
      expect(server.cards[cards[0].id]!['name'], cards[0].name);
    });

    test('sends nothing when nothing changed', () async {
      final phone = await _Device.open(server);
      await phone.save(_card());
      await phone.sync();
      final writes = server.writes;

      final result = await phone.sync();

      expect(result.sent, 0);
      expect(result.received, 0);
      expect(
        server.writes,
        writes,
        reason: 'its own changes coming back should not be sent again',
      );
    });

    test('sends an edit', () async {
      final phone = await _Device.open(server);
      final card = _card();
      await phone.save(card);
      await phone.sync();

      await phone.save(card.copyWith(name: 'renamed', points: 42));
      final result = await phone.sync();

      expect(result.sent, 1);
      expect(server.cards[card.id]!['name'], 'renamed');
      expect(server.cards[card.id]!['points'], 42);
    });

    test('deletes a card it deleted on the server too', () async {
      final phone = await _Device.open(server);
      final card = _card();
      await phone.save(card);
      await phone.sync();

      await phone.cards.delete(card.id);
      await phone.sync();

      expect(server.cards, isEmpty);
    });

    test('leaves a card it cannot read alone, and says so', () async {
      final phone = await _Device.open(server);
      final id = generateUniqueId();
      server.putCard(id, {'shape': 'unknown'});

      final result = await phone.sync();

      expect(result.unreadable, 1);
      expect(phone.cards.isEmpty, isTrue);
      expect(
        server.cards,
        contains(id),
        reason: 'a card this version cannot read is not deleted',
      );
    });
  });

  group('a card with an id which is not a uuid', () {
    // what older versions of the app made, which the server does not take.
    LoyaltyCard legacyCard() => _card().copyWith(id: '20240101120000');

    test('is sent under a cloud id, and keeps its own id here', () async {
      final phone = await _Device.open(server);
      final card = legacyCard();
      await phone.save(card);

      final result = await phone.sync();

      expect(result.sent, 1);
      final onPhone = phone.cards.get(card.id)!;
      expect(onPhone.cloudId, isNotNull);
      expect(onPhone.cloudId, isNot(card.id));
      expect(server.cards.keys, [onPhone.cloudId]);
      expect(server.cards[onPhone.cloudId]!['name'], card.name);
      expect(phone.cards.keys, [card.id]);
    });

    test('is not sent again when nothing changed', () async {
      final phone = await _Device.open(server);
      await phone.save(legacyCard());
      await phone.sync();
      final writes = server.writes;

      final result = await phone.sync();

      expect(result.sent, 0);
      expect(result.received, 0);
      expect(server.writes, writes);
      expect(phone.cards.length, 1, reason: 'it should not come back twice');
    });

    test('keeps its cloud id when it is edited', () async {
      final phone = await _Device.open(server);
      final card = legacyCard();
      await phone.save(card);
      await phone.sync();
      final cloudId = phone.cards.get(card.id)!.cloudId;

      // the way the edit page saves a card: rebuilt from what was edited.
      final editable = phone.cards.get(card.id)!.editable()
        ..name.text = 'edited';
      await phone.save(editable.seal());
      await phone.sync();

      expect(phone.cards.get(card.id)!.cloudId, cloudId);
      expect(server.cards.keys, [cloudId]);
      expect(server.cards[cloudId]!['name'], 'edited');
    });

    test('is deleted on the server when it is deleted here', () async {
      final phone = await _Device.open(server);
      final card = legacyCard();
      await phone.save(card);
      await phone.sync();

      await phone.cards.delete(card.id);
      await phone.sync();

      expect(server.cards, isEmpty);
    });

    test(
        'arrives on another device under its cloud id, and edits of it there '
        'come back to the card here', () async {
      final phone = await _Device.open(server);
      final tablet = await _Device.open(server);
      final card = legacyCard();
      await phone.save(card);
      await phone.sync();
      final cloudId = phone.cards.get(card.id)!.cloudId!;

      await tablet.sync();
      final onTablet = tablet.cards.get(cloudId)!;
      expect(onTablet.cloudId, cloudId);
      await tablet.save(
        onTablet.copyWith(
          name: 'renamed on the tablet',
          lastModifiedAt: DateTime.utc(2026, 2, 1),
        ),
      );
      await tablet.sync();
      await phone.sync();

      expect(phone.cards.keys, [card.id]);
      expect(phone.cards.get(card.id)!.name, 'renamed on the tablet');
      expect(server.cards.keys, [cloudId]);
    });

    test('of two devices get different cloud ids', () async {
      // e.g. the dummy cards of the dev tools, which have the same ids on
      // every device.
      final phone = await _Device.open(server);
      final tablet = await _Device.open(server);
      await phone.save(legacyCard());
      await tablet.save(legacyCard());

      await phone.sync();
      await tablet.sync();

      expect(server.cards, hasLength(2));
    });
  });

  test('a card with a uuid as id keeps it as its cloud id', () async {
    // so a card which was synced before cloud ids existed stays the same card
    // on the server.
    final phone = await _Device.open(server);
    final card = _card();
    await phone.save(card);

    await phone.sync();

    expect(phone.cards.get(card.id)!.cloudId, card.id);
    expect(server.cards.keys, [card.id]);
  });

  group('a card on the server it cannot read', () {
    late _Device phone;
    late LoyaltyCard card;
    setUp(() async {
      phone = await _Device.open(server);
      card = _card();
      await phone.save(card);
      await phone.sync();
    });

    /// What a newer version of the app could make of [card] on the server.
    void changeOnServerIntoUnreadable() {
      server.putCard(card.id, {'shape': 'unknown'});
    }

    test('is not overwritten by an edit here', () async {
      changeOnServerIntoUnreadable();
      await phone.save(
        card.copyWith(name: 'edited', lastModifiedAt: DateTime.utc(2026, 2, 1)),
      );

      final first = await phone.sync();
      final second = await phone.sync();

      expect(first.unreadable, 1);
      expect(
        second.unreadable,
        1,
        reason: 'it is read again on every sync, until it can be',
      );
      expect(server.cards[card.id], {'shape': 'unknown', 'id': card.id});
    });

    test('is not deleted because it was deleted here', () async {
      changeOnServerIntoUnreadable();
      await phone.cards.delete(card.id);

      await phone.sync();
      await phone.sync();

      expect(server.cards[card.id], {'shape': 'unknown', 'id': card.id});
    });

    test('is taken in once it changed into one it can read', () async {
      changeOnServerIntoUnreadable();
      await phone.sync();

      server.putCard(card.id, {...card.toJsonMap(), 'name': 'readable'});
      final result = await phone.sync();

      expect(result.unreadable, 0);
      expect(phone.cards.get(card.id)!.name, 'readable');
    });

    test('does not stop the other cards from syncing', () async {
      // a value of the wrong type rather than a missing one.
      server.putCard(card.id, {...card.toJsonMap(), 'name': 42});
      final other = _card();
      server.putCard(other.id, other.toJsonMap());

      final result = await phone.sync();

      expect(result.unreadable, 1);
      expect(phone.cards.get(other.id)?.name, other.name);
    });
  });

  group('two devices of one user', () {
    late _Device phone;
    late _Device tablet;
    setUp(() async {
      phone = await _Device.open(server);
      tablet = await _Device.open(server);
    });

    test('a card added on one shows up on the other, as it was', () async {
      final card = _card();
      await phone.save(card);
      await phone.sync();

      final result = await tablet.sync();

      expect(result.received, 1);
      expect(tablet.cardsAsJson, phone.cardsAsJson);
      final received = tablet.cards.get(card.id)!;
      expect(received.createdAt, card.createdAt);
      expect(received.lastModifiedAt, card.lastModifiedAt);
    });

    test('an edit on one shows up on the other', () async {
      final card = _card();
      await phone.save(card);
      await phone.sync();
      await tablet.sync();

      await phone.save(
        card.copyWith(
          name: 'renamed',
          lastModifiedAt: DateTime.utc(2026, 2, 1),
        ),
      );
      await phone.sync();
      await tablet.sync();

      expect(tablet.cards.get(card.id)!.name, 'renamed');
    });

    test('a deletion on one shows up on the other', () async {
      final card = _card();
      await phone.save(card);
      await phone.sync();
      await tablet.sync();

      await phone.cards.delete(card.id);
      await phone.sync();
      final result = await tablet.sync();

      expect(result.received, 1);
      expect(tablet.cards.containsKey(card.id), isFalse);
    });

    test('of two edits of a card, the most recent one wins on both', () async {
      final card = _card();
      await phone.save(card);
      await phone.sync();
      await tablet.sync();

      // the tablet edits later, but syncs first.
      await phone.save(
        card.copyWith(
          name: 'phone',
          lastModifiedAt: DateTime.utc(2026, 2, 1),
        ),
      );
      await tablet.save(
        card.copyWith(
          name: 'tablet',
          lastModifiedAt: DateTime.utc(2026, 2, 2),
        ),
      );
      await tablet.sync();
      await phone.sync();
      await tablet.sync();

      expect(phone.cards.get(card.id)!.name, 'tablet');
      expect(tablet.cards.get(card.id)!.name, 'tablet');
      expect(server.cards[card.id]!['name'], 'tablet');
    });

    test('an older edit does not overwrite a newer one', () async {
      final card = _card();
      await phone.save(card);
      await phone.sync();
      await tablet.sync();

      // the phone edits later, but the tablet syncs first.
      await phone.save(
        card.copyWith(
          name: 'phone',
          lastModifiedAt: DateTime.utc(2026, 2, 2),
        ),
      );
      await tablet.save(
        card.copyWith(
          name: 'tablet',
          lastModifiedAt: DateTime.utc(2026, 2, 1),
        ),
      );
      await tablet.sync();
      await phone.sync();
      await tablet.sync();

      expect(phone.cards.get(card.id)!.name, 'phone');
      expect(tablet.cards.get(card.id)!.name, 'phone');
    });

    test(
        'an older edit which is sent after a newer one, '
        'takes in the newer one', () async {
      final card = _card();
      await phone.save(card);
      await phone.sync();
      await tablet.sync();

      // the phone edits later, and uploads while the tablet is syncing:
      // after the tablet listed what changed, before it sends its own edit.
      final onPhone = card.copyWith(
        name: 'phone',
        lastModifiedAt: DateTime.utc(2026, 2, 2),
      );
      await phone.save(onPhone);
      await tablet.save(
        card.copyWith(
          name: 'tablet',
          lastModifiedAt: DateTime.utc(2026, 2, 1),
        ),
      );
      server.afterList = () {
        server.afterList = null;
        server.putCard(card.id, onPhone.toJsonMap());
      };
      final result = await tablet.sync();

      expect(server.cards[card.id]!['name'], 'phone');
      expect(tablet.cards.get(card.id)!.name, 'phone');
      expect(result.sent, 0);
      expect(result.received, 1);
    });

    test('an edit wins from a deletion', () async {
      final card = _card();
      await phone.save(card);
      await phone.sync();
      await tablet.sync();

      await phone.cards.delete(card.id);
      await phone.sync();
      // the tablet edited before it heard about the deletion.
      await tablet.save(
        card.copyWith(
          name: 'kept',
          lastModifiedAt: DateTime.utc(2026, 2, 1),
        ),
      );
      await tablet.sync();
      await phone.sync();

      expect(tablet.cards.get(card.id)?.name, 'kept');
      expect(
        phone.cards.get(card.id)?.name,
        'kept',
        reason: 'the card comes back on the device which deleted it',
      );
    });

    test('a card keeps its pictures on the device which has them', () async {
      final card = _card().copyWith(
        frontImagePath: '/phone/front.png',
        backImagePath: '/phone/back.png',
      );
      await phone.save(card);
      await phone.sync();
      await tablet.sync();

      await tablet.save(
        tablet.cards.get(card.id)!.copyWith(
              points: 99,
              lastModifiedAt: DateTime.utc(2026, 2, 1),
            ),
      );
      await tablet.sync();
      await phone.sync();

      final onPhone = phone.cards.get(card.id)!;
      expect(onPhone.points, 99);
      expect(onPhone.frontImagePath, '/phone/front.png');
      expect(onPhone.backImagePath, '/phone/back.png');
      expect(
        tablet.cards.get(card.id)!.frontImagePath,
        isNull,
        reason: 'pictures are not synced',
      );
    });

    test('both sets of cards are merged when the second device joins',
        () async {
      final onPhone = _card();
      final onTablet = _card();
      await phone.save(onPhone);
      await tablet.save(onTablet);

      await phone.sync();
      await tablet.sync();
      await phone.sync();

      expect(phone.cards.keys, unorderedEquals([onPhone.id, onTablet.id]));
      expect(tablet.cardsAsJson, phone.cardsAsJson);
    });
  });

  test('the cards are shared with the other users of the server', () async {
    final alice = await _Device.open(server, user: 'alice');
    final bob = await _Device.open(server, user: 'bob');
    final card = _card();
    await alice.save(card);
    await alice.sync();

    await bob.sync();
    expect(bob.cards.keys, [card.id]);

    await bob.save(card.copyWith(name: 'renamed by bob'));
    await bob.sync();
    await alice.sync();

    expect(alice.cards.get(card.id)!.name, 'renamed by bob');
  });
}
