import 'package:flutter/material.dart';

import '../../core/connection_state.dart';
import '../voice_session_controller.dart';

/// The one button the app is built around: tap to start talking, tap to stop.
///
/// Colour and shape come from the ambient [Theme] rather than being hard-coded,
/// so this drops into the Start screen and takes on the app's own look instead
/// of fighting it.
class VoiceStartButton extends StatefulWidget {
  /// Creates the primary call button.
  const VoiceStartButton({
    required this.controller,
    this.size = 168,
    this.idleLabel = 'Start',
    this.onToggle,
    this.enabled = true,
    super.key,
  });

  /// The call this button drives.
  final VoiceSessionController controller;

  /// Diameter of the button.
  final double size;

  /// Text shown before a call begins.
  final String idleLabel;

  /// Optional action for an app that attaches work to the call lifecycle.
  final VoidCallback? onToggle;

  /// Whether the app is ready to accept calls.
  final bool enabled;

  @override
  State<VoiceStartButton> createState() => _VoiceStartButtonState();
}

class _VoiceStartButtonState extends State<VoiceStartButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncPulse);
    _syncPulse();
  }

  /// The ring only breathes while a call is live, so motion on screen means
  /// the microphone is actually open.
  void _syncPulse() {
    final shouldPulse = widget.controller.connectionState.isLive ||
        widget.controller.connectionState.isStarting;
    if (shouldPulse && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!shouldPulse && _pulse.isAnimating) {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void didUpdateWidget(VoiceStartButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncPulse);
      widget.controller.addListener(_syncPulse);
      _syncPulse();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncPulse);
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (BuildContext context, _) {
        final state = widget.controller.connectionState;
        final live = state.isLive;
        final canToggle = widget.enabled && !state.isBusy;
        final background =
            live ? colors.errorContainer : colors.primaryContainer;
        final foreground =
            live ? colors.onErrorContainer : colors.onPrimaryContainer;
        final label = state == VoiceConnectionState.idle ||
                state == VoiceConnectionState.closed
            ? widget.idleLabel
            : state.label;

        return Semantics(
          button: true,
          enabled: canToggle,
          label: live ? 'Stop the voice chat' : 'Start the voice chat',
          child: AnimatedBuilder(
            animation: _pulse,
            builder: (BuildContext context, Widget? child) {
              final spread = 6 + (_pulse.value * 18);
              return DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: background.withValues(alpha: 0.45),
                      blurRadius: spread,
                      spreadRadius: spread / 3,
                    ),
                  ],
                ),
                child: child,
              );
            },
            child: Material(
              color: background,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                // Disabled while connecting so a double tap can't open a
                // second microphone.
                onTap: canToggle
                    ? (widget.onToggle ?? widget.controller.toggle)
                    : null,
                child: SizedBox.square(
                  dimension: widget.size,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      if (state.isStarting)
                        SizedBox.square(
                          dimension: 28,
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: foreground,
                          ),
                        )
                      else
                        Icon(
                          live ? Icons.stop_rounded : Icons.mic_rounded,
                          size: widget.size * 0.3,
                          color: foreground,
                        ),
                      const SizedBox(height: 10),
                      Text(
                        label,
                        textAlign: TextAlign.center,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(color: foreground),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Mutes the microphone without ending the call.
///
/// Useful mid-journey: the traveller can stop the assistant hearing a
/// conversation in the car while still listening to the answer.
class MicrophoneMuteButton extends StatelessWidget {
  /// Creates a mute toggle.
  const MicrophoneMuteButton({required this.controller, super.key});

  /// The call to mute.
  final VoiceSessionController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, _) {
        final enabled = controller.isMicrophoneEnabled;
        final live = controller.connectionState.isLive;

        return IconButton.filledTonal(
          onPressed: live ? controller.toggleMicrophone : null,
          tooltip: enabled ? 'Mute microphone' : 'Unmute microphone',
          icon: Icon(enabled ? Icons.mic_rounded : Icons.mic_off_rounded),
        );
      },
    );
  }
}

/// Hold to talk, release to send.
///
/// Only meaningful when automatic turn detection is switched off. It earns its
/// place in a noisy place — a bus stop or an airport — where the server's
/// voice-activity detection keeps cutting the traveller off.
class PushToTalkButton extends StatefulWidget {
  /// Creates a push-to-talk control.
  const PushToTalkButton({required this.controller, super.key});

  /// The call to drive.
  final VoiceSessionController controller;

  @override
  State<PushToTalkButton> createState() => _PushToTalkButtonState();
}

class _PushToTalkButtonState extends State<PushToTalkButton> {
  bool _held = false;

  Future<void> _press() async {
    setState(() => _held = true);
    await widget.controller.setMicrophoneEnabled(true);
  }

  Future<void> _release() async {
    if (!_held) return;
    setState(() => _held = false);
    await widget.controller.setMicrophoneEnabled(false);
    widget.controller.commitTurn();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (BuildContext context, _) {
        final live = widget.controller.connectionState.isLive;

        return GestureDetector(
          onTapDown: live ? (_) => _press() : null,
          onTapUp: live ? (_) => _release() : null,
          onTapCancel: live ? _release : null,
          child: FilledButton.icon(
            // The gesture detector above owns the interaction; the callback
            // keeps the button enabled so it doesn't render greyed out.
            onPressed: live ? () {} : null,
            icon: Icon(_held ? Icons.graphic_eq_rounded : Icons.mic_rounded),
            label: Text(_held ? 'Listening — release to send' : 'Hold to talk'),
          ),
        );
      },
    );
  }
}
