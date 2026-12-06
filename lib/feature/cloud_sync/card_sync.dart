import 'dart:convert';

import 'package:cardabase/feature/cards/loyalty_card.dart';
import 'package:cardabase/feature/cloud_sync/api_client.dart';
import 'package:hive_ce/hive.dart';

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
  /// are left alone on both sides.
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
/// cannot be undone.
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
    final remote = await _api.listChanges(since: since);

    var received = 0;
    var unreadable = 0;
    for (final change in remote.changes) {
      switch (await _receive(change)) {
        case _Received.changedCards:
          received++;
        case _Received.unreadable:
          unreadable++;
        case _Received.nothingToDo:
          break;
      }
    }

    final sent = await _send();

    return CardSyncResult(
      cursor: remote.cursor,
      received: received,
      sent: sent,
      unreadable: unreadable,
    );
  }

  /// Takes in a change of the server, unless this device has a change of its
  /// own to the card which wins.
  Future<_Received> _receive(CardChange change) async {
    final local = _cards.get(change.id);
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
      await _cards.delete(change.id);
      await _syncedCards.delete(change.id);
      return _Received.changedCards;
    }

    final data = change.data;
    if (data == null) {
      return _Received.unreadable;
    }
    final LoyaltyCard remoteCard;
    try {
      remoteCard = _cardFromServer(data, local);
    } on Exception {
      // fromJsonMap throws plain exceptions for missing fields, and
      // FormatExceptions for values which do not parse.
      return _Received.unreadable;
    }
    final remoteJson = jsonForServer(remoteCard);

    if (remoteJson == synced) {
      // the server has nothing new: this is the version this device sent or
      // took in itself last time, which comes back when it falls in the
      // overlap of the cursor. Whatever changed here since is sent at the end
      // of this sync.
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
    await _cards.put(change.id, remoteCard);
    await _syncedCards.put(change.id, remoteJson);
    return _Received.changedCards;
  }

  /// Sends every card which differs from what was last synced, and deletes
  /// on the server every card which is gone from this device. Returns how many
  /// were sent.
  Future<int> _send() async {
    var sent = 0;

    for (final card in _cards.values.toList(growable: false)) {
      final json = jsonForServer(card);
      if (_syncedCards.get(card.id) == json) {
        continue;
      }
      await _api.saveCard(card.id, card.toJsonMap());
      await _syncedCards.put(card.id, json);
      sent++;
    }

    final deletedHere = _syncedCards.keys
        .cast<String>()
        .where((id) => !_cards.containsKey(id))
        .toList(growable: false);
    for (final id in deletedHere) {
      await _api.deleteCard(id);
      await _syncedCards.delete(id);
      sent++;
    }

    return sent;
  }

  /// The card the server describes with [data], keeping the pictures [local]
  /// has: those are not synced.
  static LoyaltyCard _cardFromServer(
    Map<String, dynamic> data,
    LoyaltyCard? local,
  ) {
    final card = LoyaltyCard.fromJsonMap(data);
    // fromJsonMap is made for importing, where a card is new; here the card
    // keeps the moments it was created and last edited at.
    final createdAt = data['createdAt'];
    final lastModifiedAt = data['lastModifiedAt'];
    return card.copyWith(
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
    return jsonEncode(card.toJsonMap());
  }
}

/// What taking in one change of the server came down to.
enum _Received { changedCards, nothingToDo, unreadable }
