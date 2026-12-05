import 'dart:async';

import 'package:flutter/material.dart';

import '../history/beforeyougo_history.dart';
import '../voice/beforeyougo_voice.dart';
import 'demo_history.dart';

/// A harness for developing and demonstrating the voice module on its own.
///
/// **This is not the app's Start screen.** The real one is Muath's; this exists
/// so the voice flow can be run, demoed and debugged before the rest of the app
/// is wired together. When the module is merged, delete `lib/demo/` and
/// `lib/main.dart` and drive [VoiceSessionController] from the real screen —
/// the widgets used below are the same ones it will use.
class VoiceDemoApp extends StatelessWidget {
  /// Creates the harness app.
  const VoiceDemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BeforeYouGo — voice',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF2E6F5E),
        brightness: Brightness.light,
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: const Color(0xFF2E6F5E),
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const VoiceDemoScreen(),
    );
  }
}

/// The harness screen: one Start button, the live transcript, and the controls.
class VoiceDemoScreen extends StatefulWidget {
  /// Creates the harness screen.
  const VoiceDemoScreen({this.openHistory, super.key});

  /// Optional repository loader for exercising the harness with a test store.
  final Future<HistoryRepository> Function()? openHistory;

  @override
  State<VoiceDemoScreen> createState() => _VoiceDemoScreenState();
}

class _VoiceDemoScreenState extends State<VoiceDemoScreen> {
  /// Built once and disposed with the screen. With no `--dart-define` this
  /// resolves to the scripted mock, so a fresh clone runs with no setup.
  late final VoiceSessionController _controller = VoiceSessionController.forApp(
    sessionConfig: const VoiceSessionConfig.defaults(
      instructions: _fallbackInstructions,
    ),
  );

  /// A placeholder prompt so the harness has something coherent to say.
  ///
  /// The real instructions, follow-up questions and checklist wording are
  /// Faisal's — this is only here so the module can be demonstrated before his
  /// work lands, and should be replaced by it rather than merged with it.
  static const String _fallbackInstructions =
      'You are BeforeYouGo, a travel-preparation assistant. The traveller will '
      'tell you where they are going and why. Ask at most one short follow-up '
      'question if something essential is missing, then give a clear, specific '
      'list of what they need to take or do before leaving. Keep it practical '
      'and keep it brief enough to say out loud.';

  bool _showDebugPanel = false;
  final _demoHistory = DemoHistory();
  VoiceHistoryRecorder? _recorder;
  String? _historyError;

  @override
  void initState() {
    super.initState();
    unawaited(_openHistory());
  }

  Future<void> _openHistory() async {
    setState(() => _historyError = null);
    try {
      final repository = await (widget.openHistory ?? _demoHistory.open)();
      if (!mounted) return;
      setState(() {
        _recorder = VoiceHistoryRecorder(
          voice: _controller,
          repository: repository,
        );
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _historyError = error is HistoryException
            ? error.message
            : 'History is unavailable. Check the Firebase demo setup and retry.';
      });
    }
  }

