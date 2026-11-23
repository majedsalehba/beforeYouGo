import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';
import 'package:flutter_test/flutter_test.dart';

/// Which backend `forApp` picks is the one decision the rest of the app
/// inherits without seeing, and it is easy to break silently — a branch that
/// is never reached still compiles and still returns a working controller, it
/// just quietly runs on scripted replies.
void main() {
  group('VoiceSessionController.forApp routing', () {
    test('falls back to the mock with no configuration at all', () {
      final controller = VoiceSessionController.forApp(
        microphone: const StubMicrophoneAccess(),
      );
      addTearDown(controller.dispose);

      expect(controller.isUsingMock, isTrue);
    });

    test('a backend url takes the real path', () {
      final controller = VoiceSessionController.forApp(
        backendSessionUrl: Uri.parse('https://example.test/realtime/session'),
        microphone: const StubMicrophoneAccess(),
      );
      addTearDown(controller.dispose);

      expect(controller.isUsingMock, isFalse);
    });

    test('forceMock wins over a backend url', () {
      final controller = VoiceSessionController.forApp(
        backendSessionUrl: Uri.parse('https://example.test/realtime/session'),
        forceMock: true,
        microphone: const StubMicrophoneAccess(),
      );
      addTearDown(controller.dispose);

      expect(controller.isUsingMock, isTrue);
    });

    test('the dev-key path is off unless a key was defined at build time', () {
      // Guards the documented workflow in docs/PLATFORM_SETUP.md and the
      // "direct key" VS Code launch config: with no key the app must land on
      // the mock, and with one it must not.
      expect(DevApiKeyTokenProvider.isConfigured, isFalse,
          reason: 'tests run without --dart-define=OPENAI_API_KEY');

      final controller = VoiceSessionController.forApp(
        microphone: const StubMicrophoneAccess(),
      );
      addTearDown(controller.dispose);

      expect(controller.isUsingMock, isTrue);
    });
  });

  group('SDP endpoint', () {
    test('no model query param is added to the default endpoint', () {
      // The model is fixed when the token is minted, so a backend that
      // helpfully echoes `model` must not change the URL we post to.
      const credentials = RealtimeCredentials(
        clientSecret: 'ek_test',
        model: 'gpt-realtime-2.1',
      );

      expect(credentials.resolvedSdpUrl.queryParameters.containsKey('model'),
          isFalse);
      expect(credentials.resolvedSdpUrl, RealtimeCredentials.defaultSdpUrl);
    });

    test('an explicitly overridden endpoint does get the model', () {
      final credentials = RealtimeCredentials(
        clientSecret: 'ek_test',
        model: 'gpt-realtime-2.1',
        sdpUrl: Uri.parse('https://proxy.test/realtime'),
      );

      expect(credentials.resolvedSdpUrl.queryParameters['model'],
          'gpt-realtime-2.1');
    });

    test('credentials never print the secret', () {
      const credentials = RealtimeCredentials(clientSecret: 'ek_supersecret');

      expect(credentials.toString(), isNot(contains('ek_supersecret')));
      expect(credentials.toString(), contains('redacted'));
    });
  });

  test('errors carry the underlying cause for debugging', () {
    const error = VoiceAuthException(
      'The server refused to start a voice session (400).',
      cause: '{"error":{"message":"invalid model"}}',
    );

    expect(error.toString(), contains('invalid model'));
  });
}
