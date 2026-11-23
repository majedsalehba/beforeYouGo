import 'dart:async';

import 'connection_state.dart';
import 'event_normalizer.dart';
import 'realtime_events.dart';
import 'realtime_transport.dart';
import 'session_config.dart';
import 'token_provider.dart';
import 'transcript.dart';
import 'transcript_store.dart';
import 'voice_exceptions.dart';

/// Everything the UI needs to paint a frame, in one immutable value.
class VoiceSessionSnapshot {
  /// Creates a snapshot.
  const VoiceSessionSnapshot({
    required this.connectionState,
    required this.activity,
    required this.isMicrophoneEnabled,
    this.lastError,
  });

  /// Where the call is in its lifecycle.
  final VoiceConnectionState connectionState;

  /// What is happening inside the call.
  final ConversationActivity activity;

  /// Whether the mic is currently sending audio.
  final bool isMicrophoneEnabled;

  /// Last error message, in language that can be shown to the user.
  final String? lastError;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VoiceSessionSnapshot &&
          other.connectionState == connectionState &&
          other.activity == activity &&
          other.isMicrophoneEnabled == isMicrophoneEnabled &&
          other.lastError == lastError;

  @override
  int get hashCode =>
      Object.hash(connectionState, activity, isMicrophoneEnabled, lastError);
}

/// Drives one voice conversation from Start to Stop.
///
/// This is the piece the rest of the app talks to. It owns the order of
/// operations — permission, then token, then connection, then configuration —
/// and turns the realtime event stream into a transcript and a state the UI
/// can render.
///
/// Deliberately free of any Flutter import: the whole conversation flow is
/// unit-testable against [MockRealtimeTransport] without a widget tree or a
/// device.
class VoiceSession {
  /// Creates a session.
  ///
  /// [transportFactory] is a factory rather than an instance because a
  /// connection is single-use: after Stop, tapping Start again needs a fresh
  /// peer connection, not a reopened one.
  VoiceSession({
    required RealtimeTokenProvider tokenProvider,
    required RealtimeTransport Function() transportFactory,
    VoiceSessionConfig? sessionConfig,
    Future<bool> Function()? ensureMicrophonePermission,
    DateTime Function()? clock,
  })  : _tokenProvider = tokenProvider,
        _transportFactory = transportFactory,
        _sessionConfig = sessionConfig,
        _ensureMicrophonePermission = ensureMicrophonePermission,
        transcript = TranscriptStore(clock: clock);

  final RealtimeTokenProvider _tokenProvider;
  final RealtimeTransport Function() _transportFactory;
  final VoiceSessionConfig? _sessionConfig;
  final Future<bool> Function()? _ensureMicrophonePermission;

  /// The conversation, live. Listen to `transcript.changes` for the chat and
  /// `transcript.finalizedTurns` for anything that saves history.
  final TranscriptStore transcript;

  final StreamController<VoiceSessionSnapshot> _snapshots =
      StreamController<VoiceSessionSnapshot>.broadcast();
  final StreamController<Map<String, dynamic>> _rawEvents =
      StreamController<Map<String, dynamic>>.broadcast();

  RealtimeTransport? _transport;
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  StreamSubscription<TransportState>? _stateSub;

  VoiceConnectionState _connectionState = VoiceConnectionState.idle;
  ConversationActivity _activity = ConversationActivity.idle;
  bool _microphoneEnabled = true;
  String? _lastError;
  bool _disposed = false;

  /// Fires whenever anything in [snapshot] changes.
  Stream<VoiceSessionSnapshot> get snapshots => _snapshots.stream;

  /// Every raw event as received, for the debug panel. If the service renames
  /// an event, it shows up here — which turns a silent transcript into a
  /// visible, fixable problem.
  Stream<Map<String, dynamic>> get rawEvents => _rawEvents.stream;

  /// Current state of the session.
  VoiceSessionSnapshot get snapshot => VoiceSessionSnapshot(
        connectionState: _connectionState,
        activity: _activity,
        isMicrophoneEnabled: _microphoneEnabled,
        lastError: _lastError,
      );

  /// Where the call is in its lifecycle.
  VoiceConnectionState get connectionState => _connectionState;

  /// What is happening inside the call.
  ConversationActivity get activity => _activity;