  Future<void> _openSavedData(_SavedDataAction action) async {
    final recorder = _recorder;
    if (recorder == null) return;
    final repository = recorder.repository;
    if (action == _SavedDataAction.example) {
      final source = recorder.conversationId;
      try {
        await recorder.waitForWrites();
        await repository.saveChecklist(
          DemoHistory.exampleChecklist(),
          conversationId: source,
        );
      } on Object catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(error is HistoryException
                  ? error.message
                  : 'The example checklist could not be saved.'),
            ),
          );
        }
        return;
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => action == _SavedDataAction.conversations
            ? ConversationHistoryScreen(
                repository: repository,
                activeConversationId: _controller.connectionState.canStart
                    ? null
                    : recorder.conversationId,
              )
            : SavedChecklistsScreen(repository: repository),
      ),
    );
  }

  @override
  void dispose() {
    final recorder = _recorder;
    if (recorder == null) {
      _controller.dispose();
    } else {
      final stopping = recorder.stop();
      recorder.dispose();
      unawaited(stopping.whenComplete(_controller.dispose));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('BeforeYouGo — voice'),
        actions: <Widget>[
          PopupMenuButton<_SavedDataAction>(
            enabled: _recorder != null,
            tooltip: 'History and saved checklists',
            icon: const Icon(Icons.bookmarks_outlined),
            onSelected: _openSavedData,
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: _SavedDataAction.conversations,
                child: Text('Conversation history'),
              ),
              const PopupMenuItem(
                value: _SavedDataAction.checklists,
                child: Text('Saved checklists'),
              ),
              if (_controller.isUsingMock)
                const PopupMenuItem(
                  value: _SavedDataAction.example,
                  child: Text('Save example checklist'),
                ),
            ],
          ),
          IconButton(
            tooltip: 'Developer tools',
            onPressed: () => setState(() => _showDebugPanel = !_showDebugPanel),
            icon: Icon(
                _showDebugPanel ? Icons.bug_report : Icons.bug_report_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: <Widget>[
            Column(
              children: <Widget>[
                if (_controller.isUsingMock)
                  const _MockModeBanner(
                    memoryHistory: DemoHistory.mode == 'memory',
                  ),
                if (_historyError case final error?)
                  _HistoryNotice(message: error, retry: _openHistory)
                else if (_recorder case final recorder?)
                  ListenableBuilder(
                    listenable: recorder,
                    builder: (_, child) {
                      final error = recorder.writeError;
                      if (error == null) return const SizedBox.shrink();
                      return _HistoryNotice(
                        message:
                            'History has unsaved changes. ${error.message}',
                        retry: recorder.isSaving
                            ? null
                            : recorder.retryFailedWrites,
                      );
                    },
                  )
                else
                  const LinearProgressIndicator(
                    semanticsLabel: 'Connecting saved history',
                  ),
                Expanded(
                  child: _recorder == null
                      ? const SizedBox.shrink()
                      : LiveTranscriptView(controller: _controller),
                ),
                ListenableBuilder(
                  listenable: _controller,
                  builder: (BuildContext context, _) {
                    final error = _controller.lastError;
                    if (error == null) return const SizedBox.shrink();
                    return _ErrorNotice(message: error);
                  },
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  child: Column(
                    children: <Widget>[
                      if (_recorder != null)
                        ListenableBuilder(
                          listenable: _controller,
                          builder: (BuildContext context, _) {
                            final state = _controller.connectionState;
                            final caption = state.isLive
                                ? _controller.activity.label
                                : state.isStarting
                                    ? state.label
                                    : 'Tap Start and say where you are going.';
                            return Text(
                              caption,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.outline,
                              ),
                            );
                          },
                        ),
                      const SizedBox(height: 16),
                      VoiceStartButton(
                        controller: _controller,
                        onToggle: _recorder?.toggle,
                        enabled: _recorder != null,
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          MicrophoneMuteButton(controller: _controller),
                        ],
                      ),
                      if (_showDebugPanel) ...<Widget>[
                        const SizedBox(height: 16),
                        DebugEventLog(controller: _controller),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            // Live WebRTC calls need an audio sink on web. The scripted
            // transport only emits text and has no audio to render.
            if (!_controller.isUsingMock)
              VoiceAudioOutput(controller: _controller),
          ],
        ),
      ),
    );
  }
}

/// Says plainly that the conversation is scripted. A mock that looks real is
/// worse than no mock — especially in front of judges.
class _MockModeBanner extends StatelessWidget {
  const _MockModeBanner({required this.memoryHistory});

  final bool memoryHistory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      color: theme.colorScheme.tertiaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: <Widget>[
          Icon(Icons.science_outlined,
              size: 18, color: theme.colorScheme.onTertiaryContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Demo mode — scripted replies, no live AI. '
              '${memoryHistory ? 'Saved data lasts until the app closes.' : ''}',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onTertiaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _SavedDataAction { conversations, checklists, example }

class _HistoryNotice extends StatelessWidget {
  const _HistoryNotice({required this.message, required this.retry});

  final String message;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(child: Text(message)),
              TextButton(onPressed: retry, child: const Text('Retry')),
            ],
          ),
        ),
      );
}

class _ErrorNotice extends StatelessWidget {
  const _ErrorNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.error_outline_rounded,
              size: 18, color: theme.colorScheme.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
