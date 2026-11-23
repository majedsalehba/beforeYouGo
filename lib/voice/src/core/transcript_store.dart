import 'dart:async';

import 'transcript.dart';

/// Holds the conversation as it is spoken and keeps the on-screen chat in sync.
///
/// Two different consumers need two different things, so the store exposes two
/// streams:
///
/// * [changes] fires on every delta — this drives the live chat, which is the
///   whole point of writing the assistant's speech down: the user can read the
///   list instead of asking the assistant to repeat itself.
/// * [finalizedTurns] fires once per completed line — this is what the history
///   layer persists. Saving on every delta would write dozens of partial rows
///   per sentence, so anything that stores conversations listens here.
class TranscriptStore {
  /// Creates a store. [clock] is injectable so tests get deterministic stamps.
  TranscriptStore({DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final DateTime Function() _now;

  /// Insertion-ordered: a Dart map preserves the order keys were first added,
  /// which is the order the lines were spoken.
  final Map<String, TranscriptEntry> _entries = <String, TranscriptEntry>{};

  final StreamController<List<TranscriptEntry>> _changes =
      StreamController<List<TranscriptEntry>>.broadcast();
  final StreamController<TranscriptEntry> _finalized =
      StreamController<TranscriptEntry>.broadcast();

  /// The conversation so far, oldest first. Safe to hand straight to a
  /// ListView.
  List<TranscriptEntry> get entries => List<TranscriptEntry>.unmodifiable(_entries.values);

  /// Fires whenever any line is added or changed. Drives the live chat.
  Stream<List<TranscriptEntry>> get changes => _changes.stream;

  /// Fires once per completed line. This is the hook for saved history.
  Stream<TranscriptEntry> get finalizedTurns => _finalized.stream;

  /// True when nothing has been said yet — used to show the empty state.
  bool get isEmpty => _entries.isEmpty;

  /// Appends streamed text to the line identified by [itemId], creating it on
  /// first sight. Deltas that arrive after the line was completed are ignored,
  /// because the completed transcript is authoritative.
  void appendDelta({
    required String itemId,
    required TranscriptSpeaker speaker,
    required String delta,
  }) {
    if (delta.isEmpty) return;

    final existing = _entries[itemId];
    if (existing == null) {
      final timestamp = _now();
      _entries[itemId] = TranscriptEntry(
        id: itemId,
        speaker: speaker,
        text: delta,
        createdAt: timestamp,
        updatedAt: timestamp,
      );
    } else {
      if (existing.isFinal) return;
      _entries[itemId] = existing.copyWith(
        text: existing.text + delta,
        updatedAt: _now(),
      );
    }
    _emitChange();
  }

  /// Marks a line complete using the server's authoritative [text].
  ///
  /// The server's wording replaces whatever the deltas accumulated — deltas can
  /// drop under load, and a half-written packing list is worse than none.
  /// Calling this twice for the same line is a no-op, so the history layer
  /// never double-saves.
  void complete({
    required String itemId,
    required TranscriptSpeaker speaker,
    required String text,
  }) {
    final existing = _entries[itemId];
    final resolved = text.isNotEmpty ? text : (existing?.text ?? '');

    // Silence, or speech the transcriber couldn't make out. Don't leave an
    // empty bubble sitting in the chat.
    if (resolved.trim().isEmpty) {
      if (existing != null) {
        _entries.remove(itemId);
        _emitChange();
      }
      return;
    }

    if (existing != null && existing.isFinal && existing.text == resolved) {
      return;
    }

    final timestamp = _now();
    final entry = existing?.copyWith(
          text: resolved,
          isFinal: true,
          updatedAt: timestamp,
        ) ??
        TranscriptEntry(
          id: itemId,
          speaker: speaker,
          text: resolved,
          isFinal: true,
          createdAt: timestamp,
          updatedAt: timestamp,
        );

    _entries[itemId] = entry;
    _emitChange();
    if (!_finalized.isClosed) _finalized.add(entry);
  }

  /// Marks a line as un-transcribable. Any text captured so far is kept and
  /// flagged, but it is not published to [finalizedTurns] — there is nothing
  /// trustworthy to save.
  void markFailed({required String itemId}) {
    final existing = _entries[itemId];
    if (existing == null) return;

    if (existing.text.trim().isEmpty) {
      _entries.remove(itemId);
    } else {
      _entries[itemId] =
          existing.copyWith(isFinal: true, failed: true, updatedAt: _now());
    }
    _emitChange();
  }

  /// Drops the conversation, e.g. when a new call starts.
  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    _emitChange();
  }

  /// Closes the streams. Call from the owner's dispose.
  Future<void> dispose() async {
    await _changes.close();
    await _finalized.close();
  }

  void _emitChange() {
    if (_changes.isClosed) return;
    _changes.add(entries);
  }
}
