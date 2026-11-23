import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/event_normalizer.dart';
import '../../core/realtime_events.dart';
import '../voice_session_controller.dart';

/// Shows the raw events arriving from the voice service.
///
/// This is a development tool, and it exists for one specific failure: the
/// connection is up, audio plays, and nothing appears in the chat. That almost
/// always means an event was renamed, and without this panel it looks like a
/// mystery instead of a one-line fix. Every event is listed with how the app
/// classified it, so an `UnhandledEvent` where a transcript should be is
/// immediately visible.
///
/// Keep it out of the shipped Start screen; the demo harness shows it behind a
/// toggle.
class DebugEventLog extends StatefulWidget {
  /// Creates a debug log for [controller].
  const DebugEventLog({required this.controller, super.key});

  /// The call to observe.
  final VoiceSessionController controller;

  @override
  State<DebugEventLog> createState() => _DebugEventLogState();
}

class _DebugEventLogState extends State<DebugEventLog> {
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _repaint;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  void _subscribe() {
    // The controller deliberately doesn't rebuild on every event — transcript
    // deltas arrive many times a second. The panel batches instead.
    _sub = widget.controller.session.rawEvents.listen((_) {
      _dirty = true;
      _repaint ??= Timer(const Duration(milliseconds: 300), () {
        _repaint = null;
        if (mounted && _dirty) {
          _dirty = false;
          setState(() {});
        }
      });
    });
  }

  @override
  void didUpdateWidget(DebugEventLog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      unawaited(_sub?.cancel());
      _subscribe();
    }
  }

  @override
  void dispose() {
    _repaint?.cancel();
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final events = widget.controller.recentEvents.reversed.toList();

    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        title: Text('Raw events (${events.length})',
            style: theme.textTheme.titleSmall),
        subtitle: const Text('Newest first — development only'),
        children: <Widget>[
          if (events.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Nothing received yet.'),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: events.length,
                itemBuilder: (BuildContext context, int index) {
                  final raw = events[index];
                  final normalized = RealtimeEventNormalizer.normalize(raw);
                  final unhandled = normalized is UnhandledEvent;

                  return ListTile(
                    dense: true,
                    leading: Icon(
                      unhandled
                          ? Icons.help_outline_rounded
                          : Icons.check_circle_outline_rounded,
                      size: 18,
                      color: unhandled
                          ? theme.colorScheme.error
                          : theme.colorScheme.primary,
                    ),
                    title: Text(
                      raw['type']?.toString() ?? 'unknown',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(fontFamily: 'monospace'),
                    ),
                    subtitle: Text(
                      '${normalized.runtimeType}',
                      style: theme.textTheme.labelSmall,
                    ),
                    onTap: () => _showPayload(context, raw),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showPayload(
    BuildContext context,
    Map<String, dynamic> raw,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(raw['type']?.toString() ?? 'Event'),
        content: SingleChildScrollView(
          child: SelectableText(
            const JsonEncoder.withIndent('  ').convert(raw),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
