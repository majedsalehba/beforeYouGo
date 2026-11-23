import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../voice_session_controller.dart';

/// Makes the assistant audible. Renders nothing you can see.
///
/// WebRTC delivers the reply as a media track, and on the web a track is
/// silent until it is attached to an element in the document — audio-only
/// calls included. This widget owns that attachment, so forgetting it is the
/// single most likely reason a working connection plays no sound.
///
/// Place it once anywhere inside the screen that runs a call:
///
/// ```dart
/// Stack(children: [yourUi, VoiceAudioOutput(controller: controller)])
/// ```
class VoiceAudioOutput extends StatefulWidget {
  /// Creates the audio sink for [controller].
  const VoiceAudioOutput({required this.controller, super.key});

  /// The call whose incoming audio should be played.
  final VoiceSessionController controller;

  @override
  State<VoiceAudioOutput> createState() => _VoiceAudioOutputState();
}

class _VoiceAudioOutputState extends State<VoiceAudioOutput> {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncStream);
    _initialise();
  }

  Future<void> _initialise() async {
    await _renderer.initialize();
    if (!mounted) return;
    setState(() => _ready = true);
    _syncStream();
  }

  void _syncStream() {
    if (!_ready) return;
    final stream = widget.controller.remoteAudioStream;
    if (_renderer.srcObject == stream) return;
    _renderer.srcObject = stream;
  }

  @override
  void didUpdateWidget(VoiceAudioOutput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncStream);
      widget.controller.addListener(_syncStream);
      _syncStream();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncStream);
    _renderer.srcObject = null;
    _renderer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const SizedBox.shrink();

    // One logical pixel rather than zero: the view has to stay in the tree for
    // the platform to keep the audio element alive. It is invisible in
    // practice, and an audio-only track paints nothing anyway.
    return SizedBox(
      width: 1,
      height: 1,
      child: RTCVideoView(_renderer),
    );
  }
}
