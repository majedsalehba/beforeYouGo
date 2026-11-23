import 'dart:async';

/// State of the underlying connection to the realtime service.
enum TransportState {
  /// Not connected and not trying.
  idle,

  /// Negotiating.
  connecting,

  /// Connected; the event channel is open.
  open,

  /// Shut down cleanly.
  closed,

  /// Dropped or failed to establish.
  failed,
}

/// Short-lived credentials for one voice call.
///
/// The app never sees a long-lived API key. The backend mints an ephemeral
/// client secret, the app spends it on a single call, and it expires on its
/// own — so a captured token is worth almost nothing.
class RealtimeCredentials {
  /// Creates credentials for one call.
  const RealtimeCredentials({
    required this.clientSecret,
    Uri? sdpUrl,
    this.model,
    this.expiresAt,
  }) : _sdpUrl = sdpUrl;

  /// Default SDP exchange endpoint for the OpenAI realtime API.
  static final Uri defaultSdpUrl =
      Uri.parse('https://api.openai.com/v1/realtime/calls');

  /// The ephemeral secret used as the bearer token for the SDP exchange.
  final String clientSecret;

  final Uri? _sdpUrl;

  /// Model name, when the backend reports one. With the current API the model
  /// is chosen when the token is minted, so this is mostly informational.
  final String? model;

  /// When the secret stops working.
  final DateTime? expiresAt;

  /// Where the SDP offer is POSTed. Overridable so the team can point the app
  /// at a proxy without touching this module.
  Uri get sdpUrl => _sdpUrl ?? defaultSdpUrl;

  /// The URL actually used for the SDP exchange.
  ///
  /// `?model=` is appended only when the caller pointed us at a *different*
  /// endpoint — an older revision or a proxy — and supplied a model. The
  /// current endpoint fixes the model when the token is minted, so adding the
  /// parameter there is at best redundant and at worst rejected. Since the
  /// backend is invited to return `model` for information, this guard keeps a
  /// helpful response from breaking the connection.
  Uri get resolvedSdpUrl {
    final base = sdpUrl;
    final isDefaultEndpoint = _sdpUrl == null;
    if (model == null ||
        isDefaultEndpoint ||
        base.queryParameters.containsKey('model')) {
      return base;
    }
    return base.replace(queryParameters: <String, String>{
      ...base.queryParameters,
      'model': model!,
    });
  }

  /// True once the secret is past its expiry.
  bool get isExpired {
    final expiry = expiresAt;
    return expiry != null && DateTime.now().isAfter(expiry);
  }

  /// Redacted on purpose — these end up in logs.
  @override
  String toString() =>
      'RealtimeCredentials(model: $model, expiresAt: $expiresAt, secret: <redacted>)';
}

/// The link that carries audio and events to and from the realtime service.
///
/// The session logic talks only to this interface, which is what lets the whole
/// conversation flow be unit-tested against a scripted fake and lets the app
/// demo without a network or an API key.
abstract class RealtimeTransport {
  /// Raw JSON events arriving from the service.
  Stream<Map<String, dynamic>> get events;

  /// Connection state changes.
  Stream<TransportState> get stateChanges;

  /// Current connection state.
  TransportState get state;

  /// Whether the microphone track is currently sending audio.
  bool get isMicrophoneEnabled;

  /// Establishes the connection. Throws [VoiceTransportException] on failure.
  Future<void> connect(RealtimeCredentials credentials);

  /// Sends a client event. Silently ignored when the channel isn't open, so a
  /// stray call during teardown can't crash the app.
  void send(Map<String, dynamic> event);

  /// Mutes or unmutes the microphone.
  ///
  /// This disables the outgoing audio track rather than tearing it down: the
  /// call stays up, the assistant can keep talking, and unmuting is instant.
  Future<void> setMicrophoneEnabled(bool enabled);

  /// Ends the call and releases the microphone.
  Future<void> close();

  /// Releases everything, including the event streams.
  Future<void> dispose();
}
