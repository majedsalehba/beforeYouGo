/// Metadata shown in the conversation list.
class ConversationRecord {
  /// Creates the record for one call.
  const ConversationRecord({
    required this.id,
    required this.createdAt,
    required this.updatedAt,
    this.preview = '',
    this.isDeleting = false,
  });

  /// Unique across calls, including calls that reuse realtime item IDs.
  final String id;

  /// Time the call started.
  final DateTime createdAt;

  /// Time of the most recent stored turn, or the start of an empty call.
  final DateTime updatedAt;

  /// Most recent completed line, shortened for the conversation list.
  final String preview;

  /// Cleanup began and can be retried if it was interrupted.
  final bool isDeleting;
}

/// Journey information supplied by the structured checklist generator.
class Journey {
  /// Missing journey details can be left empty.
  const Journey({this.destination = '', this.purpose = '', this.duration = ''});

  /// Rebuilds the journey from a stored or generated object.
  factory Journey.fromJson(Map<String, Object?> json) => Journey(
        destination: json['destination'] as String? ?? '',
        purpose: json['purpose'] as String? ?? '',
        duration: json['duration'] as String? ?? '',
      );

  /// Where the traveller is going.
  final String destination;

  /// Why the traveller is going.
  final String purpose;

  /// Human-readable trip length.
  final String duration;

  /// Display name for the trip.
  String get title {
    if (destination.trim().isNotEmpty) return destination.trim();
    if (purpose.trim().isNotEmpty) return purpose.trim();
    return 'Packing checklist';
  }

  /// Fields shared with the generator and Firestore.
  Map<String, Object?> toJson() => {
        'destination': destination,
        'purpose': purpose,
        'duration': duration,
      };
}

/// One checklist item with a stable ID supplied by the generator.
class PackingItem {
  /// Creates an item. Omit [packed] for new generator output.
  const PackingItem({
    required this.itemId,
    required this.item,
    this.category = '',
    this.reason = '',
    this.packed = false,
    this.required = false,
  });

  /// Reads a stored item or structured generator output.
  factory PackingItem.fromJson(Map<String, Object?> json) => PackingItem(
        itemId: json['itemId'] as String,
        item: json['item'] as String,
        category: json['category'] as String? ?? '',
        reason: json['reason'] as String? ?? '',
        packed: json['packed'] as bool? ?? false,
        required: json['required'] as bool? ?? false,
      );

  /// Stable across revisions as long as this is the same item.
  final String itemId;

  /// Item name.
  final String item;

  /// Packing category.
  final String category;

  /// Reason to bring the item.
  final String reason;

  /// Whether the traveller has packed the item.
  final bool packed;

  /// Whether the item is essential.
  final bool required;

  /// Replaces the item's packing status.
  PackingItem withPacked(bool value) => PackingItem(
        itemId: itemId,
        item: item,
        category: category,
        reason: reason,
        packed: value,
        required: required,
      );

  /// Fields stored in a checklist document.
  Map<String, Object?> toJson() => {
        'itemId': itemId,
        'item': item,
        'category': category,
        'reason': reason,
        'packed': packed,
        'required': required,
      };
}

/// Typed handoff from a generator or test fixture to the history repository.
class GeneratedChecklist {
  /// Creates a structured checklist from already decoded generator output.
  GeneratedChecklist(
      {required this.journey, required Iterable<PackingItem> items})
      : items = List.unmodifiable(items);

  /// Journey the items are for.
  final Journey journey;

  /// Items in the order provided by the generator.
  final List<PackingItem> items;
}

/// A saved checklist and the traveller's current packing progress.
class SavedChecklist extends GeneratedChecklist {
  /// Creates the persisted representation of a checklist.
  SavedChecklist({
    required this.id,
    required super.journey,
    required super.items,
    required this.createdAt,
    required this.updatedAt,
    this.conversationId,
  });

  /// Stable ID used to update or delete the checklist.
  final String id;

  /// Source call, when known.
  final String? conversationId;

  /// Time first saved.
  final DateTime createdAt;

  /// Time the last edit or packing change was saved.
  final DateTime updatedAt;

  /// Number of items already packed.
  int get packedCount => items.where((item) => item.packed).length;

  /// Fraction of the list already packed, from zero to one.
  double get progress => items.isEmpty ? 0 : packedCount / items.length;
}