  /// Whether the mic is sending audio.
  bool get isMicrophoneEnabled => _microphoneEnabled;

  /// Last error message, or null.
  String? get lastError => _lastError;

  /// The live transport, when there is one. The audio output widget uses this
  /// to find the incoming audio track.
  RealtimeTransport? get transport => _transport;

  /// True when the app decides where a turn ends, rather than the server.
  bool get isPushToTalk => _sessionConfig?.isPushToTalk ?? false;

  /// Starts a call: permission, token, connection, configuration.
  ///
  /// Safe to call twice — a second call while one is in flight is ignored
  /// rather than opening a second microphone.
  Future<void> start() async {
    if (_disposed) return;
    if (_connectionState.isBusy || _connectionState.isLive) return;

    _lastError = null;
    transcript.clear();
    _setActivity(ConversationActivity.idle);

    try {
      await _requestPermission();
      final credentials = await _fetchCredentials();
      await _connect(credentials);
    } on VoiceException catch (error) {
      await _failWith(error.message);
    } on Object catch (error) {
      await _failWith('Something went wrong starting the voice chat: $error');
    }
  }

  Future<void> _requestPermission() async {
    final ensure = _ensureMicrophonePermission;
    if (ensure == null) return;

    _setConnectionState(VoiceConnectionState.requestingPermission);
    final granted = await ensure();
    if (!granted) throw const MicrophonePermissionException();
  }

  Future<RealtimeCredentials> _fetchCredentials() async {
    _setConnectionState(VoiceConnectionState.fetchingToken);
    return _tokenProvider.fetchCredentials();
  }

  Future<void> _connect(RealtimeCredentials credentials) async {
    _setConnectionState(VoiceConnectionState.connecting);

    final transport = _transportFactory();
    _transport = transport;

    // Subscribe before connecting: the first events can arrive while the
    // connect call is still completing.
    _eventSub = transport.events.listen(_handleRawEvent);
    _stateSub = transport.stateChanges.listen(_handleTransportState);

    await transport.connect(credentials);

    // By contract, connect resolves once the event channel is open, so it is
    // safe to configure the session here. Sent as separate events so that a
    // rejected audio setting cannot also discard the assistant's instructions.
    for (final update
        in _sessionConfig?.toSessionUpdateEvents() ?? const <Map<String, dynamic>>[]) {
      transport.send(update);
    }

    _microphoneEnabled = transport.isMicrophoneEnabled;
    _setConnectionState(VoiceConnectionState.connected);
  }

  /// Ends the call and releases the microphone.
  Future<void> stop() async {
    if (_disposed) return;
    if (_connectionState == VoiceConnectionState.idle ||
        _connectionState == VoiceConnectionState.closed) {
      return;
    }

    _setConnectionState(VoiceConnectionState.closing);
    await _teardown();
    _setActivity(ConversationActivity.idle);
    _setConnectionState(VoiceConnectionState.closed);
  }

  /// Mutes or unmutes the microphone without ending the call, so the assistant
  /// can keep talking and unmuting is instant.
  Future<void> setMicrophoneEnabled(bool enabled) async {
    if (_microphoneEnabled == enabled) return;
    await _transport?.setMicrophoneEnabled(enabled);
    _microphoneEnabled = enabled;
    _emitSnapshot();
  }

  /// Flips the microphone between muted and live.
  Future<void> toggleMicrophone() => setMicrophoneEnabled(!_microphoneEnabled);

  /// Ends the current turn and asks for a reply.
  ///
  /// Only needed when automatic turn detection is off — this is what the
  /// push-to-talk button calls on release.
  void commitTurn() {
    final transport = _transport;
    if (transport == null || !_connectionState.isLive) return;

    transport.send(<String, dynamic>{'type': 'input_audio_buffer.commit'});
    transport.send(<String, dynamic>{'type': 'response.create'});
    _setActivity(ConversationActivity.assistantThinking);
  }

