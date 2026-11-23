import 'package:flutter/material.dart';

import '../../core/transcript.dart';
import '../voice_session_controller.dart';

/// The written record of the conversation, updating as it is spoken.
///
/// This is the half of the feature that outlasts the call: the assistant lists
/// what to take, and the list stays on screen so the traveller can check it
/// later instead of asking again.
///
/// That purpose drives one behaviour worth knowing about — the view sticks to
/// the newest line while the user is at the bottom, but stops auto-scrolling
/// the moment they scroll back to re-read something. Dragging a user away from
/// the line they are reading would defeat the point.
class LiveTranscriptView extends StatefulWidget {
  /// Creates a transcript view bound to [controller].
  const LiveTranscriptView({
    required this.controller,
    this.padding = const EdgeInsets.all(16),
    this.emptyState,
    super.key,
  });

  /// The call to display.
  final VoiceSessionController controller;

  /// Padding around the list.
  final EdgeInsets padding;

  /// Shown before anything has been said.
  final Widget? emptyState;

  @override
  State<LiveTranscriptView> createState() => _LiveTranscriptViewState();
}

class _LiveTranscriptViewState extends State<LiveTranscriptView> {
  final ScrollController _scroll = ScrollController();
  bool _stickToBottom = true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_trackScrollPosition);
    widget.controller.addListener(_scheduleAutoScroll);
  }

  /// Treats "within a line or two of the bottom" as following the live text.
  void _trackScrollPosition() {
    if (!_scroll.hasClients) return;
    final distanceFromBottom =
        _scroll.position.maxScrollExtent - _scroll.position.pixels;
    _stickToBottom = distanceFromBottom < 80;
  }

  void _scheduleAutoScroll() {
    if (!_stickToBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || !_stickToBottom) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void didUpdateWidget(LiveTranscriptView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_scheduleAutoScroll);
      widget.controller.addListener(_scheduleAutoScroll);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scheduleAutoScroll);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (BuildContext context, _) {
        final entries = widget.controller.transcript;
        if (entries.isEmpty) {
          return widget.emptyState ?? const _TranscriptEmptyState();
        }

        return ListView.separated(
          controller: _scroll,
          padding: widget.padding,
          itemCount: entries.length,
          separatorBuilder: (_, __) => const SizedBox(height: 12),
          itemBuilder: (BuildContext context, int index) =>
              TranscriptBubble(entry: entries[index]),
        );
      },
    );
  }
}

/// One line of the conversation.
class TranscriptBubble extends StatelessWidget {
  /// Creates a bubble for [entry].
  const TranscriptBubble({required this.entry, super.key});

  /// The line to render.
  final TranscriptEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isUser = entry.speaker == TranscriptSpeaker.user;

    final background = isUser ? colors.secondaryContainer : colors.surfaceContainerHighest;
    final foreground = isUser ? colors.onSecondaryContainer : colors.onSurface;

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.82,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(isUser ? 16 : 4),
              bottomRight: Radius.circular(isUser ? 4 : 16),
            ),
          ),
          child: Column(
            crossAxisAlignment:
                isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                isUser ? 'You' : 'BeforeYouGo',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: foreground.withValues(alpha: 0.7),
                ),
              ),
              const SizedBox(height: 4),
              // Selectable so the traveller can copy the packing list out.
              SelectableText(
                entry.text,
                style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
              ),
              if (entry.isStreaming) ...<Widget>[
                const SizedBox(height: 6),
                _StreamingIndicator(color: foreground.withValues(alpha: 0.6)),
              ],
              if (entry.failed) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  "Couldn't make that out",
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: colors.error),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A quiet marker that more words are still arriving on this line.
class _StreamingIndicator extends StatelessWidget {
  const _StreamingIndicator({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox.square(
          dimension: 10,
          child: CircularProgressIndicator(strokeWidth: 1.5, color: color),
        ),
        const SizedBox(width: 8),
        Text(
          'still speaking',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
        ),
      ],
    );
  }
}

class _TranscriptEmptyState extends StatelessWidget {
  const _TranscriptEmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.record_voice_over_outlined,
              size: 40,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 12),
            Text(
              'Tell BeforeYouGo where you are heading and why.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.outline),
            ),
            const SizedBox(height: 6),
            Text(
              'Everything said here is written down so you can check it later.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}
