import '../../voice/beforeyougo_voice.dart';
import '../models/history_models.dart';
import 'history_data.dart';
import 'history_repository.dart';

/// In-memory user partitions for the credential-free demo and tests.
class MemoryHistoryStore {
  final _users = <String, _UserData>{};

  /// Opens a repository backed by [uid]'s in-memory records.
  HistoryRepository forUser(String uid, {DateTime Function()? clock}) =>
      _MemoryHistoryRepository(
        _users.putIfAbsent(checkedId(uid), _UserData.new),
        clock ?? DateTime.now,
      );
}

class _UserData {
  final conversations = <String, ConversationRecord>{};
  final messages = <String, Map<String, TranscriptEntry>>{};
  final checklists = <String, SavedChecklist>{};
}

class _MemoryHistoryRepository implements HistoryRepository {
  _MemoryHistoryRepository(this._data, this._now);

  final _UserData _data;
  final DateTime Function() _now;

  @override
  Future<void> createConversation(ConversationRecord conversation) async {
    _data.conversations.putIfAbsent(
      checkedId(conversation.id),
      () => conversation,
    );
  }

  @override
  Future<void> saveMessage(String conversationId, TranscriptEntry entry) async {
    if (!isSavableMessage(entry)) return;
    final conversation = _data.conversations[conversationId];
    if (conversation == null || conversation.isDeleting) {
      throw conversationMissing;
    }
    final messages = _data.messages.putIfAbsent(conversationId, () => {});
    final key = messageKey(entry.id);
    final previous = messages[key];
    if (previous != null && !entry.updatedAt.isAfter(previous.updatedAt)) {
      return;
    }
    messages[key] = entry;
    _data.conversations[conversationId] = recordActivity(conversation, entry);
  }

  @override
  Future<List<ConversationRecord>> listConversations() async =>
      _data.conversations.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  @override
  Future<List<TranscriptEntry>> listMessages(String conversationId) async {
    final conversation = _data.conversations[conversationId];
    if (conversation == null || conversation.isDeleting) {
      throw conversationMissing;
    }
    return (_data.messages[conversationId]?.values.toList() ??
        <TranscriptEntry>[])
      ..sort(compareMessages);
  }

  @override
  Future<void> deleteConversation(String conversationId) async {
    _data.messages.remove(conversationId);
    _data.conversations.remove(conversationId);
  }

  @override
  Future<SavedChecklist> saveChecklist(
    GeneratedChecklist checklist, {
    String? checklistId,
    String? conversationId,
  }) async {
    final id = checkedId(checklistId ?? newHistoryId());
    validateChecklist(checklist);
    final previous = _data.checklists[id];
    if (conversationId != null && conversationId != previous?.conversationId) {
      final source = _data.conversations[conversationId];
      if (source == null || source.isDeleting) throw conversationMissing;
    }
    return _data.checklists[id] = mergeChecklist(
      id: id,
      draft: checklist,
      now: _now(),
      previous: previous,
      conversationId: conversationId,
    );
  }

  @override
  Future<List<SavedChecklist>> listChecklists() async =>
      _data.checklists.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  @override
  Future<SavedChecklist> getChecklist(String checklistId) async =>
      _data.checklists[checklistId] ?? (throw checklistMissing);

  @override
  Future<SavedChecklist> setItemPacked(
    String checklistId,
    String itemId,
    bool packed,
  ) async {
    final current = _data.checklists[checklistId] ?? (throw checklistMissing);
    return _data.checklists[checklistId] = updateProgress(
      current,
      itemId,
      packed,
      _now(),
    );
  }

  @override
  Future<void> deleteChecklist(String checklistId) async {
    _data.checklists.remove(checklistId);
  }
}
