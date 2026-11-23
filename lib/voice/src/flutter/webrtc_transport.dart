import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;

import '../core/realtime_transport.dart';
import '../core/voice_exceptions.dart';

/// The real connection: a WebRTC peer connection to the realtime voice service.
///
/// WebRTC is used rather than a websocket because it handles the hard parts of
/// live audio for us — echo cancellation, jitter buffering and packet loss
/// recovery — which is what makes the conversation feel like a phone call
/// instead of a walkie-talkie. Audio rides the media tracks; text events ride a
/// data channel alongside.
class WebRtcRealtimeTransport implements RealtimeTransport {
  /// Creates a WebRTC transport.
  WebRtcRealtimeTransport({
    this.iceServers = const <Map<String, dynamic>>[
      <String, dynamic>{'urls': 'stun:stun.l.google.com:19302'},
    ],
    this.connectTimeout = const Duration(seconds: 20),
    this.iceGatheringTimeout = const Duration(seconds: 3),
    http.Client? client,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  /// The data channel the service exchanges events on. The name is fixed by
  /// the API.
  static const String eventChannelLabel = 'oai-events';

  /// STUN/TURN servers used for connectivity.
  final List<Map<String, dynamic>> iceServers;

  /// Overall budget for establishing the call.
  final Duration connectTimeout;

  /// How long to wait for ICE candidates before sending the offer anyway.
  final Duration iceGatheringTimeout;

  final http.Client _client;
  final bool _ownsClient;

  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<TransportState> _stateChanges =
      StreamController<TransportState>.broadcast();

  /// The assistant's incoming audio.
  ///
  /// Exposed because on the web the audio track will not play until it is
  /// attached to an element — see `VoiceAudioOutput`, which does exactly that.
  /// On mobile playback starts on its own, but attaching is harmless.
  final ValueNotifier<MediaStream?> remoteStream =
      ValueNotifier<MediaStream?>(null);

  RTCPeerConnection? _peerConnection;
  RTCDataChannel? _dataChannel;
  MediaStream? _localStream;
  Completer<void>? _channelOpen;
  TransportState _state = TransportState.idle;
  bool _microphoneEnabled = true;
  bool _closed = false;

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
    if (_closed) {
      throw const VoiceTransportException(
        'This connection has already been used. Start a new one.',
      );
    }

    _setState(TransportState.connecting);
    try {
      await _negotiate(credentials).timeout(connectTimeout);
    } on TimeoutException catch (error) {
      await _abort();
      throw VoiceTransportException(
        'Connecting to the voice service timed out. Check your connection and try again.',
        cause: error,
      );
    } on VoiceException {
      await _abort();
      rethrow;
    } on Object catch (error) {
      await _abort();
      throw VoiceTransportException(
        "Couldn't start the voice connection.",
        cause: error,
      );
    }
  }

  Future<void> _negotiate(RealtimeCredentials credentials) async {
    final pc = await createPeerConnection(<String, dynamic>{
      'iceServers': iceServers,
      'sdpSemantics': 'unified-plan',
    });
    _peerConnection = pc;

    pc.onTrack = (RTCTrackEvent event) {
      // The assistant's voice. Handled explicitly because the web build needs
      // the stream handed to an audio element before anything is audible.
      if (event.streams.isNotEmpty) {
        remoteStream.value = event.streams.first;
      }
    };

    pc.onConnectionState = (RTCPeerConnectionState state) {
      switch (state) {
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          _setState(TransportState.failed);
        case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          _setState(TransportState.closed);
        case RTCPeerConnectionState.RTCPeerConnectionStateNew:
        case RTCPeerConnectionState.RTCPeerConnectionStateConnecting:
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          break;
      }
    };

    // Microphone first: the track has to exist before the offer is created, or
    // the offer carries no audio to send and the call is one-way.
    _localStream = await _openMicrophone();
    for (final track in _localStream!.getAudioTracks()) {
      await pc.addTrack(track, _localStream!);
    }

    // Likewise the data channel — created before the offer so the offer
    // describes it. Created by us, not the service, because the offering side
    // owns it.
    final channelOpen = Completer<void>();
    _channelOpen = channelOpen;
    // Teardown completes this with an error to unblock a half-open connect.
    // By then the connect timeout may already have abandoned the future, so
    // keep a swallowing handler attached: an error delivered to no listener
    // surfaces as an unhandled async exception and takes the app down in
    // debug. The real error still reaches the caller through the await below.
    unawaited(channelOpen.future.catchError((Object _) {}));
    final channel = await pc.createDataChannel(
      eventChannelLabel,
      RTCDataChannelInit()..ordered = true,
    );
    _dataChannel = channel;
    channel.onMessage = _handleMessage;
    channel.onDataChannelState = (RTCDataChannelState state) {
      switch (state) {
        case RTCDataChannelState.RTCDataChannelOpen:
          if (!channelOpen.isCompleted) channelOpen.complete();
          _setState(TransportState.open);
        case RTCDataChannelState.RTCDataChannelClosed:
          _setState(_closed ? TransportState.closed : TransportState.failed);
        case RTCDataChannelState.RTCDataChannelConnecting:
        case RTCDataChannelState.RTCDataChannelClosing:
          break;
      }
    };

    final offer = await pc.createOffer(<String, dynamic>{});
    await pc.setLocalDescription(offer);

    // Send a complete offer rather than trickling candidates: the service
    // answers over plain HTTP, so there is no channel to trickle on. The wait
    // is capped because a candidate from an unreachable STUN server would
    // otherwise hold the call up for the full gathering timeout.
    await _awaitIceGathering(pc);

    final localDescription = await pc.getLocalDescription() ?? offer;
    final answerSdp = await _exchangeSdp(credentials, localDescription.sdp!);
    await pc.setRemoteDescription(RTCSessionDescription(answerSdp, 'answer'));

    // Resolve only once events can actually flow, so the session can safely
    // send its configuration the moment connect returns.
    await channelOpen.future;
  }

  /// Opens the microphone, preferring voice-tuned constraints.
  ///
  /// Echo cancellation matters more than usual here: without it the assistant
  /// hears itself through the speaker and interrupts its own answer.
  Future<MediaStream> _openMicrophone() async {
    try {
      return await navigator.mediaDevices.getUserMedia(<String, dynamic>{
        'audio': <String, dynamic>{
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      });
    } on Object {
      // Some platforms reject the detailed constraints; a plain request still
      // gives us a usable microphone.
      try {
        return await navigator.mediaDevices.getUserMedia(<String, dynamic>{
          'audio': true,
          'video': false,
        });
      } on Object catch (error) {
        throw VoiceTransportException(
          "Couldn't open the microphone. Check that no other app is using it.",
          cause: error,
        );
      }
    }
  }

  Future<void> _awaitIceGathering(RTCPeerConnection pc) async {
    if (pc.iceGatheringState ==
        RTCIceGatheringState.RTCIceGatheringStateComplete) {
      return;
    }

    final gathered = Completer<void>();
    pc.onIceGatheringState = (RTCIceGatheringState state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !gathered.isCompleted) {
        gathered.complete();
      }
    };

    try {
      await gathered.future.timeout(iceGatheringTimeout);
    } on TimeoutException {
      // Whatever candidates we have are usually enough to connect.
    }
  }

  /// Trades the local offer for the service's answer over plain HTTP.
  Future<String> _exchangeSdp(
    RealtimeCredentials credentials,
    String offerSdp,
  ) async {
    http.Response response;
    try {
      // Sent as bytes rather than via `client.post(body: ...)` on purpose:
      // passing a String makes http rewrite the header to
      // `application/sdp; charset=utf-8`, and a service that matches the
      // content type exactly rejects the offer. Setting bodyBytes leaves the
      // header alone.
      final request = http.Request('POST', credentials.resolvedSdpUrl)
        ..headers['Authorization'] = 'Bearer ${credentials.clientSecret}'
        ..headers['Content-Type'] = 'application/sdp'
        ..bodyBytes = utf8.encode(offerSdp);
      response = await http.Response.fromStream(await _client.send(request));
    } on Object catch (error) {
      throw VoiceTransportException(
        "Couldn't reach the voice service. Check your connection and try again.",
        cause: error,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw VoiceTransportException(
        'The voice service rejected the connection (${response.statusCode}).',
        cause: response.body,
      );
    }

    final answer = response.body.trim();
    if (!answer.startsWith('v=')) {
      throw VoiceTransportException(
        'The voice service sent an answer the app could not read.',
        cause: answer,
      );
    }
    return answer;
  }

  void _handleMessage(RTCDataChannelMessage message) {
    if (message.isBinary) return;
    try {
      final decoded = jsonDecode(message.text);
      if (decoded is Map<String, dynamic> && !_events.isClosed) {
        _events.add(decoded);
      }
    } on FormatException {
      // A malformed frame must not take the conversation down.
    }
  }

  @override
  void send(Map<String, dynamic> event) {
    final channel = _dataChannel;
    if (channel == null || _state != TransportState.open) return;
    channel.send(RTCDataChannelMessage(jsonEncode(event)));
  }

  @override
  Future<void> setMicrophoneEnabled(bool enabled) async {
    _microphoneEnabled = enabled;
    // Disabling the track keeps the call and the assistant's audio alive;
    // stopping it would end the call and make unmuting slow.
    for (final track in _localStream?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      track.enabled = enabled;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _releaseResources();
    _setState(TransportState.closed);
  }

  /// Tears down a half-built connection without reporting a state change, so a
  /// failed connect surfaces its own error rather than a generic close.
  Future<void> _abort() async {
    _closed = true;
    await _releaseResources();
  }

  Future<void> _releaseResources() async {
    if (!(_channelOpen?.isCompleted ?? true)) {
      _channelOpen!.completeError(
        const VoiceTransportException('The voice connection closed early.'),
      );
    }

    try {
      await _dataChannel?.close();
    } on Object {
      // Teardown is best-effort.
    }
    _dataChannel = null;

    // Release the microphone explicitly: on mobile the OS keeps showing the
    // in-use indicator until every track is stopped.
    for (final track in _localStream?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      try {
        await track.stop();
      } on Object {
        // Ignore.
      }
    }
    try {
      await _localStream?.dispose();
    } on Object {
      // Ignore.
    }
    _localStream = null;

    try {
      await _peerConnection?.close();
    } on Object {
      // Ignore.
    }
    _peerConnection = null;
    remoteStream.value = null;
  }

  @override
  Future<void> dispose() async {
    await close();
    remoteStream.dispose();
    if (_ownsClient) _client.close();
    await _events.close();
    await _stateChanges.close();
  }

  void _setState(TransportState next) {
    if (_state == next || _stateChanges.isClosed) return;
    _state = next;
    _stateChanges.add(next);
  }
}
