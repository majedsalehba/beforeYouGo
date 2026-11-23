/// Normalised realtime events.
///
/// The realtime API sends a wide stream of JSON events and has renamed several
/// of them between revisions. Rather than scatter string comparisons through
/// the session logic, every raw event is mapped once (see
/// `RealtimeEventNormalizer`) into one of the types below. Everything
/// downstream — the transcript store, the state machine, the UI — only ever
/// sees these.
library;

/// Base class for a normalised event. Keeps the [raw] payload so the debug
/// panel can show exactly what arrived.
sealed class RealtimeEvent {
  /// Creates a normalised event wrapping its [raw] JSON payload.
  const RealtimeEvent(this.raw);

  /// The original JSON event as received on the data channel.
  final Map<String, dynamic> raw;

  /// The server's own `type` string, e.g. `response.output_audio_transcript.delta`.
  String get rawType => raw['type'] as String? ?? 'unknown';

  @override
  String toString() => '$runtimeType($rawType)';
}

/// The session is established and configured; it is safe to talk.
final class SessionReady extends RealtimeEvent {
  /// Creates a session-ready event.
  const SessionReady(super.raw);
}

/// A chunk of the *user's* speech was transcribed.
final class UserTranscriptDelta extends RealtimeEvent {
  /// Creates a user transcript delta.
  const UserTranscriptDelta(super.raw, {required this.itemId, required this.delta});

  /// Conversation item this text belongs to.
  final String itemId;

  /// Text to append to that item.
  final String delta;
}

/// The user's utterance is fully transcribed; [transcript] is authoritative.
final class UserTranscriptCompleted extends RealtimeEvent {
  /// Creates a completed user transcript event.
  const UserTranscriptCompleted(
    super.raw, {
    required this.itemId,
    required this.transcript,
  });

  /// Conversation item that finished.
  final String itemId;

  /// The final wording of what the user said.
  final String transcript;
}

/// Transcribing the user's audio failed for this item.
final class UserTranscriptFailed extends RealtimeEvent {
  /// Creates a failed-transcription event.
  const UserTranscriptFailed(super.raw, {required this.itemId, this.message});

  /// Conversation item that failed.
  final String itemId;

  /// Why it failed, when the server says.
  final String? message;
}

/// A chunk of the *assistant's* spoken reply, as text.
///
/// This is what gets written into the on-screen chat while the assistant is
/// still talking, so the user can read back what they need to pack.
final class AssistantTranscriptDelta extends RealtimeEvent {
  /// Creates an assistant transcript delta.
  const AssistantTranscriptDelta(
    super.raw, {
    required this.itemId,
    required this.delta,
  });

  /// Conversation item this text belongs to.
  final String itemId;

  /// Text to append to that item.
  final String delta;
}

/// The assistant finished speaking this item; [transcript] is authoritative.
final class AssistantTranscriptCompleted extends RealtimeEvent {
  /// Creates a completed assistant transcript event.
  const AssistantTranscriptCompleted(
    super.raw, {
    required this.itemId,
    required this.transcript,
  });

  /// Conversation item that finished.
  final String itemId;

  /// The final wording of the assistant's reply.
  final String transcript;
}

/// The server's voice-activity detector heard the user start talking.
final class SpeechStarted extends RealtimeEvent {
  /// Creates a speech-started event.
  const SpeechStarted(super.raw);
}

/// The server's voice-activity detector heard the user stop talking.
final class SpeechStopped extends RealtimeEvent {
  /// Creates a speech-stopped event.
  const SpeechStopped(super.raw);
}

/// The model began producing a reply.
final class ResponseStarted extends RealtimeEvent {
  /// Creates a response-started event.
  const ResponseStarted(super.raw);
}

/// The model finished its reply and the floor is back with the user.
final class ResponseCompleted extends RealtimeEvent {
  /// Creates a response-completed event.
  const ResponseCompleted(super.raw);
}

/// The server reported an error.
final class RealtimeErrorEvent extends RealtimeEvent {
  /// Creates an error event.
  const RealtimeErrorEvent(super.raw, {required this.message, this.code});

  /// Human-readable description, surfaced in the UI.
  final String message;

  /// Machine-readable error code, when the server sends one.
  final String? code;
}

/// An event we don't act on. Kept (rather than dropped) so the debug panel can
/// show it — if the API renames something, it shows up here instead of
/// vanishing, which makes it a quick fix rather than a mystery.
final class UnhandledEvent extends RealtimeEvent {
  /// Creates an unhandled event.
  const UnhandledEvent(super.raw);
}
