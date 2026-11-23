import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;

import '../core/connection_state.dart';
import '../core/dev_token_provider.dart';
import '../core/mock_transport.dart';
import '../core/realtime_transport.dart';
import '../core/session_config.dart';
import '../core/token_provider.dart';
import '../core/transcript.dart';
import '../core/voice_session.dart';
import 'microphone.dart';
import 'webrtc_transport.dart';

/// The widget-facing handle on a voice conversation.
///
/// A plain [ChangeNotifier], so it works with whatever the rest of the app
/// uses — `ListenableBuilder`, `provider`, or a direct `addListener`. The Start
/// screen needs to know nothing about WebRTC or realtime events: construct
/// one, call [toggle], and render [transcript].
class VoiceSessionController extends ChangeNotifier {
  /// Wraps an existing session. Use [VoiceSessionController.forApp] unless you
  /// are assembling the pieces yourself in a test.
  VoiceSessionController({required VoiceSession session, this.isUsingMock = false})
      : _session = session {
    _snapshotSub = _session.snapshots.listen(_onSnapshot);
    _transcriptSub = _session.transcript.changes.listen(_onTranscript);
    _rawEventSub = _session.rawEvents.listen(_onRawEvent);
  }

  /// Builds a controller wired for the app.
  ///
  /// Which backend it talks to is decided here, in one place:
  ///
  /// 1. [forceMock] — always the scripted mock.
  /// 2. [backendSessionUrl] (or the `BEFOREYOUGO_API_BASE` dart-define) — the
  ///    team backend mints the token. This is the real path.
  /// 3. An `OPENAI_API_KEY` dart-define — the app mints its own token. Local
  ///    development only, for working on the voice flow before the backend
  ///    route exists. See [DevApiKeyTokenProvider].
  /// 4. Otherwise — the scripted mock.
  ///
  /// Mock is the zero-configuration default on purpose: a fresh clone runs and
  /// demos with no key, no backend and no setup, and nobody is tempted to
  /// paste an API key in to get started. [isUsingMock] is surfaced so the UI
  /// can say so out loud — a mock that looks real is worse than no mock.
  factory VoiceSessionController.forApp({
    Uri? backendSessionUrl,
    VoiceSessionConfig? sessionConfig,
    Map<String, String> backendHeaders = const <String, String>{},
    MicrophoneAccess microphone = const PlatformMicrophoneAccess(),
    bool forceMock = false,
  }) {
    final resolvedUrl = backendSessionUrl ?? _urlFromEnvironment();

    if (!forceMock && resolvedUrl != null) {
      return VoiceSessionController(
        session: VoiceSession(
          tokenProvider: BackendTokenProvider(
            endpoint: resolvedUrl,
            headers: backendHeaders,
          ),
          transportFactory: WebRtcRealtimeTransport.new,
          sessionConfig: sessionConfig,
          ensureMicrophonePermission: microphone.ensureGranted,
        ),
      );
    }

    if (!forceMock && DevApiKeyTokenProvider.isConfigured) {
      return VoiceSessionController(
        session: VoiceSession(
          tokenProvider: DevApiKeyTokenProvider(
            voice: sessionConfig?.voice,
          ),
          transportFactory: WebRtcRealtimeTransport.new,
          sessionConfig: sessionConfig,
          ensureMicrophonePermission: microphone.ensureGranted,
        ),
      );
    }

    return VoiceSessionController(
      isUsingMock: true,
      session: VoiceSession(
        // The mock never spends the token, so a placeholder is honest here.
        tokenProvider: const StaticTokenProvider(
          RealtimeCredentials(clientSecret: 'mock'),
        ),
        transportFactory: MockRealtimeTransport.new,
        sessionConfig: sessionConfig,
        ensureMicrophonePermission: microphone.ensureGranted,
      ),
    );
  }

  /// Base URL of the team backend, supplied at build time:
  /// `flutter run --dart-define=BEFOREYOUGO_API_BASE=https://...`
  static const String apiBaseFromEnvironment =
      String.fromEnvironment('BEFOREYOUGO_API_BASE');

  /// Backend route that mints a session, appended to the base URL.
  static const String sessionPath = '/realtime/session';

  static Uri? _urlFromEnvironment() {
    if (apiBaseFromEnvironment.isEmpty) return null;
    final base = apiBaseFromEnvironment.endsWith('/')
        ? apiBaseFromEnvironment.substring(0, apiBaseFromEnvironment.length - 1)
        : apiBaseFromEnvironment;
    return Uri.tryParse('$base$sessionPath');
  }

  /// How many raw events the debug panel keeps.
  static const int debugEventLimit = 60;

  final VoiceSession _session;

