import 'dart:convert';

import 'package:http/http.dart' as http;

import 'realtime_transport.dart';
import 'voice_exceptions.dart';

/// Supplies short-lived credentials for a voice call.
///
/// Everything that needs a token goes through here, so pointing the app at a
/// real backend instead of a fake is a one-line change at the call site.
abstract class RealtimeTokenProvider {
  /// Fetches credentials for one call.
  Future<RealtimeCredentials> fetchCredentials();

  /// Releases any held resources (HTTP clients and the like).
  void dispose() {}
}

/// Fetches an ephemeral token from the team backend.
///
/// **Contract with the backend.** POST to [endpoint]; respond with JSON that
/// contains the ephemeral secret. The parser accepts every common shape — the
/// raw passthrough of the OpenAI response (`{"value": "ek_..."}`), a nested
/// `{"client_secret": {"value": "ek_..."}}`, or a flat `{"token": "ek_..."}` —
/// so the backend doesn't have to match an exact schema for this to work.
///
/// Optional fields that are used when present: `expires_at`, `model`, and
/// `sdp_url` (to route the SDP exchange through a proxy).
class BackendTokenProvider implements RealtimeTokenProvider {
  /// Creates a provider pointed at the team backend.
  BackendTokenProvider({
    required this.endpoint,
    this.headers = const <String, String>{},
    this.requestBody,
    this.sdpUrlOverride,
    this.timeout = const Duration(seconds: 15),
    http.Client? client,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  /// The backend route that mints a session, e.g.
  /// `https://beforeyougo.example.com/api/realtime/session`.
  final Uri endpoint;

  /// Extra headers, e.g. the app user's auth token.
  final Map<String, String> headers;

  /// Optional JSON body — useful if the backend wants trip context up front.
  final Map<String, dynamic>? requestBody;

  /// Forces a specific SDP endpoint, overriding anything the backend returns.
  final Uri? sdpUrlOverride;

  /// How long to wait before giving up.
  final Duration timeout;

  final http.Client _client;
  final bool _ownsClient;

  @override
  Future<RealtimeCredentials> fetchCredentials() async {
    http.Response response;
    try {
      response = await _client
          .post(
            endpoint,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              ...headers,
            },
            body: jsonEncode(requestBody ?? const <String, dynamic>{}),
          )
          .timeout(timeout);
    } on Object catch (error) {
      throw VoiceAuthException(
        "Couldn't reach the BeforeYouGo server. Check your connection and try again.",
        cause: error,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw VoiceAuthException(
        'The server refused to start a voice session (${response.statusCode}).',
        statusCode: response.statusCode,
        cause: response.body,
      );
    }

    final Map<String, dynamic> json;
    try {
      json = jsonDecode(response.body) as Map<String, dynamic>;
    } on Object catch (error) {
      throw VoiceAuthException(
        'The server sent back something unexpected.',
        cause: error,
      );
    }

    return parseCredentials(json, sdpUrlOverride: sdpUrlOverride);
  }

  /// Pulls credentials out of a backend response.
  ///
  /// Exposed (and static) so it can be unit-tested directly and so a teammate
  /// can check their response shape against it without running the app.
  static RealtimeCredentials parseCredentials(
    Map<String, dynamic> json, {
    Uri? sdpUrlOverride,
  }) {
    final secret = _findSecret(json);
    if (secret == null || secret.isEmpty) {
      throw VoiceAuthException(
        'The server response did not include a voice session token.',
        cause: json.keys.join(', '),
      );
    }

    final sdpUrlValue = sdpUrlOverride ?? _findUri(json, const <String>['sdp_url', 'sdpUrl', 'realtime_url']);

    return RealtimeCredentials(
      clientSecret: secret,
      model: _findString(json, const <String>['model']),
      expiresAt: _findExpiry(json),
      sdpUrl: sdpUrlValue,
    );
  }

  /// Containers the useful fields are sometimes nested inside.
  static const List<String> _nestedKeys = <String>[
    'client_secret',
    'clientSecret',
    'session',
    'data',
    'result',
  ];

  static const List<String> _secretKeys = <String>[
    'value',
    'client_secret',
    'clientSecret',
    'token',
    'ephemeral_key',
    'ephemeralKey',
    'secret',
  ];

  /// Walks the response looking for the secret, a couple of levels deep.
  static String? _findSecret(Map<String, dynamic> json, [int depth = 0]) {
    for (final key in _secretKeys) {
      final value = json[key];
      if (value is String && value.isNotEmpty) return value;
    }
    if (depth >= 2) return null;
    for (final key in _nestedKeys) {
      final nested = json[key];
      if (nested is Map<String, dynamic>) {
        final found = _findSecret(nested, depth + 1);
        if (found != null) return found;
      }
    }
    return null;
  }

  static String? _findString(
    Map<String, dynamic> json,
    List<String> keys, [
    int depth = 0,
  ]) {
    for (final key in keys) {
      final value = json[key];
      if (value is String && value.isNotEmpty) return value;
    }
    if (depth >= 2) return null;
    for (final key in _nestedKeys) {
      final nested = json[key];
      if (nested is Map<String, dynamic>) {
        final found = _findString(nested, keys, depth + 1);
        if (found != null) return found;
      }
    }
    return null;
  }

  static Uri? _findUri(Map<String, dynamic> json, List<String> keys) {
    final raw = _findString(json, keys);
    if (raw == null) return null;
    return Uri.tryParse(raw);
  }

  static DateTime? _findExpiry(Map<String, dynamic> json, [int depth = 0]) {
    for (final key in const <String>['expires_at', 'expiresAt', 'expires']) {
      final value = json[key];
      // The API reports expiry as unix seconds.
      if (value is int) {
        return DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true);
      }
      if (value is String) {
        final parsed = DateTime.tryParse(value);
        if (parsed != null) return parsed;
        final seconds = int.tryParse(value);
        if (seconds != null) {
          return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
        }
      }
    }
    if (depth >= 2) return null;
    for (final key in _nestedKeys) {
      final nested = json[key];
      if (nested is Map<String, dynamic>) {
        final found = _findExpiry(nested, depth + 1);
        if (found != null) return found;
      }
    }
    return null;
  }

  @override
  void dispose() {
    if (_ownsClient) _client.close();
  }
}

/// Returns credentials handed to it. For tests, and for pasting a token during
/// a debugging session.
class StaticTokenProvider implements RealtimeTokenProvider {
  /// Creates a provider that always returns [credentials].
  const StaticTokenProvider(this.credentials);

  /// The credentials to return.
  final RealtimeCredentials credentials;

  @override
  Future<RealtimeCredentials> fetchCredentials() async => credentials;

  @override
  void dispose() {}
}
