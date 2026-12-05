import 'package:cloud_firestore/cloud_firestore.dart';

import '../../voice/beforeyougo_voice.dart';
import '../models/history_models.dart';
import 'history_data.dart';
import 'history_repository.dart';

/// Firestore operations scoped to the account signed in at construction.
class FirestoreHistoryRepository implements HistoryRepository {
  /// Construct after sign-in and replace the repository when accounts change.
  FirestoreHistoryRepository({
    required FirebaseFirestore firestore,
    required HistoryIdentity identity,
  })  : _db = firestore,
        _identity = identity,
        _uid = identity.uid;

  final FirebaseFirestore _db;
  final HistoryIdentity _identity;
  final String? _uid;
  static const _server = GetOptions(source: Source.server);

  Future<T> _withUser<T>(
      Future<T> Function(DocumentReference<Map<String, dynamic>>)
          action) async {
    final uid = _uid;
    if (uid == null || uid != _identity.uid) throw signInRequired;
    try {
      final result = await action(_db.collection('users').doc(uid));
      if (uid != _identity.uid) throw signInRequired;
      return result;
    } on FirebaseException catch (error) {
      final message = switch (error.code) {
        'unauthenticated' => 'Sign in to access your saved history.',
        'permission-denied' => 'Your account could not access this saved data.',
        'unavailable' ||
        'deadline-exceeded' =>
          'Saved data is temporarily unavailable. Check your connection.',
        _ => 'Saved data could not be updated or loaded. Try again.',
      };
      throw HistoryException(message, cause: error);
    }
  }

  @override
  Future<void> createConversation(ConversationRecord conversation) =>
      _withUser((user) {
        final ref =
            user.collection('conversations').doc(checkedId(conversation.id));
        return _db.runTransaction((tx) async {
          final existing = await tx.get(ref);
          if (existing.exists) return;
          tx.set(ref, {
            'createdAt': Timestamp.fromDate(conversation.createdAt),
            'updatedAt': Timestamp.fromDate(conversation.updatedAt),
            'preview': conversation.preview,
            'deleting': false,
          });
        });
      });

  @override
  Future<void> saveMessage(String conversationId, TranscriptEntry entry) async {
    if (!isSavableMessage(entry)) return;
    await _withUser((user) {
      final ref =
          user.collection('conversations').doc(checkedId(conversationId));
      final message = ref.collection('messages').doc(messageKey(entry.id));
      return _db.runTransaction((tx) async {
        final parent = await tx.get(ref);
        final conversation = _activeConversation(parent);
        final previous = (await tx.get(message)).data();
        if (previous != null &&
            !entry.updatedAt
                .isAfter(TranscriptEntry.fromJson(previous).updatedAt)) {
          return;
        }
        final json = entry.toJson()
          ..['createdAt'] = entry.createdAt.toUtc().toIso8601String()
          ..['updatedAt'] = entry.updatedAt.toUtc().toIso8601String();
        tx.set(message, json);
        final activity = recordActivity(conversation, entry);
        if (!identical(activity, conversation)) {
          tx.update(ref, {
            'updatedAt': Timestamp.fromDate(activity.updatedAt),
            'preview': activity.preview,
          });
        }
      });
    });
  }

  @override
  Future<List<ConversationRecord>> listConversations() =>
      _withUser((user) async {
        final result = await user
            .collection('conversations')
            .orderBy('updatedAt', descending: true)
            .get(_server);
        return result.docs.map(_conversation).toList();
      });

  @override
  Future<List<TranscriptEntry>> listMessages(String conversationId) =>
      _withUser((user) async {
        final ref =
            user.collection('conversations').doc(checkedId(conversationId));
        _activeConversation(await ref.get(_server));
        final result = await ref.collection('messages').get(_server);
        return result.docs
            .map((doc) => TranscriptEntry.fromJson(doc.data()))
            .toList()
          ..sort(compareMessages);
      });

