import 'dart:convert';

import 'package:cardabase/data/unique_id.dart';
import 'package:cardabase/feature/cards/loyalty_card.dart';
import 'package:cardabase/feature/cloud_sync/api_client.dart';
import 'package:hive_ce/hive.dart';
import 'package:uuid/uuid.dart';

/// What one sync did.
class CardSyncResult {
  const CardSyncResult({
    required this.cursor,
    required this.received,
    required this.sent,
    required this.unreadable,
  });

  /// Where the next sync continues the list of changes of the server.
  final DateTime cursor;

  /// How many cards were changed or deleted on this device because they
  /// changed on the server.
  final int received;

  /// How many cards were saved or deleted on the server because they changed
  /// on this device.
  final int sent;

  /// How many cards on the server could not be read, e.g. because a newer
  /// version of the app saved them in a shape this one does not know. They
  /// are left alone on both sides, and read again on every sync until they
  /// can be.
  final int unreadable;
}

/// Merges the cards of this device with those on the server.
///
/// A sync first takes in what changed on the server since the previous sync
/// and then sends what changed on this device. What changed on this device is
/// whatever differs from [syncedCards], the cards as they were at the end of
/// the previous sync; nothing has to be told about edits as they happen.
///
/// When a card changed on both sides the one which was edited last wins, by
/// the `lastModifiedAt` of the card itself, and an edit always wins from a
/// deletion: losing a deletion only means deleting a card again, losing an edit
/// cannot be undone. The server holds to the same rule when two devices upload
/// an edit of a card at the same time: it refuses the older one.
///
/// A card on the server which this version of the app cannot read is left
/// alone on both sides: it is not overwritten with, nor deleted because of,
/// what this device has. The cursor of the sync stays before it, so it comes
/// back on every sync until it can be read (after the app is updated) or it
/// changed on the server.
///
/// On the server a card goes by its [LoyaltyCard.cloudId], which is given to
/// every card which has none at the start of a sync: the server only takes
/// uuids, and cards from older versions of the app have other ids. Here the
/// cards keep their own [LoyaltyCard.id]; a card which arrives from another
/// device gets its cloud id as its id.
///
/// Pictures of cards stay on the device they were taken on: they are not part
/// of what is synced, and a card which arrives from the server keeps the
/// pictures it had here.
class CardSync {
  CardSync({
    required CloudSyncApi api,
    required LoyaltyCardsBox cards,
    required Box<String> syncedCards,
  })  : _api = api,
        _cards = cards,
        _syncedCards = syncedCards;

  final CloudSyncApi _api;
  final LoyaltyCardsBox _cards;
  final Box<String> _syncedCards;

  /// Syncs the changes made on the server at or after [since], or all cards
  /// on the server when it is null.
  ///
  /// A sync which fails half-way can simply be run again: every step is
  /// recorded in [syncedCards] as it succeeds, and taking in a change twice
  /// changes nothing.
  Future<CardSyncResult> run({DateTime? since}) async {
    await _assignCloudIds();

    final takenIn = await _takeIn(since: since);
    final sent = await _send(unreadable: takenIn.unreadable);

    if (sent.outdated > 0) {
      // another device saved a more recent edit of a card after the list
      // above was made, and the server refused this device's older one. The
      // edit which won is in the list from where the last one ended.
      final takenInAgain = await _takeIn(since: takenIn.cursor);
      takenIn
        ..cursor = takenInAgain.cursor
        ..received += takenInAgain.received
        ..unreadable.addAll(takenInAgain.unreadable);
    }

    return CardSyncResult(
      cursor: takenIn.cursor,
      received: takenIn.received,
      sent: sent.sent,
      unreadable: takenIn.unreadable.length,
    );
  }

  /// Gives every card which has no [LoyaltyCard.cloudId] one: its id when
  /// that is a uuid, so a card keeps the id it has on the server when it was
  /// synced before cloud ids existed, and a new uuid otherwise.
  Future<void> _assignCloudIds() async {
    final updates = <String, LoyaltyCard>{
      for (final card in _cards.values)
        if (card.cloudId == null)
          card.id: card.copyWith(
            // the server writes uuids in lower case, so an id in upper case
            // would not be recognised when it comes back.
            cloudId: Uuid.isValidUUID(fromString: card.id) &&
                    card.id == card.id.toLowerCase()
                ? card.id
                : generateUniqueId(),
          ),
    };
    if (updates.isNotEmpty) {
      await _cards.putAll(updates);
    }
  }

  /// Takes in the changes made on the server at or after [since].
  Future<_TakenIn> _takeIn({required DateTime? since}) async {
    final remote = await _api.listChanges(since: since);

    // a card is in the changes at most once, so what taking one in changes
    // does not matter to the ones after it.
    final localCards = {
      for (final card in _cards.values)
        if (card.cloudId != null) card.cloudId!: card,
    };

    final takenIn = _TakenIn(remote.cursor);
    for (final change in remote.changes) {
      switch (await _receive(change, localCards[change.id])) {
        case _Received.changedCards:
          takenIn.received++;
        case _Received.unreadable:
          if (takenIn.unreadable.isEmpty) {
            // the changes are oldest first, so listing from this one on lists
            // every card which could not be read again.
            takenIn.cursor = change.modifiedAt;
          }
          takenIn.unreadable.add(change.id);
        case _Received.nothingToDo:
          break;
      }
    }

    return takenIn;
  }

