/// How the realtime server should decide when the user has finished talking.
enum TurnDetectionMode {
  /// The server guesses from meaning as well as silence. Feels the most
  /// natural in conversation and is the default for BeforeYouGo.
  semanticVad,

  /// Plain silence detection with tunable thresholds. Steadier in a noisy
  /// room, which matters if the app is used at an airport or a bus stop.
  serverVad,

  /// No automatic detection — the app decides when a turn ends. This is what
  /// push-to-talk uses: hold to talk, release to send.
  disabled,
}

/// Optional overrides applied to a realtime session once it opens.
///
/// **Who owns what.** The assistant's instructions, follow-up questions and
/// checklist wording are Faisal's; this class only carries them. There are two
/// legitimate places that configuration can be applied — baked into the token
/// the backend mints, or sent as a `session.update` from the app — and the
/// team hasn't fixed one. So the module supports both: pass a config and it is
/// sent on connect, pass nothing (the default) and whatever the backend baked
/// in is left untouched. Neither choice blocks the other.
class VoiceSessionConfig {
  /// Speech-to-text model for the user's audio, lowest latency. The default.
  static const String transcribeLowLatency = 'gpt-live-transcribe';

  /// Higher-accuracy alternative; transcribes after a turn is committed rather
  /// than while it is being spoken.
  static const String transcribeAccurate = 'gpt-transcribe';

  /// Streaming alternative. Try this one first if the default is rejected.
  static const String transcribeWhisper = 'gpt-realtime-whisper';

  /// The speech-to-speech model, set when the token is minted rather than
  /// here. Note that `gpt-live-1.1` is a newer voice model but speaks only the
  /// separate Live API (`/v1/live/sessions`), not the Realtime API this
  /// module uses — it is not a drop-in replacement.
  static const String realtimeModel = 'gpt-realtime-2.1';

  /// Creates a config. Every field is optional; only the ones set are sent.
  const VoiceSessionConfig({
    this.instructions,
    this.voice,
    this.transcriptionModel,
    this.transcriptionLanguages,
    this.turnDetection,
    this.vadThreshold,
    this.vadSilenceDurationMs,
    this.vadPrefixPaddingMs,
    this.tools,
    this.extraSessionFields,
  });

  /// Sensible defaults for the app, used by the demo harness.
  ///
  /// Transcription is switched on explicitly: a speech-to-speech session will
  /// happily talk without ever transcribing the user, and then the chat only
  /// shows half the conversation.
  const VoiceSessionConfig.defaults({String? instructions})
      : this(
          instructions: instructions,
          transcriptionModel: transcribeLowLatency,
          turnDetection: TurnDetectionMode.semanticVad,
        );

  /// System prompt for the assistant. Owned by Faisal.
  final String? instructions;

  /// Which synthesised voice speaks the reply.
  final String? voice;

  /// Speech-to-text model used for the *user's* audio. Without this the user's
  /// side of the conversation never appears in the chat.
  final String? transcriptionModel;

  /// Expected spoken languages as ISO codes, e.g. `['en', 'ar']`. Helps a lot
  /// when the traveller switches language mid-sentence.
  final List<String>? transcriptionLanguages;

  /// How end-of-turn is detected. See [TurnDetectionMode].
  final TurnDetectionMode? turnDetection;

  /// Server-VAD only: how loud counts as speech, 0.0–1.0.
  final double? vadThreshold;

  /// Server-VAD only: silence before a turn is considered over.
  final int? vadSilenceDurationMs;

  /// Server-VAD only: audio kept from before speech was detected, so the first
  /// syllable isn't clipped.
  final int? vadPrefixPaddingMs;

  /// Tool definitions the model may call. Owned by Faisal.
  final List<Map<String, dynamic>>? tools;

  /// Escape hatch for session fields this class doesn't model yet. Merged last,
  /// so it wins — useful if the API gains a field mid-hackathon.
  final Map<String, dynamic>? extraSessionFields;

  /// True when there is nothing to send and the backend's configuration should
  /// be left alone.
  bool get isEmpty =>
      instructions == null &&
      voice == null &&
      transcriptionModel == null &&
      transcriptionLanguages == null &&
      turnDetection == null &&
      tools == null &&
      (extraSessionFields == null || extraSessionFields!.isEmpty);

