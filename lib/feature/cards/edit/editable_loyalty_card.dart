import 'package:cardabase/data/unique_id.dart';
import 'package:cardabase/feature/cards/loyalty_card.dart';
import 'package:cardabase/util/list_notifier.dart';
import 'package:flutter/widgets.dart';

class EditableLoyaltyCard {
  const EditableLoyaltyCard({
    required this.id,
    required this.barcode,
    required this.name,
    required this.color,
    required this.tags,
    required this.notes,
    required this.frontImagePath,
    required this.backImagePath,
    required this.useFrontImageOverlay,
    required this.points,
    required this.requiresAuth,
    required this.hideName,
    required this.createdAt,
    required this.usePoints,
    required this.usedCount,
    required this.cardId,
    required this.cloudId,
  });

  EditableLoyaltyCard.createNew()
      : this(
          id: ValueNotifier(generateUniqueId()),
          barcode: EditableBarcode.createNew(),
          name: TextEditingController(),
          color: ValueNotifier(LoyaltyCard.defaultColor),
          tags: ListNotifier(const []),
          notes: TextEditingController(),
          frontImagePath: ValueNotifier(null),
          backImagePath: ValueNotifier(null),
          useFrontImageOverlay: ValueNotifier(false),
          points: ValueNotifier(0),
          requiresAuth: ValueNotifier(false),
          hideName: ValueNotifier(false),
          createdAt: ValueNotifier(DateTime.now().toUtc()),
          usePoints: ValueNotifier(false),
          usedCount: 0,
          cardId: TextEditingController(),
          cloudId: null,
        );

  factory EditableLoyaltyCard.fromValue(LoyaltyCard value) {
    return EditableLoyaltyCard(
      id: ValueNotifier(value.id),
      barcode: EditableBarcode.fromValue(value.barcode),
      name: TextEditingController(text: value.name),
      color: ValueNotifier(value.color),
      tags: ListNotifier(value.tags.toList()),
      notes: TextEditingController(text: value.notes),
      frontImagePath: ValueNotifier(value.frontImagePath),
      backImagePath: ValueNotifier(value.backImagePath),
      useFrontImageOverlay: ValueNotifier(value.useFrontImageOverlay),
      points: ValueNotifier(value.points),
      requiresAuth: ValueNotifier(value.requiresAuth),
      hideName: ValueNotifier(value.hideName),
      createdAt: ValueNotifier(value.createdAt),
      usePoints: ValueNotifier(value.usePoints),
      usedCount: value.usedCount,
      cardId: TextEditingController(text: value.cardId),
      cloudId: value.cloudId,
    );
  }

  // Some fields feel like they should be readonly instead of `ValueNotifier`.
  // This is done to enable the `loadValue` method.

  final ValueNotifier<String> id;
  final EditableBarcode barcode;
  final TextEditingController name;
  final ValueNotifier<Color?> color;
  final ListNotifier<String> tags;
  final TextEditingController notes;
  final ValueNotifier<String?> frontImagePath;
  final ValueNotifier<String?> backImagePath;
  final ValueNotifier<bool> useFrontImageOverlay;
  final ValueNotifier<int> points;
  final ValueNotifier<bool> requiresAuth;
  final ValueNotifier<bool> hideName;
  final ValueNotifier<DateTime> createdAt;
  final ValueNotifier<bool> usePoints;
  final int usedCount;
  final TextEditingController cardId;

  /// Not editable: it is only carried over, so an edited card stays the same
  /// card on the cloud sync server.
  final String? cloudId;

  void loadValue(LoyaltyCard value) {
    id.value = value.id;
    barcode.loadValue(value.barcode);
    name.text = value.name;
    color.value = value.color;
    tags.value = value.tags.toList(growable: false);
    notes.text = value.notes ?? '';
    frontImagePath.value = value.frontImagePath;
    backImagePath.value = value.backImagePath;
    useFrontImageOverlay.value = value.useFrontImageOverlay;
    points.value = value.points;
    requiresAuth.value = value.requiresAuth;
    hideName.value = value.hideName;
    usePoints.value = value.usePoints;
    cardId.text = value.cardId ?? '';
    // usedCount is final, so we don't update it here.
    // This is fine as loadValue is mainly used for settings, not card editing
    // where you'd change the card you're looking at.
  }

  LoyaltyCard seal() {
    return LoyaltyCard(
      id: id.value,
      barcode: barcode.seal(),
      name: name.text,
      color: color.value,
      tags: tags.value.toSet(),
      notes: notes.text.isEmpty ? null : notes.text,
      frontImagePath: frontImagePath.value,
      backImagePath: backImagePath.value,
      useFrontImageOverlay: useFrontImageOverlay.value,
      points: points.value,
      requiresAuth: requiresAuth.value,
      hideName: hideName.value,
      createdAt: createdAt.value,
      lastModifiedAt: DateTime.now().toUtc(),
      usePoints: usePoints.value,
      usedCount: usedCount,
      cardId: cardId.text.isEmpty ? null : cardId.text,
      cloudId: cloudId,
    );
  }

  void dispose() {
    id.dispose();
    barcode.dispose();
    name.dispose();
    color.dispose();
    tags.dispose();
    notes.dispose();
    frontImagePath.dispose();
    backImagePath.dispose();
    useFrontImageOverlay.dispose();
    points.dispose();
    requiresAuth.dispose();
    hideName.dispose();
    usePoints.dispose();
    cardId.dispose();
  }
}

class EditableBarcode {
  EditableBarcode({
    required this.data,
    required this.type,
  });

  EditableBarcode.createNew()
      : this(
          data: TextEditingController(),
          type: ValueNotifier(null),
        );

  factory EditableBarcode.fromValue(Barcode value) {
    return EditableBarcode(
      data: TextEditingController(text: value.data),
      type: ValueNotifier(value.type),
    );
  }

  final TextEditingController data;
  final ValueNotifier<BarcodeType?> type;

  void loadValue(Barcode value) {
    data.text = value.data;
    type.value = value.type;
  }

  Barcode seal() {
    return Barcode(
      data: data.text,
      type: type.value,
    );
  }

  void dispose() {
    data.dispose();
    type.dispose();
  }
}