  /// Sends a typed message into the voice conversation.
  ///
  /// Useful as a fallback when the room is too loud to talk, and handy for
  /// testing the assistant's replies without speaking.
  void sendText(String text) {
    final transport = _transport;
    if (transport == null || !_connectionState.isLive) return;
    if (text.trim().isEmpty) return;

    transport.send(<String, dynamic>{
      'type': 'conversation.item.create',
      'item': <String, dynamic>{
        'type': 'message',
        'role': 'user',
        'content': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'input_text', 'text': text},
        ],
      },
    });
    transport.send(<String, dynamic>{'type': 'response.create'});
    _setActivity(ConversationActivity.assistantThinking);
  }

  void _handleRawEvent(Map<String, dynamic> raw) {
    if (!_rawEvents.isClosed) _rawEvents.add(raw);
    _apply(RealtimeEventNormalizer.normalize(raw));
  }

  /// Applies one normalised event to the transcript and the activity state.
  void _apply(RealtimeEvent event) {
    switch (event) {
      case UserTranscriptDelta():
        transcript.appendDelta(
          itemId: event.itemId,
          speaker: TranscriptSpeaker.user,
          delta: event.delta,
        );

      case UserTranscriptCompleted():
        transcript.complete(
          itemId: event.itemId,
          speaker: TranscriptSpeaker.user,
          text: event.transcript,
        );

      case UserTranscriptFailed():
        transcript.markFailed(itemId: event.itemId);

      case AssistantTranscriptDelta():
        transcript.appendDelta(
          itemId: event.itemId,
          speaker: TranscriptSpeaker.assistant,
          delta: event.delta,
        );
        _setActivity(ConversationActivity.assistantSpeaking);

      case AssistantTranscriptCompleted():
        transcript.complete(
          itemId: event.itemId,
          speaker: TranscriptSpeaker.assistant,
          text: event.transcript,
        );

      case SpeechStarted():
        // Also covers barge-in: talking over the assistant takes the floor.
        _setActivity(ConversationActivity.userSpeaking);

      case SpeechStopped():
        if (_activity == ConversationActivity.userSpeaking) {
          _setActivity(ConversationActivity.assistantThinking);
        }

      case ResponseStarted():
        _setActivity(ConversationActivity.assistantThinking);

      case ResponseCompleted():
        _setActivity(ConversationActivity.idle);

      case RealtimeErrorEvent():
        _lastError = event.message;
        _emitSnapshot();

      case SessionReady():
      case UnhandledEvent():
        break;
    }
  }

  void _handleTransportState(TransportState state) {
    switch (state) {
      case TransportState.failed:
        // Don't clobber a more specific message set by an error event.
        unawaited(_failWith(
          _lastError ?? 'The voice connection dropped. Tap Start to try again.',
        ));
      case TransportState.closed:
        if (_connectionState.isLive) {
          _setActivity(ConversationActivity.idle);
          _setConnectionState(VoiceConnectionState.closed);
        }
      case TransportState.idle:
      case TransportState.connecting:
      case TransportState.open:
        break;
    }
  }

  Future<void> _failWith(String message) async {
    _lastError = message;
    await _teardown();
    _setActivity(ConversationActivity.idle);
    _setConnectionState(VoiceConnectionState.error);
  }

  /// Closes the transport and drops subscriptions. Never throws: teardown runs
  /// on the error path, and a failure here would mask the real problem.
  Future<void> _teardown() async {
    final transport = _transport;
    _transport = null;

    // Not awaited. Cancelling takes effect immediately — no further events are
    // delivered either way — and the returned future has no resource of its own
    // to wait on. Awaiting it makes Stop depend on stream-controller internals,
    // and under a widget test's fake clock that future may never complete,
    // which leaves the session wedged in `closing` forever.
    unawaited(_eventSub?.cancel());
    _eventSub = null;
    unawaited(_stateSub?.cancel());
    _stateSub = null;

    if (transport == null) return;
    try {
      await transport.close();
      await transport.dispose();
    } on Object {
      // Already failing; nothing useful to do with a teardown error.
    }
  }

  /// Ends any call and releases every resource.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    await _teardown();
    _tokenProvider.dispose();
    await transcript.dispose();
    await _snapshots.close();
    await _rawEvents.close();
  }

  void _setConnectionState(VoiceConnectionState next) {
    if (_connectionState == next) return;
    _connectionState = next;
    _emitSnapshot();
  }

  void _setActivity(ConversationActivity next) {
    if (_activity == next) return;
    _activity = next;
    _emitSnapshot();
  }

  void _emitSnapshot() {
    if (_snapshots.isClosed) return;
    _snapshots.add(snapshot);
  }
}