  /// Builds the `session.update` client events to send on connect. Empty when
  /// [isEmpty] — which is how "don't touch the backend's configuration" is
  /// expressed.
  ///
  /// Deliberately **two** events rather than one. A `session.update` is
  /// all-or-nothing: if the server dislikes one field it rejects the whole
  /// event. Putting the assistant's instructions in the same message as the
  /// audio settings means a wrong transcription model doesn't just cost the
  /// transcript — it silently takes the instructions down with it, and the
  /// call still works, just generic. Split, they fail independently, and the
  /// debug panel shows exactly which one was refused.
  List<Map<String, dynamic>> toSessionUpdateEvents() {
    if (isEmpty) return const <Map<String, dynamic>>[];

    final events = <Map<String, dynamic>>[];

    final behaviour = <String, dynamic>{
      if (instructions != null) 'instructions': instructions,
      if (tools != null) 'tools': tools,
      ...?extraSessionFields,
    };
    if (behaviour.isNotEmpty) {
      events.add(<String, dynamic>{
        'type': 'session.update',
        'session': <String, dynamic>{'type': 'realtime', ...behaviour},
      });
    }

    final audioEvent = _audioUpdateEvent();
    if (audioEvent != null) events.add(audioEvent);

    return events;
  }

  /// The audio half of the configuration: transcription and turn detection.
  Map<String, dynamic>? _audioUpdateEvent() {
    final input = <String, dynamic>{};
    if (transcriptionModel != null || transcriptionLanguages != null) {
      input['transcription'] = <String, dynamic>{
        if (transcriptionModel != null) 'model': transcriptionModel,
        if (transcriptionLanguages != null) 'languages': transcriptionLanguages,
      };
    }
    if (turnDetection != null) {
      // An explicit null switches automatic turn detection off, which is what
      // push-to-talk needs — so the key is always written when a mode is set.
      input['turn_detection'] = _turnDetectionJson();
    }

    final output = <String, dynamic>{
      if (voice != null) 'voice': voice,
    };

    final audio = <String, dynamic>{
      if (input.isNotEmpty) 'input': input,
      if (output.isNotEmpty) 'output': output,
    };
    if (audio.isEmpty) return null;

    return <String, dynamic>{
      'type': 'session.update',
      'session': <String, dynamic>{'type': 'realtime', 'audio': audio},
    };
  }

  Map<String, dynamic>? _turnDetectionJson() {
    switch (turnDetection!) {
      case TurnDetectionMode.disabled:
        return null;
      case TurnDetectionMode.semanticVad:
        return <String, dynamic>{'type': 'semantic_vad'};
      case TurnDetectionMode.serverVad:
        return <String, dynamic>{
          'type': 'server_vad',
          if (vadThreshold != null) 'threshold': vadThreshold,
          if (vadPrefixPaddingMs != null) 'prefix_padding_ms': vadPrefixPaddingMs,
          if (vadSilenceDurationMs != null)
            'silence_duration_ms': vadSilenceDurationMs,
        };
    }
  }

  /// True when the app, not the server, decides where a turn ends.
  bool get isPushToTalk => turnDetection == TurnDetectionMode.disabled;

  /// Copies the config with selected fields replaced.
  VoiceSessionConfig copyWith({
    String? instructions,
    String? voice,
    String? transcriptionModel,
    List<String>? transcriptionLanguages,
    TurnDetectionMode? turnDetection,
    List<Map<String, dynamic>>? tools,
    Map<String, dynamic>? extraSessionFields,
  }) {
    return VoiceSessionConfig(
      instructions: instructions ?? this.instructions,
      voice: voice ?? this.voice,
      transcriptionModel: transcriptionModel ?? this.transcriptionModel,
      transcriptionLanguages:
          transcriptionLanguages ?? this.transcriptionLanguages,
      turnDetection: turnDetection ?? this.turnDetection,
      vadThreshold: vadThreshold,
      vadSilenceDurationMs: vadSilenceDurationMs,
      vadPrefixPaddingMs: vadPrefixPaddingMs,
      tools: tools ?? this.tools,
      extraSessionFields: extraSessionFields ?? this.extraSessionFields,
    );
  }
}
