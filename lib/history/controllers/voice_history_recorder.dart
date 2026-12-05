import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../voice/beforeyougo_voice.dart';
import '../models/history_models.dart';
import '../repositories/history_data.dart';
import '../repositories/history_repository.dart';

/// Records finalized turns without making the voice session wait for storage.
///
/// Route the call's Start and Stop actions through this recorder. Each
/// subscription closes over its own conversation, so delayed writes and
/// retries always target the call that produced the turn.
class VoiceHistoryRecorder extends ChangeNotifier {
  /// Binds one voice controller to one account's repository.
  VoiceHistoryRecorder({
    required this.voice,
    required this.repository,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  /// Voice controller owned by the caller.
  final VoiceSessionController voice;

  /// Storage for the account that owns this recorder.
  final HistoryRepository repository;

  final DateTime Function() _now;
  final _running = <_Recording, Future<void>>{};
  final _failed = <_Recording, HistoryException>{};
  StreamSubscription<TranscriptEntry>? _subscription;
  String? _conversationId;
  Future<void>? _starting;
  Future<void>? _stopping;
  bool _disposed = false;

  /// Session ID to capture when requesting a checklist for this call.
  String? get conversationId => _conversationId;

  /// Most recent save failure. A failed recording stays queued for retry.
  HistoryException? get writeError =>
      _failed.isEmpty ? null : _failed.values.last;

  /// Whether any storage operation is in flight.
  bool get isSaving => _running.isNotEmpty;

  /// Starts a new call and starts listening before the first turn can arrive.
  Future<void> start() async {
    if (_disposed ||
        _starting != null ||
        _stopping != null ||
        !voice.connectionState.canStart) {
      return;
    }
    final starting = _startCall();
    _starting = starting;
    try {
      await starting;
    } finally {
      _starting = null;
    }
  }

  Future<void> _startCall() async {
    await _detach();
    if (_disposed || _stopping != null) return;

    final now = _now();
    final conversation = ConversationRecord(
      id: newHistoryId(),
      createdAt: now,
      updatedAt: now,
    );
    final recording = _Recording(conversation);
    _conversationId = conversation.id;
    _subscription = voice.finalizedTurns.listen((entry) {
      if (!isSavableMessage(entry)) return;
      final queued = recording.turns[entry.id];
      if (queued != null && !entry.updatedAt.isAfter(queued.updatedAt)) {
        return;
      }
      recording.turns[entry.id] = entry;
      _schedule(recording);
    });

    await voice.start();
    if (voice.connectionState.isLive && _stopping == null) {
      _schedule(recording);
    } else if (!recording.created &&
        !_running.containsKey(recording) &&
        !_failed.containsKey(recording)) {
      _conversationId = null;
      // A pending stop drains finalized turns before detaching its listener.
      if (_stopping == null) await _detach();
    }
  }

  /// Stops the call and releases its subscription while writes finish.
  Future<void> stop() async {
    if (_disposed) return;
    await (_stopping ??= _stopCall().whenComplete(() {
      _stopping = null;
    }));
  }

  Future<void> _stopCall() async {
    // A pending permission or connection request can still open the call.
    // Close it after startup settles so it cannot reopen after Stop.
    try {
      await _starting;
    } finally {
      try {
        await voice.stop();
      } finally {
        await _detach();
      }
    }
  }

  /// Delegates the existing call button's Start and Stop actions.
  Future<void> toggle() => voice.connectionState.isLive ? stop() : start();

  /// Tries failed creates and messages again with their original IDs.
  Future<void> retryFailedWrites() async {
    if (_disposed) return;
    for (final recording in _failed.keys.toList()) {
      _schedule(recording, retry: true);
    }
    await waitForWrites();
  }

  /// Waits for current operations. Check [writeError] for unsuccessful writes.
  Future<void> waitForWrites() async {
    while (_running.isNotEmpty) {
      await Future.wait(_running.values.toList());
    }
  }

  void _schedule(_Recording recording, {bool retry = false}) {
    if (_running.containsKey(recording) ||
        (!retry && _failed.containsKey(recording))) {
      return;
    }
    if (recording.created && recording.turns.isEmpty) return;
    _running[recording] = _save(recording).whenComplete(() {
      _running.remove(recording);
      _schedule(recording);
      _notify();
    });
    _notify();
  }

  Future<void> _save(_Recording recording) async {
    try {
      if (!recording.created) {
        await repository.createConversation(recording.conversation);
        recording.created = true;
      }
      while (recording.turns.isNotEmpty) {
        final entry = recording.turns.values.first;
        await repository.saveMessage(recording.conversation.id, entry);
        if (identical(recording.turns[entry.id], entry)) {
          recording.turns.remove(entry.id);
        }
      }
      _failed.remove(recording);
    } on Object catch (error) {
      _failed[recording] = error is HistoryException
          ? error
          : HistoryException('This conversation could not be saved.',
              cause: error);
    }
  }

  Future<void> _detach() async {
    final subscription = _subscription;
    if (subscription == null) return;

    // finalizedTurns is an async broadcast stream. Let already-published
    // turns reach this call's listener before cancelling it.
    await Future<void>.delayed(Duration.zero);
    await subscription.cancel();
    if (identical(_subscription, subscription)) _subscription = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_detach());
    super.dispose();
  }
}

class _Recording {
  _Recording(this.conversation);

  final ConversationRecord conversation;
  final turns = <String, TranscriptEntry>{};
  bool created = false;
}