  /// True when the scripted mock is driving the conversation rather than the
  /// real service. Show this in the UI.
  final bool isUsingMock;

  StreamSubscription<VoiceSessionSnapshot>? _snapshotSub;
  StreamSubscription<List<TranscriptEntry>>? _transcriptSub;
  StreamSubscription<Map<String, dynamic>>? _rawEventSub;

  List<TranscriptEntry> _transcript = const <TranscriptEntry>[];
  final List<Map<String, dynamic>> _recentEvents = <Map<String, dynamic>>[];
  WebRtcRealtimeTransport? _watchedTransport;
  MediaStream? _remoteAudioStream;

  /// The session this controller drives, for anything not surfaced here.
  VoiceSession get session => _session;

  /// Where the call is in its lifecycle.
  VoiceConnectionState get connectionState => _session.connectionState;

  /// What is happening inside the call.
  ConversationActivity get activity => _session.activity;

  /// The conversation so far, oldest first.
  List<TranscriptEntry> get transcript => _transcript;

  /// Last error, in language safe to show the user.
  String? get lastError => _session.lastError;

  /// Whether the microphone is sending audio.
  bool get isMicrophoneEnabled => _session.isMicrophoneEnabled;

  /// True when the app, not the server, ends each turn.
  bool get isPushToTalk => _session.isPushToTalk;

  /// Recent raw events, newest last, for the debug panel.
  List<Map<String, dynamic>> get recentEvents =>
      List<Map<String, dynamic>>.unmodifiable(_recentEvents);

  /// The assistant's incoming audio track, once it arrives.
  ///
  /// `VoiceAudioOutput` attaches this to a renderer, which is what makes the
  /// reply audible on the web.
  MediaStream? get remoteAudioStream => _remoteAudioStream;

  /// Nothing has been said yet — show the empty state.
  bool get hasTranscript => _transcript.isNotEmpty;

  /// Completed lines only. This is what a history screen should save.
  Stream<TranscriptEntry> get finalizedTurns => _session.transcript.finalizedTurns;

  /// Starts a call.
  Future<void> start() => _session.start();

  /// Ends a call.
  Future<void> stop() => _session.stop();

  /// What the one big button does: start when idle, stop when live.
  Future<void> toggle() async {
    if (connectionState.isLive) {
      await stop();
    } else if (connectionState.canStart) {
      await start();
    }
  }

  /// Mutes or unmutes without ending the call.
  Future<void> setMicrophoneEnabled(bool enabled) =>
      _session.setMicrophoneEnabled(enabled);

  /// Flips mute.
  Future<void> toggleMicrophone() => _session.toggleMicrophone();

  /// Ends the current turn — the push-to-talk button's release action.
  void commitTurn() => _session.commitTurn();

  /// Sends a typed message, for when it is too loud to talk.
  void sendText(String text) => _session.sendText(text);

  void _onSnapshot(VoiceSessionSnapshot snapshot) {
    _watchRemoteAudio();
    notifyListeners();
  }

  void _onTranscript(List<TranscriptEntry> entries) {
    _transcript = entries;
    notifyListeners();
  }

  void _onRawEvent(Map<String, dynamic> event) {
    _recentEvents.add(event);
    if (_recentEvents.length > debugEventLimit) _recentEvents.removeAt(0);
    // Deliberately no notifyListeners: the debug panel is not worth a rebuild
    // of the whole screen on every delta. It refreshes with the next real
    // state or transcript change, which during a call is continuous anyway.
  }

  /// Follows the current transport's incoming audio.
  ///
  /// A fresh transport is built per call, so the listener is re-attached each
  /// time rather than once in the constructor.
  void _watchRemoteAudio() {
    final transport = _session.transport;
    final webrtc = transport is WebRtcRealtimeTransport ? transport : null;
    if (identical(webrtc, _watchedTransport)) return;

    _watchedTransport?.remoteStream.removeListener(_onRemoteStream);
    _watchedTransport = webrtc;
    if (webrtc == null) {
      _remoteAudioStream = null;
      return;
    }
    webrtc.remoteStream.addListener(_onRemoteStream);
    _remoteAudioStream = webrtc.remoteStream.value;
  }

  void _onRemoteStream() {
    _remoteAudioStream = _watchedTransport?.remoteStream.value;
    notifyListeners();
  }

  @override
  void dispose() {
    _watchedTransport?.remoteStream.removeListener(_onRemoteStream);
    _watchedTransport = null;
    unawaited(_snapshotSub?.cancel());
    unawaited(_transcriptSub?.cancel());
    unawaited(_rawEventSub?.cancel());
    unawaited(_session.dispose());
    super.dispose();
  }
}
