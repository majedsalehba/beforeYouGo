import 'realtime_events.dart';

/// Turns raw realtime JSON into the [RealtimeEvent] types the app understands.
///
/// This is deliberately the *only* place in the module that compares event
/// `type` strings. The realtime API has renamed transcript events between
/// revisions (`response.audio_transcript.delta` became
/// `response.output_audio_transcript.delta`), so pinning names in several files
/// would mean hunting them down mid-demo. Here, a rename is a one-line fix —
/// and the suffix fallbacks below usually absorb it without any fix at all.
abstract final class RealtimeEventNormalizer {
  // Current names.
  static const String _userDelta =
      'conversation.item.input_audio_transcription.delta';
  static const String _userCompleted =
      'conversation.item.input_audio_transcription.completed';
  static const String _userFailed =
      'conversation.item.input_audio_transcription.failed';
  static const String _assistantDelta = 'response.output_audio_transcript.delta';
  static const String _assistantDone = 'response.output_audio_transcript.done';

  // Older names, still emitted by some deployments.
  static const String _legacyAssistantDelta = 'response.audio_transcript.delta';
  static const String _legacyAssistantDone = 'response.audio_transcript.done';

  /// Maps one raw event to its normalised form. Never throws: a malformed or
  /// unrecognised payload becomes an [UnhandledEvent] so the stream survives.
  static RealtimeEvent normalize(Map<String, dynamic> raw) {
    final type = raw['type'] as String? ?? '';

    switch (type) {
      case 'session.created':
      case 'session.updated':
        return SessionReady(raw);

      case _userDelta:
        return UserTranscriptDelta(
          raw,
          itemId: _itemId(raw),
          delta: _text(raw, const ['delta', 'text', 'transcript']),
        );

      case _userCompleted:
        return UserTranscriptCompleted(
          raw,
          itemId: _itemId(raw),
          transcript: _text(raw, const ['transcript', 'text', 'delta']),
        );

      case _userFailed:
        return UserTranscriptFailed(raw, itemId: _itemId(raw), message: _errorMessage(raw));

      case _assistantDelta:
      case _legacyAssistantDelta:
        return AssistantTranscriptDelta(
          raw,
          itemId: _itemId(raw),
          delta: _text(raw, const ['delta', 'text', 'transcript']),
        );

      case _assistantDone:
      case _legacyAssistantDone:
        return AssistantTranscriptCompleted(
          raw,
          itemId: _itemId(raw),
          transcript: _text(raw, const ['transcript', 'text', 'delta']),
        );

      case 'input_audio_buffer.speech_started':
        return SpeechStarted(raw);

      case 'input_audio_buffer.speech_stopped':
      case 'input_audio_buffer.committed':
        return SpeechStopped(raw);

      case 'response.created':
        return ResponseStarted(raw);

      case 'response.done':
      case 'response.completed':
      case 'response.cancelled':
        return ResponseCompleted(raw);

      case 'error':
      case 'response.failed':
        return RealtimeErrorEvent(
          raw,
          message: _errorMessage(raw) ?? 'The voice service reported an error.',
          code: _errorCode(raw),
        );
    }

    return _fallback(type, raw);
  }

  /// Name-shape fallbacks, so a renamed event still lands in the right bucket.
  ///
  /// Order matters: `input_audio_transcription` contains `audio_transcript` as
  /// a substring, so user transcription must be tested before the assistant
  /// branch or every user line would be attributed to the assistant.
  static RealtimeEvent _fallback(String type, Map<String, dynamic> raw) {
    if (type.contains('input_audio_transcription')) {
      if (type.endsWith('.delta')) {
        return UserTranscriptDelta(
          raw,
          itemId: _itemId(raw),
          delta: _text(raw, const ['delta', 'text']),
        );
      }
      if (type.endsWith('.completed') || type.endsWith('.done')) {
        return UserTranscriptCompleted(
          raw,
          itemId: _itemId(raw),
          transcript: _text(raw, const ['transcript', 'text']),
        );
      }
      if (type.endsWith('.failed')) {
        return UserTranscriptFailed(raw, itemId: _itemId(raw), message: _errorMessage(raw));
      }
      return UnhandledEvent(raw);
    }

    if (type.contains('audio_transcript')) {
      if (type.endsWith('.delta')) {
        return AssistantTranscriptDelta(
          raw,
          itemId: _itemId(raw),
          delta: _text(raw, const ['delta', 'text']),
        );
      }
      if (type.endsWith('.done') || type.endsWith('.completed')) {
        return AssistantTranscriptCompleted(
          raw,
          itemId: _itemId(raw),
          transcript: _text(raw, const ['transcript', 'text']),
        );
      }
    }

    return UnhandledEvent(raw);
  }

  /// Finds the conversation item id, which moves around between event shapes.
  static String _itemId(Map<String, dynamic> raw) {
    final direct = raw['item_id'];
    if (direct is String && direct.isNotEmpty) return direct;

    final item = raw['item'];
    if (item is Map) {
      final nested = item['id'];
      if (nested is String && nested.isNotEmpty) return nested;
    }

    final responseId = raw['response_id'];
    if (responseId is String && responseId.isNotEmpty) return responseId;

    // No id at all: group this text under a per-event-type bucket rather than
    // dropping it, so the line still reaches the chat.
    return 'anonymous:${raw['type'] ?? 'unknown'}';
  }

  /// Reads the first populated text field out of [keys].
  static String _text(Map<String, dynamic> raw, List<String> keys) {
    for (final key in keys) {
      final value = raw[key];
      if (value is String && value.isNotEmpty) return value;
    }
    return '';
  }

  static String? _errorMessage(Map<String, dynamic> raw) {
    final error = raw['error'];
    if (error is Map) {
      final message = error['message'];
      if (message is String && message.isNotEmpty) return message;
    }
    if (error is String && error.isNotEmpty) return error;

    final message = raw['message'];
    if (message is String && message.isNotEmpty) return message;
    return null;
  }

  static String? _errorCode(Map<String, dynamic> raw) {
    final error = raw['error'];
    if (error is Map) {
      final code = error['code'];
      if (code is String && code.isNotEmpty) return code;
    }
    return null;
  }
}
