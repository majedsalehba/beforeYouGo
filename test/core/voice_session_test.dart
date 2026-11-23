import 'dart:async';

import 'package:beforeyougo_voice/voice/src/core/connection_state.dart';
import 'package:beforeyougo_voice/voice/src/core/mock_transport.dart';
import 'package:beforeyougo_voice/voice/src/core/realtime_transport.dart';
import 'package:beforeyougo_voice/voice/src/core/session_config.dart';
import 'package:beforeyougo_voice/voice/src/core/token_provider.dart';
import 'package:beforeyougo_voice/voice/src/core/transcript.dart';
import 'package:beforeyougo_voice/voice/src/core/voice_exceptions.dart';
import 'package:beforeyougo_voice/voice/src/core/voice_session.dart';
import 'package:flutter_test/flutter_test.dart';

/// A short scripted exchange so tests finish quickly.
const List<MockTurn> _script = <MockTurn>[
  MockTurn(user: 'Desert camping trip', assistant: 'Take water and a torch'),
];

MockRealtimeTransport _fastMock({bool autoPlay = true}) => MockRealtimeTransport(
      script: _script,
      typingInterval: const Duration(milliseconds: 1),
      thinkingDelay: const Duration(milliseconds: 1),
      turnGap: const Duration(milliseconds: 1),
      connectDelay: const Duration(milliseconds: 1),
      autoPlay: autoPlay,
    );

const RealtimeCredentials _credentials =
    RealtimeCredentials(clientSecret: 'ek_test');

