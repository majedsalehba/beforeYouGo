/// Who said a line in the conversation.
enum TranscriptSpeaker {
  /// The traveller using the app.
  user,

  /// The BeforeYouGo assistant.
  assistant,
}

/// One line of the conversation, as shown in the on-screen chat.
///
/// The point of writing the assistant's speech down is that the user should not
/// have to ask twice — so an entry starts as a partial, delta-fed line and then
/// becomes [isFinal], at which point it is safe to persist (Barhesh's history)
/// and safe to treat as the authoritative wording.
class TranscriptEntry {
  /// Creates a transcript line.
  const TranscriptEntry({
    required this.id,
    required this.speaker,
    required this.text,
    required this.createdAt,
    required this.updatedAt,
    this.isFinal = false,
    this.failed = false,
  });

  /// Rebuilds an entry saved by the history layer.
  factory TranscriptEntry.fromJson(Map<String, dynamic> json) {
    final speakerName = json['speaker'] as String?;
    return TranscriptEntry(
      id: json['id'] as String? ?? '',
      speaker: speakerName == 'assistant'
          ? TranscriptSpeaker.assistant
          : TranscriptSpeaker.user,
      text: json['text'] as String? ?? '',
      isFinal: json['isFinal'] as bool? ?? true,
      failed: json['failed'] as bool? ?? false,
      createdAt: _parseDate(json['createdAt']) ?? DateTime.now(),
      updatedAt: _parseDate(json['updatedAt']) ??
          _parseDate(json['createdAt']) ??
          DateTime.now(),
    );
  }

  /// The realtime API's `item_id`. Stable for the life of the line, which is
  /// what lets streaming deltas find the entry they belong to.
  final String id;

  /// Who is talking.
  final TranscriptSpeaker speaker;

  /// What was said so far. While [isFinal] is false this grows as deltas land.
  final String text;

  /// True once the server sent the completed transcript for this line.
  final bool isFinal;

  /// True if transcription failed for this line; [text] may be empty.
  final bool failed;

  /// When the line first appeared.
  final DateTime createdAt;

  /// When the line last changed.
  final DateTime updatedAt;

  /// True while deltas are still arriving — the UI shows a typing indicator.
  bool get isStreaming => !isFinal && !failed;

  /// Copies the entry with selected fields replaced.
  TranscriptEntry copyWith({
    String? text,
    bool? isFinal,
    bool? failed,
    DateTime? updatedAt,
  }) {
    return TranscriptEntry(
      id: id,
      speaker: speaker,
      text: text ?? this.text,
      isFinal: isFinal ?? this.isFinal,
      failed: failed ?? this.failed,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Serialises the line. This is the shape the history layer stores, so keep
  /// it additive — Barhesh reads it back with [TranscriptEntry.fromJson].
  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'speaker': speaker.name,
        'text': text,
        'isFinal': isFinal,
        'failed': failed,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  static DateTime? _parseDate(Object? value) {
    if (value is String) return DateTime.tryParse(value);
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    return null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TranscriptEntry &&
          other.id == id &&
          other.speaker == speaker &&
          other.text == text &&
          other.isFinal == isFinal &&
          other.failed == failed &&
          other.createdAt == createdAt &&
          other.updatedAt == updatedAt;

  @override
  int get hashCode =>
      Object.hash(id, speaker, text, isFinal, failed, createdAt, updatedAt);

  @override
  String toString() =>
      'TranscriptEntry(${speaker.name}, final: $isFinal, "$text")';
}
