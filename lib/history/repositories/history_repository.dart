import '../../voice/beforeyougo_voice.dart';
import '../models/history_models.dart';

/// Conversation and checklist storage for one authenticated account.
abstract interface class HistoryRepository {
  /// Creates a call record. Retrying the same ID is safe.
  Future<void> createConversation(ConversationRecord conversation);

  /// Stores a final turn by ID, accepting only newer revisions.
  Future<void> saveMessage(String conversationId, TranscriptEntry entry);

  /// Reads conversations in descending order of activity.
  Future<List<ConversationRecord>> listConversations();

  /// Reads the completed lines of one conversation in chronological order.
  Future<List<TranscriptEntry>> listMessages(String conversationId);

  /// Removes the conversation and all associated messages. Safe to retry.
  Future<void> deleteConversation(String conversationId);

  /// Saves structured output. Reuse [checklistId] for revisions and preserve
  /// each item's ID across revisions to carry its packing status forward.
  Future<SavedChecklist> saveChecklist(
    GeneratedChecklist checklist, {
    String? checklistId,
    String? conversationId,
  });

  /// Reads saved checklists in descending order of activity.
  Future<List<SavedChecklist>> listChecklists();

  /// Reads one checklist with its newest packing status.
  Future<SavedChecklist> getChecklist(String checklistId);

  /// Changes one item and returns the committed checklist.
  Future<SavedChecklist> setItemPacked(
    String checklistId,
    String itemId,
    bool packed,
  );

  /// Removes a checklist, including its packing status.
  Future<void> deleteChecklist(String checklistId);
}

/// A storage or authentication error with a message safe to show in the UI.
class HistoryException implements Exception {
  /// Creates an error. Keep technical details in [cause].
  const HistoryException(this.message, {this.cause});

  /// A message for the traveller.
  final String message;

  /// Original error for callers handling diagnostics.
  final Object? cause;

  @override
  String toString() => message;
}

/// Supplies the Firebase-compatible identity from the team's sign-in system.
abstract interface class HistoryIdentity {
  /// Currently authenticated user, or null while signed out.
  String? get uid;
}
