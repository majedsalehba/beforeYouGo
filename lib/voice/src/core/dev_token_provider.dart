import 'dart:convert';

import 'package:http/http.dart' as http;

import 'realtime_transport.dart';
import 'token_provider.dart';
import 'voice_exceptions.dart';

/// Mints a realtime token by calling the API directly from the app.
///
/// **Development only, and deliberately awkward to switch on.** Shipping an
/// API key inside a mobile app hands it to anyone who unzips the APK, so in
/// the real app the backend mints tokens and the app never sees a key —
/// that's [BackendTokenProvider].
///
/// This exists for one situation: working on the voice flow before the backend
/// route is ready. The key is read from a `--dart-define` with no default and
/// is never written to a file in the repo, so there is nothing to commit by
/// accident:
///
/// ```
/// flutter run --dart-define=OPENAI_API_KEY=sk-...
/// ```
///
/// With no key defined, [isConfigured] is false and the app falls back to the
/// scripted mock — so the zero-configuration path never reaches for a key.
class DevApiKeyTokenProvider implements RealtimeTokenProvider {
  /// Creates a direct-to-API provider for local development.
  DevApiKeyTokenProvider({
    this.model = defaultModel,
    this.voice,
    http.Client? client,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  /// Default realtime model.
  ///
  /// This is the speech-to-speech model for the Realtime API. `gpt-live-1.1`
  /// is newer but serves the separate Live API (`/v1/live/sessions`) and does
  /// not work with `/v1/realtime`, so it cannot simply be swapped in here.
  static const String defaultModel = 'gpt-realtime-2.1';

  /// Where ephemeral client secrets are minted.
  static final Uri mintEndpoint =
      Uri.parse('https://api.openai.com/v1/realtime/client_secrets');

  /// Compile-time key. Empty unless passed with `--dart-define`.
  static const String apiKey = String.fromEnvironment('OPENAI_API_KEY');

  /// True when a key was supplied at build time.
  static bool get isConfigured => apiKey.isNotEmpty;

  /// Realtime model to mint the session for.
  final String model;

  /// Optional synthesised voice.
  final String? voice;

  final http.Client _client;
  final bool _ownsClient;

  @override
  Future<RealtimeCredentials> fetchCredentials() async {
    if (!isConfigured) {
      throw const VoiceAuthException(
        'No API key was provided at build time. Run with '
        '--dart-define=OPENAI_API_KEY=... for local testing, or point the app '
        'at the team backend with BackendTokenProvider.',
      );
    }

    http.Response response;
    try {
      response = await _client.post(
        mintEndpoint,
        headers: <String, String>{
          'Authorization': 'Bearer $apiKey',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(<String, dynamic>{
          'session': <String, dynamic>{
            'type': 'realtime',
            'model': model,
            if (voice != null)
              'audio': <String, dynamic>{
                'output': <String, dynamic>{'voice': voice},
              },
          },
        }),
      ).timeout(const Duration(seconds: 15));
    } on Object catch (error) {
      throw VoiceAuthException(
        "Couldn't reach the voice service. Check your connection and try again.",
        cause: error,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw VoiceAuthException(
        'The voice service refused to start a session (${response.statusCode}).',
        statusCode: response.statusCode,
        cause: response.body,
      );
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    // Same tolerant parser as the backend path, so both routes behave alike.
    final parsed = BackendTokenProvider.parseCredentials(json);
    return RealtimeCredentials(
      clientSecret: parsed.clientSecret,
      model: parsed.model ?? model,
      expiresAt: parsed.expiresAt,
    );
  }

  @override
  void dispose() {
    if (_ownsClient) _client.close();
  }
}
