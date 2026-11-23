import 'dart:async';

import 'realtime_transport.dart';

/// One scripted exchange for [MockRealtimeTransport].
class MockTurn {
  /// Creates a scripted turn.
  const MockTurn({required this.user, required this.assistant});

  /// What the traveller is pretended to have said.
  final String user;

  /// How the assistant replies.
  final String assistant;
}

/// A scripted stand-in for the real connection.
///
/// This exists so the app is demoable with no API key, no backend and no
/// network — which matters three ways during a hackathon: the UI can be built
/// and reviewed before the backend route exists, the whole conversation flow
/// is unit-testable without mocking WebRTC, and if the venue wifi dies five
/// minutes before judging there is still something to show.
///
/// It emits the same event names the real service does, so nothing downstream
/// can tell the difference.
class MockRealtimeTransport implements RealtimeTransport {
  /// Creates a scripted transport.
  MockRealtimeTransport({
    this.script = defaultScript,
    this.typingInterval = const Duration(milliseconds: 55),
    this.thinkingDelay = const Duration(milliseconds: 700),
    this.turnGap = const Duration(seconds: 2),
    this.connectDelay = const Duration(milliseconds: 450),
    this.autoPlay = true,
  });

  /// A plausible BeforeYouGo conversation: the traveller says where they are
  /// going and why, and gets back the things they need to take.
  static const List<MockTurn> defaultScript = <MockTurn>[
    MockTurn(
      user:
          "I'm driving out to the desert this weekend for two nights of camping "
          'with three friends.',
      assistant:
          "Two nights camping in the desert with three friends — here's what I'd "
          'make sure you have. Water first: about four litres per person per day, '
          'so roughly twenty-four litres for the group. Then a sleeping bag rated '
          'for cold nights, because the desert drops sharply after dark, and a '
          'warm layer you can actually sleep in. For the car, check your spare '
          'tyre and jack before you leave, and take a tyre pressure gauge so you '
          'can air down for sand and back up for the road. Bring a shovel and a '
          'tow strap in case someone gets stuck. Finally: sunscreen, a torch with '
          'spare batteries, and tell someone outside the group where you are '
          'going and when you expect to be back.',
    ),
    MockTurn(
      user: "We're not taking a cooler. Does that change the food side?",
      assistant:
          'It does — without a cooler, plan around food that is happy at desert '
          'temperatures. Tinned tuna or beans, rice and pasta, flatbread, peanut '
          'butter, dried fruit and nuts all travel well. Skip fresh meat and '
          'dairy entirely for a two-night trip with no ice. Take a small gas '
          'stove and a spare canister so you can cook and make tea, and pack a '
          'rubbish bag to carry everything back out with you.',
    ),
  ];

  /// The conversation to play.
  final List<MockTurn> script;

  /// Delay between streamed words.
  final Duration typingInterval;

  /// Pause between the user finishing and the reply starting.
  final Duration thinkingDelay;

  /// Pause between scripted exchanges.
  final Duration turnGap;

  /// Simulated connection setup time.
  final Duration connectDelay;

  /// Whether the script plays by itself once connected.
  final bool autoPlay;

  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<TransportState> _stateChanges =
      StreamController<TransportState>.broadcast();

  TransportState _state = TransportState.idle;
  bool _microphoneEnabled = true;
  bool _closed = false;
  int _turnIndex = 0;

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  @override
  Stream<TransportState> get stateChanges => _stateChanges.stream;

  @override
  TransportState get state => _state;

  @override
  bool get isMicrophoneEnabled => _microphoneEnabled;

  @override
  Future<void> connect(RealtimeCredentials credentials) async {
    _setState(TransportState.connecting);
    await _wait(connectDelay);
    if (_closed) return;

    _emit(<String, dynamic>{
      'type': 'session.created',
      'session': <String, dynamic>{'id': 'mock_session', 'model': 'mock'},
    });
    _setState(TransportState.open);

    if (autoPlay) unawaited(_playScript());
  }

  @override
  void send(Map<String, dynamic> event) {
    if (_state != TransportState.open) return;
    // Honour an explicit request for a reply, which is what push-to-talk does.
    if (event['type'] == 'response.create' && !autoPlay) {
      unawaited(_playNextTurn());
    }
  }

  @override
  Future<void> setMicrophoneEnabled(bool enabled) async {
    _microphoneEnabled = enabled;
  }

  @override
  Future<void> close() async {
    _closed = true;
    _setState(TransportState.closed);
  }

  @override
  Future<void> dispose() async {
    _closed = true;
    await _events.close();
    await _stateChanges.close();
  }

  Future<void> _playScript() async {
    while (!_closed && _turnIndex < script.length) {
      await _playNextTurn();
      if (_closed) return;
      await _wait(turnGap);
    }
  }

  Future<void> _playNextTurn() async {
    if (_closed || _turnIndex >= script.length) return;
    final turn = script[_turnIndex++];
    final userItem = 'mock_user_$_turnIndex';
    final assistantItem = 'mock_assistant_$_turnIndex';

    // A muted microphone means the service hears nothing at all, so the
    // scripted user turn waits rather than talking through the mute.
    while (!_closed && !_microphoneEnabled) {
      await _wait(const Duration(milliseconds: 120));
    }
    if (_closed) return;

    _emit(<String, dynamic>{'type': 'input_audio_buffer.speech_started'});
    await _streamWords(
      text: turn.user,
      type: 'conversation.item.input_audio_transcription.delta',
      itemId: userItem,
      respectMute: true,
    );
    if (_closed) return;

    _emit(<String, dynamic>{'type': 'input_audio_buffer.speech_stopped'});
    _emit(<String, dynamic>{
      'type': 'conversation.item.input_audio_transcription.completed',
      'item_id': userItem,
      'transcript': turn.user,
    });

    await _wait(thinkingDelay);
    if (_closed) return;

    _emit(<String, dynamic>{'type': 'response.created'});
    await _streamWords(
      text: turn.assistant,
      type: 'response.output_audio_transcript.delta',
      itemId: assistantItem,
    );
    if (_closed) return;

    _emit(<String, dynamic>{
      'type': 'response.output_audio_transcript.done',
      'item_id': assistantItem,
      'transcript': turn.assistant,
    });
    _emit(<String, dynamic>{'type': 'response.done'});
  }

  /// Streams [text] a word at a time, the way the real service does.
  ///
  /// [respectMute] is set for the user's side only: muting mid-sentence stops
  /// the service hearing anything further, but the assistant keeps talking —
  /// which is the whole reason mute disables the track instead of ending the
  /// call.
  Future<void> _streamWords({
    required String text,
    required String type,
    required String itemId,
    bool respectMute = false,
  }) async {
    final words = text.split(' ');
    for (var i = 0; i < words.length; i++) {
      if (_closed) return;
      if (respectMute) {
        while (!_closed && !_microphoneEnabled) {
          await _wait(const Duration(milliseconds: 120));
        }
        if (_closed) return;
      }
      final chunk = i == 0 ? words[i] : ' ${words[i]}';
      _emit(<String, dynamic>{'type': type, 'item_id': itemId, 'delta': chunk});
      await _wait(typingInterval);
    }
  }

  Future<void> _wait(Duration duration) async {
    if (duration == Duration.zero) return;
    await Future<void>.delayed(duration);
  }

  void _emit(Map<String, dynamic> event) {
    if (_closed || _events.isClosed) return;
    _events.add(event);
  }

  void _setState(TransportState next) {
    if (_state == next) return;
    _state = next;
    if (!_stateChanges.isClosed) _stateChanges.add(next);
  }
}
