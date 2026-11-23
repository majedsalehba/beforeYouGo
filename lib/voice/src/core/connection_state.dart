/// Lifecycle of the link between the app and the realtime voice service.
///
/// This describes the *transport*: whether we are allowed to use the mic, have
/// a token, and have a live WebRTC peer connection. What is happening *inside*
/// a live conversation is tracked separately by [ConversationActivity], because
/// the two change independently — the connection stays `connected` for the
/// whole call while the activity flips between listening and speaking.
enum VoiceConnectionState {
  /// Nothing is running. This is where the Start button lives.
  idle,

  /// Asking the OS (or the browser) for microphone access.
  requestingPermission,

  /// Asking the backend for a short-lived realtime token.
  fetchingToken,

  /// Negotiating the WebRTC peer connection and opening the data channel.
  connecting,

  /// Audio is flowing both ways and events are arriving. The call is live.
  connected,

  /// Tearing the call down after a Stop.
  closing,

  /// The call ended cleanly.
  closed,

  /// The call could not start, or dropped. See `VoiceSession.lastError`.
  error,
}

/// Convenience checks used by the UI so widgets don't re-implement them.
extension VoiceConnectionStateX on VoiceConnectionState {
  /// A call is live: audio is flowing.
  bool get isLive => this == VoiceConnectionState.connected;

  /// We are working towards a live call — show a spinner, not a Start button.
  bool get isStarting =>
      this == VoiceConnectionState.requestingPermission ||
      this == VoiceConnectionState.fetchingToken ||
      this == VoiceConnectionState.connecting;

  /// The Start button should be tappable.
  bool get canStart =>
      this == VoiceConnectionState.idle ||
      this == VoiceConnectionState.closed ||
      this == VoiceConnectionState.error;

  /// Something is in flight; a second tap should be ignored.
  bool get isBusy => isStarting || this == VoiceConnectionState.closing;

  /// Short label for the Start button and status line.
  String get label => switch (this) {
        VoiceConnectionState.idle => 'Start',
        VoiceConnectionState.requestingPermission => 'Allow microphone…',
        VoiceConnectionState.fetchingToken => 'Connecting…',
        VoiceConnectionState.connecting => 'Connecting…',
        VoiceConnectionState.connected => 'Stop',
        VoiceConnectionState.closing => 'Stopping…',
        VoiceConnectionState.closed => 'Start',
        VoiceConnectionState.error => 'Try again',
      };
}

/// What is happening inside a live conversation.
///
/// Driven by the realtime server's VAD and response events, so it reflects what
/// the model actually heard rather than a local guess.
enum ConversationActivity {
  /// Live, but nobody is talking.
  idle,

  /// The server's voice-activity detector hears the user talking.
  userSpeaking,

  /// The user finished; the model is working on a reply but hasn't spoken yet.
  assistantThinking,

  /// The model is talking — its transcript is streaming in.
  assistantSpeaking,
}

/// Convenience checks used by the UI.
extension ConversationActivityX on ConversationActivity {
  /// Caption shown under the mic button during a call.
  String get label => switch (this) {
        ConversationActivity.idle => 'Listening…',
        ConversationActivity.userSpeaking => 'I can hear you',
        ConversationActivity.assistantThinking => 'Thinking…',
        ConversationActivity.assistantSpeaking => 'Speaking…',
      };

  /// True while the assistant holds the floor; used to allow barge-in hints.
  bool get isAssistantTurn =>
      this == ConversationActivity.assistantThinking ||
      this == ConversationActivity.assistantSpeaking;
}