/// Polls until [condition] holds or the timeout expires, so tests don't depend
/// on exact delta timing.
Future<void> _until(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Records what the session sends, for asserting on session configuration.
class _RecordingTransport implements RealtimeTransport {
  final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<TransportState> _states =
      StreamController<TransportState>.broadcast();
  TransportState _state = TransportState.idle;

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  @override
  Stream<TransportState> get stateChanges => _states.stream;

  @override
  TransportState get state => _state;

  @override
  bool get isMicrophoneEnabled => true;

  @override
  Future<void> connect(RealtimeCredentials credentials) async {
    _state = TransportState.open;
    _states.add(_state);
  }

  @override
  void send(Map<String, dynamic> event) => sent.add(event);

  @override
  Future<void> setMicrophoneEnabled(bool enabled) async {}

  @override
  Future<void> close() async {
    _state = TransportState.closed;
  }

  @override
  Future<void> dispose() async {
    await _events.close();
    await _states.close();
  }
}

/// Fails the way a backend outage does.
class _FailingTokenProvider implements RealtimeTokenProvider {
  @override
  Future<RealtimeCredentials> fetchCredentials() async =>
      throw const VoiceAuthException('The server refused to start a session.');

  @override
  void dispose() {}
}

void main() {
  group('starting a call', () {
    test('reaches connected and transcribes both sides in order', () async {
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: _fastMock,
      );
      addTearDown(session.dispose);

      await session.start();
      expect(session.connectionState, VoiceConnectionState.connected);

      await _until(() =>
          session.transcript.entries.length >= 2 &&
          session.transcript.entries.every((e) => e.isFinal));

      final entries = session.transcript.entries;
      expect(entries.first.speaker, TranscriptSpeaker.user);
      expect(entries.first.text, 'Desert camping trip');
      expect(entries[1].speaker, TranscriptSpeaker.assistant);
      expect(entries[1].text, 'Take water and a torch');
    });

    test('publishes completed lines for the history layer', () async {
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: _fastMock,
      );
      addTearDown(session.dispose);

      final saved = <TranscriptEntry>[];
      session.transcript.finalizedTurns.listen(saved.add);

      await session.start();
      await _until(() => saved.length >= 2);

      expect(saved.map((e) => e.speaker), <TranscriptSpeaker>[
        TranscriptSpeaker.user,
        TranscriptSpeaker.assistant,
      ]);
      expect(saved.every((e) => e.isFinal), isTrue);
    });

    test('moves through the activity states during a turn', () async {
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: _fastMock,
      );
      addTearDown(session.dispose);

      final seen = <ConversationActivity>[];
      session.snapshots.listen((s) {
        if (seen.isEmpty || seen.last != s.activity) seen.add(s.activity);
      });

      await session.start();
      await _until(() => seen.contains(ConversationActivity.assistantSpeaking));

      expect(seen, contains(ConversationActivity.userSpeaking));
      expect(seen, contains(ConversationActivity.assistantSpeaking));
    });

    test('a second start while connecting is ignored', () async {
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: _fastMock,
      );
      addTearDown(session.dispose);

      await Future.wait(<Future<void>>[session.start(), session.start()]);

      expect(session.connectionState, VoiceConnectionState.connected);
    });
  });

  group('failures surface as a readable message', () {
    test('a denied microphone stops the call before any token is fetched',
        () async {
      var tokenFetched = false;
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: () {
          tokenFetched = true;
          return _fastMock();
        },
        ensureMicrophonePermission: () async => false,
      );
      addTearDown(session.dispose);

      await session.start();

      expect(session.connectionState, VoiceConnectionState.error);
      expect(session.lastError, contains('microphone'));
      expect(tokenFetched, isFalse);
    });

    test('a backend failure lands in error state', () async {
      final session = VoiceSession(
        tokenProvider: _FailingTokenProvider(),
        transportFactory: _fastMock,
      );
      addTearDown(session.dispose);

      await session.start();

      expect(session.connectionState, VoiceConnectionState.error);
      expect(session.lastError, 'The server refused to start a session.');
    });

    test('an error state can be retried', () async {
      var attempt = 0;
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: _fastMock,
        ensureMicrophonePermission: () async => attempt++ > 0,
      );
      addTearDown(session.dispose);

      await session.start();
      expect(session.connectionState, VoiceConnectionState.error);

      await session.start();
      expect(session.connectionState, VoiceConnectionState.connected);
      expect(session.lastError, isNull);
    });
  });

  group('stopping and restarting', () {
    test('stop closes the call', () async {
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: _fastMock,
      );
      addTearDown(session.dispose);

      await session.start();
      await session.stop();

      expect(session.connectionState, VoiceConnectionState.closed);
      expect(session.activity, ConversationActivity.idle);
      expect(session.transport, isNull);
    });

    test('start after stop builds a fresh connection', () async {
      final built = <MockRealtimeTransport>[];
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: () {
          final transport = _fastMock();
          built.add(transport);
          return transport;
        },
      );
      addTearDown(session.dispose);

      await session.start();
      await session.stop();
      await session.start();

      expect(session.connectionState, VoiceConnectionState.connected);
      expect(built, hasLength(2),
          reason: 'a closed peer connection cannot be reopened');
    });

    test('starting again clears the previous conversation', () async {
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: _fastMock,
      );
      addTearDown(session.dispose);

      await session.start();
      await _until(() => session.transcript.entries.isNotEmpty);
      await session.stop();

      await session.start();
      expect(session.transcript.entries, isEmpty);
    });
  });

  group('microphone controls', () {
    test('muting keeps the call up', () async {
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: () => _fastMock(autoPlay: false),
      );
      addTearDown(session.dispose);

      await session.start();
      await session.setMicrophoneEnabled(false);

      expect(session.isMicrophoneEnabled, isFalse);
      expect(session.connectionState, VoiceConnectionState.connected);

      await session.toggleMicrophone();
      expect(session.isMicrophoneEnabled, isTrue);
    });

    test('a muted microphone sends no speech, and unmuting resumes it',
        () async {
      // autoPlay is off so the turn starts only when asked, which keeps the
      // mute assertion deterministic instead of racing the script.
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: () => _fastMock(autoPlay: false),
      );
      addTearDown(session.dispose);

      await session.start();
      await session.setMicrophoneEnabled(false);

      session.commitTurn();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(session.transcript.entries, isEmpty,
          reason: 'a muted mic must not produce a user transcript');

      await session.setMicrophoneEnabled(true);
      await _until(() => session.transcript.entries.isNotEmpty);

      expect(session.transcript.entries.first.speaker, TranscriptSpeaker.user);
    });
  });

  group('session configuration — the hand-off to the AI instructions', () {
    test('instructions and audio settings are sent as separate updates',
        () async {
      // Split on purpose: session.update is all-or-nothing, so bundling them
      // means a rejected transcription model silently discards the
      // instructions too and the call runs on generic behaviour.
      final transport = _RecordingTransport();
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: () => transport,
        sessionConfig: const VoiceSessionConfig.defaults(
          instructions: 'Ask where the traveller is going.',
        ),
      );
      addTearDown(session.dispose);

      await session.start();

      expect(transport.sent, hasLength(2));
      expect(
        transport.sent.every((e) => e['type'] == 'session.update'),
        isTrue,
      );

      final behaviour = transport.sent.first['session']! as Map<String, dynamic>;
      expect(behaviour['instructions'], 'Ask where the traveller is going.');
      expect(behaviour.containsKey('audio'), isFalse,
          reason: 'audio settings must not ride along with the instructions');

      final audioSession = transport.sent[1]['session']! as Map<String, dynamic>;
      final input =
          (audioSession['audio']! as Map<String, dynamic>)['input']!
              as Map<String, dynamic>;
      expect((input['transcription']! as Map<String, dynamic>)['model'],
          'gpt-live-transcribe');
      expect((input['turn_detection']! as Map<String, dynamic>)['type'],
          'semantic_vad');
      expect(audioSession.containsKey('instructions'), isFalse);
    });

    test('a config with only instructions sends only one update', () async {
      final transport = _RecordingTransport();
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: () => transport,
        sessionConfig: const VoiceSessionConfig(instructions: 'Be brief.'),
      );
      addTearDown(session.dispose);

      await session.start();

      expect(transport.sent, hasLength(1));
      expect((transport.sent.single['session']! as Map<String, dynamic>)
          ['instructions'], 'Be brief.');
    });

    test('no config means the backend configuration is left alone', () async {
      final transport = _RecordingTransport();
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: () => transport,
      );
      addTearDown(session.dispose);

      await session.start();

      expect(transport.sent, isEmpty);
    });

    test('push-to-talk commits the turn and asks for a reply', () async {
      final transport = _RecordingTransport();
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: () => transport,
        sessionConfig: const VoiceSessionConfig(
          turnDetection: TurnDetectionMode.disabled,
        ),
      );
      addTearDown(session.dispose);

      await session.start();
      expect(session.isPushToTalk, isTrue);
      transport.sent.clear();

      session.commitTurn();

      expect(transport.sent.map((e) => e['type']), <String>[
        'input_audio_buffer.commit',
        'response.create',
      ]);
      expect(session.activity, ConversationActivity.assistantThinking);
    });

    test('typed input is sent as a conversation item', () async {
      final transport = _RecordingTransport();
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: () => transport,
      );
      addTearDown(session.dispose);

      await session.start();
      session.sendText('Going to Jeddah for a wedding');

      expect(transport.sent.map((e) => e['type']), <String>[
        'conversation.item.create',
        'response.create',
      ]);
    });

    test('empty typed input is ignored', () async {
      final transport = _RecordingTransport();
      final session = VoiceSession(
        tokenProvider: const StaticTokenProvider(_credentials),
        transportFactory: () => transport,
      );
      addTearDown(session.dispose);

      await session.start();
      session.sendText('   ');

      expect(transport.sent, isEmpty);
    });
  });

  test('raw events are exposed for the debug panel', () async {
    final session = VoiceSession(
      tokenProvider: const StaticTokenProvider(_credentials),
      transportFactory: _fastMock,
    );
    addTearDown(session.dispose);

    final types = <String>[];
    session.rawEvents.listen((e) => types.add(e['type'] as String));

    await session.start();
    await _until(() => types.contains('response.done'));

    expect(types.first, 'session.created');
    expect(types, contains('input_audio_buffer.speech_started'));
  });
}