  /// Takes in a change of the server, unless this device has a change of its
  /// own to the card which wins. [local] is the card of this device with the
  /// cloud id of the change, if there is one.
  Future<_Received> _receive(CardChange change, LoyaltyCard? local) async {
    final synced = _syncedCards.get(change.id);
    final localJson = local == null ? null : jsonForServer(local);
    final changedHere = localJson != synced;

    if (change.deleted) {
      if (local == null) {
        await _syncedCards.delete(change.id);
        return _Received.nothingToDo;
      }
      if (changedHere) {
        // edited here after it was deleted elsewhere: the edit wins, and
        // sending it brings the card back on the server.
        return _Received.nothingToDo;
      }
      await _cards.delete(local.id);
      await _syncedCards.delete(change.id);
      return _Received.changedCards;
    }

    final data = change.data;
    if (data == null) {
      return _Received.unreadable;
    }
    final LoyaltyCard remoteCard;
    try {
      remoteCard = _cardFromServer(change.id, data, local);
    } on Exception {
      // fromJsonMap throws plain exceptions for missing fields, and
      // FormatExceptions for values which do not parse.
      return _Received.unreadable;
    } on TypeError {
      // and a value of the wrong type fails the cast that reads it.
      return _Received.unreadable;
    }
    final remoteJson = jsonForServer(remoteCard);

    if (remoteJson == synced) {
      // the server has nothing new: this is the version this device sent or
      // took in itself last time, which comes back when it was saved after
      // the previous list was made. Whatever changed here since is sent at the
      // end of this sync.
      return _Received.nothingToDo;
    }

    if (remoteJson == localJson) {
      // the same on both sides, e.g. the card this device sent last time.
      await _syncedCards.put(change.id, remoteJson);
      return _Received.nothingToDo;
    }

    if (changedHere &&
        local != null &&
        local.lastModifiedAt.isAfter(remoteCard.lastModifiedAt)) {
      // edited on both sides, and the edit here is the more recent one. It
      // is sent at the end of this sync.
      return _Received.nothingToDo;
    }

    // changed only on the server, the more recent edit (on a tie the server
    // wins, so every device ends up with the same card), or an edit of a card
    // which was deleted here.
    await _cards.put(remoteCard.id, remoteCard);
    await _syncedCards.put(change.id, remoteJson);
    return _Received.changedCards;
  }

  /// Sends every card which differs from what was last synced, and deletes
  /// on the server every card which is gone from this device. The cards whose
  /// cloud id is in [unreadable] are left alone on the server.
  ///
  /// Returns how many were sent, and how many the server refused because it
  /// has a more recent edit of them. Those still differ from what was last
  /// synced, until the edit which won is taken in.
  Future<({int sent, int outdated})> _send({
    required Set<String> unreadable,
  }) async {
    var sent = 0;
    var outdated = 0;

    final cards = _cards.values.toList(growable: false);
    for (final card in cards) {
      final cloudId = card.cloudId;
      // a card without one was added while this sync was underway; it is
      // sent by the next one.
      if (cloudId == null || unreadable.contains(cloudId)) {
        continue;
      }
      final json = jsonForServer(card);
      if (_syncedCards.get(cloudId) == json) {
        continue;
      }
      try {
        await _api.saveCard(cloudId, _jsonMapForServer(card));
      } on CloudSyncApiException catch (e) {
        if (!e.isConflict) {
          rethrow;
        }
        outdated++;
        continue;
      }
      await _syncedCards.put(cloudId, json);
      sent++;
    }

    final cloudIdsHere = {for (final card in cards) card.cloudId};
    final deletedHere = _syncedCards.keys
        .cast<String>()
        .where((id) => !cloudIdsHere.contains(id) && !unreadable.contains(id))
        .toList(growable: false);
    for (final id in deletedHere) {
      await _api.deleteCard(id);
      await _syncedCards.delete(id);
      sent++;
    }

    return (sent: sent, outdated: outdated);
  }

  /// The card the server has under [cloudId] and describes with [data],
  /// keeping the id and the pictures [local] has: those are not synced.
  static LoyaltyCard _cardFromServer(
    String cloudId,
    Map<String, dynamic> data,
    LoyaltyCard? local,
  ) {
    final card = LoyaltyCard.fromJsonMap(data);
    // fromJsonMap is made for importing, where a card is new; here the card
    // keeps the moments it was created and last edited at.
    final createdAt = data['createdAt'];
    final lastModifiedAt = data['lastModifiedAt'];
    return card.copyWith(
      id: local?.id ?? cloudId,
      cloudId: cloudId,
      createdAt: createdAt is String ? DateTime.parse(createdAt) : null,
      lastModifiedAt:
          lastModifiedAt is String ? DateTime.parse(lastModifiedAt) : null,
      frontImagePath: local?.frontImagePath,
      backImagePath: local?.backImagePath,
    );
  }

  /// The json the server gets for [card], which is also what tells whether a
  /// card changed since it was last synced.
  static String jsonForServer(LoyaltyCard card) {
    return jsonEncode(_jsonMapForServer(card));
  }

  /// The card as the server keeps it: under its cloud id, which the server
  /// also writes into the card as its id.
  static Map<String, dynamic> _jsonMapForServer(LoyaltyCard card) {
    return {...card.toJsonMap(), 'id': card.cloudId};
  }
}

/// What taking in one change of the server came down to.
enum _Received { changedCards, nothingToDo, unreadable }

/// What taking in a list of changes of the server came down to.
class _TakenIn {
  _TakenIn(this.cursor);

  /// Where the next list of changes starts.
  DateTime cursor;

  /// How many cards were changed or deleted on this device.
  int received = 0;

  /// The cloud ids of the cards on the server which could not be read.
  final Set<String> unreadable = {};
}
