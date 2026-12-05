import 'package:flutter/material.dart';

import '../../voice/beforeyougo_voice.dart';
import '../models/history_models.dart';
import '../repositories/history_repository.dart';

/// Recent conversations for the account represented by [repository].
class ConversationHistoryScreen extends StatelessWidget {
  /// Creates the history route.
  const ConversationHistoryScreen({
    required this.repository,
    this.activeConversationId,
    super.key,
  });

  /// Account-scoped storage.
  final HistoryRepository repository;

  /// Call currently recording on this screen's device, if any.
  final String? activeConversationId;

  @override
  Widget build(BuildContext context) => _RecordList<ConversationRecord>(
        title: 'Conversation history',
        empty: 'No conversations yet. Start a call to record a conversation.',
        load: repository.listConversations,
        titleOf: (record) =>
            record.preview.isEmpty ? 'Voice call' : record.preview,
        subtitleOf: (context, record) => record.isDeleting
            ? 'Deletion incomplete · retry using the delete button'
            : _formatDate(context, record.updatedAt),
        canOpen: (record) => !record.isDeleting,
        canDelete: (record) => record.id != activeConversationId,
        icon: Icons.chat_bubble_outline,
        delete: (record) => repository.deleteConversation(record.id),
        deleteLabel: 'Delete conversation',
        deleteExplanation: 'This removes the conversation and its messages.',
        details: (record) => ConversationDetailsScreen(
          repository: repository,
          conversation: record,
        ),
      );
}

/// Completed lines of one past conversation.
class ConversationDetailsScreen extends StatefulWidget {
  /// Creates the conversation details route.
  const ConversationDetailsScreen({
    required this.repository,
    required this.conversation,
    super.key,
  });

  /// Account-scoped storage.
  final HistoryRepository repository;

  /// The conversation to display.
  final ConversationRecord conversation;

  @override
  State<ConversationDetailsScreen> createState() =>
      _ConversationDetailsScreenState();
}

class _ConversationDetailsScreenState extends State<ConversationDetailsScreen> {
  late Future<List<TranscriptEntry>> _result = _load();

  Future<List<TranscriptEntry>> _load() =>
      widget.repository.listMessages(widget.conversation.id);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Conversation')),
        body: _PageBody<List<TranscriptEntry>>(
          result: _result,
          retry: () => setState(() {
            _result = _load();
          }),
          content: (context, messages) {
            if (messages.isEmpty) {
              return const _Notice('No completed messages.');
            }
            return ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: messages.length + 1,
              separatorBuilder: (_, index) => const SizedBox(height: 12),
              itemBuilder: (context, index) => index == 0
                  ? Text(
                      _formatDate(context, widget.conversation.createdAt),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelLarge,
                    )
                  : TranscriptBubble(entry: messages[index - 1]),
            );
          },
        ),
      );
}

/// Saved packing checklists and their progress.
class SavedChecklistsScreen extends StatelessWidget {
  /// Creates the saved checklists route.
  const SavedChecklistsScreen({required this.repository, super.key});

  /// Account-scoped storage.
  final HistoryRepository repository;

  @override
  Widget build(BuildContext context) => _RecordList<SavedChecklist>(
        title: 'Saved checklists',
        empty: 'No saved checklists yet.',
        load: repository.listChecklists,
        titleOf: (record) => record.journey.title,
        subtitleOf: (context, record) =>
            '${_packingSummary(record)} · ${_formatDate(context, record.updatedAt)}',
        icon: Icons.checklist_rounded,
        delete: (record) => repository.deleteChecklist(record.id),
        deleteLabel: 'Delete checklist',
        deleteExplanation:
            'This removes the checklist and its packing progress.',
        details: (record) => ChecklistDetailsScreen(
          repository: repository,
          checklistId: record.id,
        ),
      );
}

/// A saved checklist whose checkboxes save changes as they are made.
class ChecklistDetailsScreen extends StatefulWidget {
  /// Creates the checklist details route.
  const ChecklistDetailsScreen({
    required this.repository,
    required this.checklistId,
    super.key,
  });

  /// Account-scoped storage.
  final HistoryRepository repository;

  /// Checklist to open.
  final String checklistId;

  @override
  State<ChecklistDetailsScreen> createState() => _ChecklistDetailsScreenState();
}

class _ChecklistDetailsScreenState extends State<ChecklistDetailsScreen> {
  late Future<SavedChecklist> _result = _load();
  bool _saving = false;

  Future<SavedChecklist> _load() =>
      widget.repository.getChecklist(widget.checklistId);