  @override
  Future<void> deleteConversation(String conversationId) =>
      _withUser((user) async {
        final ref =
            user.collection('conversations').doc(checkedId(conversationId));
        final found = await _db.runTransaction((tx) async {
          final data = (await tx.get(ref)).data();
          if (data == null) return false;
          if (data['deleting'] != true) tx.update(ref, {'deleting': true});
          return true;
        });
        if (!found) return;

        // Rules block new messages once marked. A fresh server read per batch
        // makes an interrupted delete safe to resume from another client.
        final messages = ref.collection('messages');
        while (true) {
          final page = await messages.limit(400).get(_server);
          if (page.docs.isEmpty) break;
          final batch = _db.batch();
          for (final doc in page.docs) {
            batch.delete(doc.reference);
          }
          await batch.commit();
        }
        await _db.runTransaction((tx) async {
          final data = (await tx.get(ref)).data();
          if (data?['deleting'] == true) tx.delete(ref);
        });
      });

  @override
  Future<SavedChecklist> saveChecklist(
    GeneratedChecklist checklist, {
    String? checklistId,
    String? conversationId,
  }) =>
      _withUser((user) {
        final id = checkedId(checklistId ?? newHistoryId());
        validateChecklist(checklist);
        final ref = user.collection('checklists').doc(id);
        final now = DateTime.now();
        return _db.runTransaction((tx) async {
          final existing = await tx.get(ref);
          final previous = existing.exists ? _checklist(existing) : null;
          if (conversationId != null &&
              conversationId != previous?.conversationId) {
            final source =
                user.collection('conversations').doc(checkedId(conversationId));
            _activeConversation(await tx.get(source));
          }
          final saved = mergeChecklist(
            id: id,
            draft: checklist,
            now: now,
            previous: previous,
            conversationId: conversationId,
          );
          tx.set(ref, _checklistData(saved));
          return saved;
        });
      });

  @override
  Future<List<SavedChecklist>> listChecklists() => _withUser((user) async {
        final result = await user
            .collection('checklists')
            .orderBy('updatedAt', descending: true)
            .get(_server);
        return result.docs.map(_checklist).toList();
      });

  @override
  Future<SavedChecklist> getChecklist(String checklistId) =>
      _withUser((user) async {
        final ref = user.collection('checklists').doc(checkedId(checklistId));
        return _checklist(await ref.get(_server));
      });

  @override
  Future<SavedChecklist> setItemPacked(
    String checklistId,
    String itemId,
    bool packed,
  ) =>
      _withUser((user) {
        final ref = user.collection('checklists').doc(checkedId(checklistId));
        final now = DateTime.now();
        return _db.runTransaction((tx) async {
          final current = _checklist(await tx.get(ref));
          final updated = updateProgress(current, itemId, packed, now);
          if (!identical(updated, current)) {
            tx.set(ref, _checklistData(updated));
          }
          return updated;
        });
      });

  @override
  Future<void> deleteChecklist(String checklistId) => _withUser(
        (user) =>
            user.collection('checklists').doc(checkedId(checklistId)).delete(),
      );

  ConversationRecord _conversation(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? (throw conversationMissing);
    return ConversationRecord(
      id: doc.id,
      createdAt: (data['createdAt'] as Timestamp).toDate(),
      updatedAt: (data['updatedAt'] as Timestamp).toDate(),
      preview: data['preview'] as String? ?? '',
      isDeleting: data['deleting'] == true,
    );
  }

  ConversationRecord _activeConversation(
      DocumentSnapshot<Map<String, dynamic>> doc) {
    final conversation = _conversation(doc);
    if (conversation.isDeleting) throw conversationMissing;
    return conversation;
  }

  SavedChecklist _checklist(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? (throw checklistMissing);
    final items = data['items'] as List<Object?>;
    return SavedChecklist(
      id: doc.id,
      journey: Journey.fromJson(
          Map<String, Object?>.from(data['journey'] as Map<Object?, Object?>)),
      items: items.map((item) => PackingItem.fromJson(
            Map<String, Object?>.from(item as Map<Object?, Object?>),
          )),
      conversationId: data['conversationId'] as String?,
      createdAt: (data['createdAt'] as Timestamp).toDate(),
      updatedAt: (data['updatedAt'] as Timestamp).toDate(),
    );
  }

  Map<String, Object?> _checklistData(SavedChecklist checklist) => {
        'journey': checklist.journey.toJson(),
        'items': checklist.items.map((item) => item.toJson()).toList(),
        'conversationId': checklist.conversationId,
        'createdAt': Timestamp.fromDate(checklist.createdAt),
        'updatedAt': Timestamp.fromDate(checklist.updatedAt),
      };
}
