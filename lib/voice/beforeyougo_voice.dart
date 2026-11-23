/// Voice chat, microphone controls and the live transcript for BeforeYouGo.
///
/// Maintained by Mohammed Kassem. This is the whole public surface of the
/// module — import this one file and nothing else:
///
/// ```dart
/// import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';
/// ```
///
/// ## Using it from a screen
///
/// ```dart
/// final controller = VoiceSessionController.forApp();
///
/// // ...in build:
/// Stack(
///   children: [
///     Column(
///       children: [
///         Expanded(child: LiveTranscriptView(controller: controller)),
///         VoiceStartButton(controller: controller),
///       ],
///     ),
///     VoiceAudioOutput(controller: controller), // required for audio on web
///   ],
/// )
/// ```
///
/// With no configuration this runs against a scripted mock, so the screen can
/// be built and reviewed before the backend exists. Point it at the real
/// service by passing `backendSessionUrl`, or by building with
/// `--dart-define=BEFOREYOUGO_API_BASE=https://...`.
///
/// ## Saving the conversation
///
/// ```dart
/// controller.finalizedTurns.listen(saveToHistory); // completed lines only
/// ```
library;

export 'src/core/connection_state.dart';
export 'src/core/dev_token_provider.dart';
export 'src/core/mock_transport.dart';
export 'src/core/realtime_events.dart' show RealtimeEvent;
export 'src/core/realtime_transport.dart';
export 'src/core/session_config.dart';
export 'src/core/token_provider.dart';
export 'src/core/transcript.dart';
export 'src/core/transcript_store.dart';
export 'src/core/voice_exceptions.dart';
export 'src/core/voice_session.dart';
export 'src/flutter/microphone.dart';
export 'src/flutter/voice_session_controller.dart';
export 'src/flutter/webrtc_transport.dart';
export 'src/flutter/widgets/debug_event_log.dart';
export 'src/flutter/widgets/live_transcript_view.dart';
export 'src/flutter/widgets/mic_button.dart';
export 'src/flutter/widgets/voice_audio_output.dart';