  Future<void> _setPacked(PackingItem item, bool value) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final checklist = await widget.repository.setItemPacked(
        widget.checklistId,
        item.itemId,
        value,
      );
      if (!mounted) return;
      setState(() {
        _result = Future.value(checklist);
      });
    } on Object catch (error) {
      if (mounted) _showError(context, error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Packing checklist')),
        body: _PageBody<SavedChecklist>(
          result: _result,
          retry: () => setState(() {
            _result = _load();
          }),
          content: (context, checklist) {
            final journey = checklist.journey;
            final details = [
              if (journey.purpose.trim().isNotEmpty &&
                  journey.purpose != journey.title)
                journey.purpose,
              if (journey.duration.trim().isNotEmpty) journey.duration,
            ];
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: checklist.items.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(journey.title,
                            style: Theme.of(context).textTheme.headlineSmall),
                        if (details.isNotEmpty) Text(details.join(' · ')),
                        const SizedBox(height: 16),
                        Text(_packingSummary(checklist)),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: checklist.progress,
                          semanticsLabel: 'Packing progress',
                        ),
                        if (checklist.items.isEmpty)
                          const Padding(
                            padding: EdgeInsets.only(top: 16),
                            child: Text(
                                'There are no packing items on this list.'),
                          ),
                      ],
                    ),
                  );
                }
                final item = checklist.items[index - 1];
                final description = [
                  if (item.category.isNotEmpty) item.category,
                  if (item.required) 'Required',
                  if (item.reason.isNotEmpty) item.reason,
                ];
                return Card(
                  child: CheckboxListTile(
                    value: item.packed,
                    onChanged: _saving
                        ? null
                        : (value) => _setPacked(item, value ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(item.item),
                    subtitle: description.isEmpty
                        ? null
                        : Text(description.join(' · ')),
                  ),
                );
              },
            );
          },
        ),
      );
}

class _RecordList<T> extends StatefulWidget {
  const _RecordList({
    required this.title,
    required this.empty,
    required this.load,
    required this.titleOf,
    required this.subtitleOf,
    required this.icon,
    required this.details,
    required this.delete,
    required this.deleteLabel,
    required this.deleteExplanation,
    this.canOpen,
    this.canDelete,
  });

  final String title;
  final String empty;
  final Future<List<T>> Function() load;
  final String Function(T) titleOf;
  final String Function(BuildContext, T) subtitleOf;
  final bool Function(T)? canOpen;
  final bool Function(T)? canDelete;
  final IconData icon;
  final Widget Function(T) details;
  final Future<void> Function(T) delete;
  final String deleteLabel;
  final String deleteExplanation;

  @override
  State<_RecordList<T>> createState() => _RecordListState<T>();
}

class _RecordListState<T> extends State<_RecordList<T>> {
  late Future<List<T>> _result = widget.load();
  bool _deleting = false;

  void _reload() => setState(() {
        _result = widget.load();
      });

  Future<void> _open(T record) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => widget.details(record)),
    );
    if (mounted) _reload();
  }

  Future<void> _delete(T record) async {
    if (_deleting) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.deleteLabel),
        content: Text(widget.deleteExplanation),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _deleting) return;
    setState(() => _deleting = true);
    try {
      await widget.delete(record);
    } on Object catch (error) {
      if (mounted) _showError(context, error);
    } finally {
      if (mounted) {
        setState(() => _deleting = false);
        _reload();
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            IconButton(
              onPressed: _deleting ? null : _reload,
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: _PageBody<List<T>>(
          result: _result,
          retry: _reload,
          content: (context, records) {
            if (records.isEmpty) return _Notice(widget.empty);
            return ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: records.length,
              itemBuilder: (context, index) {
                final record = records[index];
                final canOpen = widget.canOpen?.call(record) ?? true;
                final canDelete = widget.canDelete?.call(record) ?? true;
                return Card(
                  child: ListTile(
                    leading: Icon(widget.icon),
                    title: Text(
                      widget.titleOf(record),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(widget.subtitleOf(context, record)),
                    onTap: _deleting || !canOpen ? null : () => _open(record),
                    trailing: IconButton(
                      onPressed: _deleting || !canDelete
                          ? null
                          : () => _delete(record),
                      tooltip: widget.deleteLabel,
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ),
                );
              },
            );
          },
        ),
      );
}

class _PageBody<T> extends StatelessWidget {
  const _PageBody({
    required this.result,
    required this.retry,
    required this.content,
  });

  final Future<T> result;
  final VoidCallback retry;
  final Widget Function(BuildContext, T) content;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: FutureBuilder<T>(
              future: result,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return _Notice(_errorMessage(snapshot.error), retry: retry);
                }
                return content(context, snapshot.requireData);
              },
            ),
          ),
        ),
      );
}

class _Notice extends StatelessWidget {
  const _Notice(this.message, {this.retry});

  final String message;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              if (retry != null)
                TextButton(onPressed: retry, child: const Text('Retry')),
            ],
          ),
        ),
      );
}

String _formatDate(BuildContext context, DateTime date) {
  final local = date.toLocal();
  final material = MaterialLocalizations.of(context);
  final time = material.formatTimeOfDay(TimeOfDay.fromDateTime(local));
  return '${material.formatShortDate(local)} · $time';
}

String _packingSummary(SavedChecklist checklist) =>
    '${checklist.packedCount} of ${checklist.items.length} packed';

String _errorMessage(Object? error) => error is HistoryException
    ? error.message
    : 'Saved data is unavailable. Please try again.';

void _showError(BuildContext context, Object error) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(_errorMessage(error))),
  );
}
