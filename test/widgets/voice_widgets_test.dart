import 'dart:async';

import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const List<MockTurn> _script = <MockTurn>[
  MockTurn(user: 'Desert trip', assistant: 'Take water'),
];

/// Builds a controller on a fast scripted transport.
///
/// Constructed directly rather than through `forApp` so the timings suit a
/// widget test and no platform channel is touched.
VoiceSessionController _controller() {
  return VoiceSessionController(
    isUsingMock: true,
    session: VoiceSession(
      tokenProvider: const StaticTokenProvider(
        RealtimeCredentials(clientSecret: 'mock'),
      ),
      transportFactory: () => MockRealtimeTransport(
        script: _script,
        typingInterval: const Duration(milliseconds: 1),
        thinkingDelay: const Duration(milliseconds: 1),
        turnGap: const Duration(milliseconds: 1),
        connectDelay: const Duration(milliseconds: 1),
      ),
      ensureMicrophonePermission: const StubMicrophoneAccess().ensureGranted,
    ),
  );
}

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

/// Advances the test's fake clock.
///
/// Widget tests run on a fake clock, so a `Future.delayed` inside the session
/// only fires while the test pumps. Awaiting `start()` directly would wait on
/// a timer that nothing is advancing and hang, so the call is left running and
/// the clock is driven forward here instead.
Future<void> _advance(WidgetTester tester, {int steps = 40}) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 5));
  }
}

void main() {
  group('VoiceStartButton', () {
    testWidgets('reads Start before a call and Stop during one', (tester) async {
      final controller = _controller();
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrap(VoiceStartButton(controller: controller)));
      expect(find.text('Start'), findsOneWidget);

      await tester.tap(find.byType(InkWell));
      // Explicit pumps, never pumpAndSettle: the button pulses while a call is
      // live, so the tree never reaches a settled state.
      await _advance(tester, steps: 6);

      expect(controller.connectionState, VoiceConnectionState.connected);
      expect(find.text('Stop'), findsOneWidget);
      expect(find.text('Start'), findsNothing);

      // Stopping runs through teardown, a broadcast snapshot and a rebuild,
      // which is several async hops — pump the clock rather than guessing at a
      // fixed number of frames.
      unawaited(controller.stop());
      await _advance(tester, steps: 6);

      expect(controller.connectionState, VoiceConnectionState.closed);
      expect(find.text('Start'), findsOneWidget);
    });

    testWidgets('ignores taps while connecting', (tester) async {
      final controller = _controller();
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrap(VoiceStartButton(controller: controller)));

      unawaited(controller.start());
      await tester.pump();

      // Mid-connect the button is inert, so a double tap cannot open a second
      // microphone.
      expect(tester.widget<InkWell>(find.byType(InkWell)).onTap, isNull);

      await _advance(tester, steps: 6);
      expect(controller.connectionState, VoiceConnectionState.connected);
    });
  });

  group('LiveTranscriptView', () {
    testWidgets('shows the prompt before anything is said', (tester) async {
      final controller = _controller();
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrap(LiveTranscriptView(controller: controller)));

      expect(find.textContaining('where you are heading'), findsOneWidget);
    });

    testWidgets('writes both sides of the conversation into the chat',
        (tester) async {
      final controller = _controller();
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrap(LiveTranscriptView(controller: controller)));

      unawaited(controller.start());
      await _advance(tester, steps: 80);

      expect(find.text('You'), findsOneWidget);
      expect(find.text('BeforeYouGo'), findsOneWidget);
      expect(find.text('Desert trip'), findsOneWidget);
      expect(find.text('Take water'), findsOneWidget);
    });
  });

  group('MicrophoneMuteButton', () {
    testWidgets('is inert until a call is live, then toggles mute',
        (tester) async {
      final controller = _controller();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrap(MicrophoneMuteButton(controller: controller)),
      );
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );

      unawaited(controller.start());
      await _advance(tester, steps: 6);
      expect(find.byIcon(Icons.mic_rounded), findsOneWidget);

      unawaited(controller.setMicrophoneEnabled(false));
      await tester.pump();

      expect(find.byIcon(Icons.mic_off_rounded), findsOneWidget);
      expect(controller.connectionState, VoiceConnectionState.connected,
          reason: 'muting must not end the call');
    });
  });
}
