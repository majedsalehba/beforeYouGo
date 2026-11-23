/// Errors this module raises, each carrying a message that is safe to show to
/// the user — a voice UI has nowhere to put a stack trace, so the message is
/// the error handling.
sealed class VoiceException implements Exception {
  /// Creates a voice exception.
  const VoiceException(this.message, {this.cause});

  /// Plain-language description, shown in the UI.
  final String message;

  /// The underlying error, kept for logging.
  final Object? cause;

  /// Includes [cause] — it holds the server's own explanation (an error body,
  /// a socket error), and a message written for a user says nothing a
  /// developer can act on. Printing only the friendly text is the difference
  /// between a two-minute fix and an hour of guessing.
  @override
  String toString() =>
      cause == null ? '$runtimeType: $message' : '$runtimeType: $message (cause: $cause)';
}

/// The app could not get a realtime token from the backend.
final class VoiceAuthException extends VoiceException {
  /// Creates an auth failure.
  const VoiceAuthException(super.message, {super.cause, this.statusCode});

  /// HTTP status returned by the backend, when there was one.
  final int? statusCode;
}

/// The WebRTC connection could not be established, or dropped.
final class VoiceTransportException extends VoiceException {
  /// Creates a transport failure.
  const VoiceTransportException(super.message, {super.cause});
}

/// The user did not grant microphone access.
final class MicrophonePermissionException extends VoiceException {
  /// Creates a permission failure.
  const MicrophonePermissionException([
    super.message =
        'BeforeYouGo needs your microphone to hear you. '
        'Allow microphone access and tap Start again.',
  ]);
}
