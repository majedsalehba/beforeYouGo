import 'dart:convert';
import 'dart:math';

import '../../voice/beforeyougo_voice.dart';
import '../models/history_models.dart';
import 'history_repository.dart';

final _random = Random.secure();
final _validId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

String newHistoryId() => List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();

String checkedId(String id) {
  if (!_validId.hasMatch(id) || (id.startsWith('__') && id.endsWith('__'))) {
    throw const HistoryException('This saved record has an invalid ID.');
  }
  return id;
}

bool isSavableMessage(TranscriptEntry entry) =>
    entry.isFinal &&
    !entry.failed &&
    entry.id.trim().isNotEmpty &&
    entry.text.trim().isNotEmpty;

String messageKey(String id) {
  final bytes = utf8.encode(id);
  if (bytes.length > 1000) {
    throw const HistoryException('A conversation line has an invalid ID.');
  }
  return 'm_${base64Url.encode(bytes)}';
}

int compareMessages(TranscriptEntry a, TranscriptEntry b) {
  final byTime = a.createdAt.compareTo(b.createdAt);
  return byTime == 0 ? a.id.compareTo(b.id) : byTime;
}

ConversationRecord recordActivity(
  ConversationRecord conversation,
  TranscriptEntry entry,
) {
  if (entry.updatedAt.isBefore(conversation.updatedAt)) return conversation;
  return ConversationRecord(
    id: conversation.id,
    createdAt: conversation.createdAt,
    updatedAt: entry.updatedAt,
    preview: String.fromCharCodes(entry.text.trim().runes.take(120)),
  );
}

void validateChecklist(GeneratedChecklist checklist) {
  final ids = <String>{};
  if (checklist.items.length > 100 ||
      checklist.journey.toJson().values.any(
            (value) => (value as String).length > 250,
          )) {
    throw const HistoryException('This checklist is too large to save.');
  }
  for (final item in checklist.items) {
    if (item.itemId.trim().isEmpty ||
        item.itemId.length > 128 ||
        !ids.add(item.itemId) ||
        item.item.trim().isEmpty ||
        item.item.length > 180 ||
        item.category.length > 80 ||
        item.reason.length > 600) {
      throw const HistoryException(
          'This checklist has an invalid packing item.');
    }
  }
}

SavedChecklist mergeChecklist({
  required String id,
  required GeneratedChecklist draft,
  required DateTime now,
  required SavedChecklist? previous,
  String? conversationId,
}) {
  final progress = {
    for (final item in previous?.items ?? const <PackingItem>[])
      item.itemId: item.packed,
  };
  return SavedChecklist(
    id: id,
    conversationId: conversationId ?? previous?.conversationId,
    journey: draft.journey,
    items: draft.items.map(
      (item) => item.withPacked(progress[item.itemId] ?? item.packed),
    ),
    createdAt: previous?.createdAt ?? now,
    updatedAt: previous == null ? now : latestTime(previous.updatedAt, now),
  );
}

SavedChecklist updateProgress(
  SavedChecklist checklist,
  String itemId,
  bool packed,
  DateTime now,
) {
  final index = checklist.items.indexWhere((item) => item.itemId == itemId);
  if (index == -1) {
    throw const HistoryException('This item is no longer on the checklist.');
  }
  final item = checklist.items[index];
  if (item.packed == packed) return checklist;
  final items = checklist.items.toList();
  items[index] = item.withPacked(packed);
  return SavedChecklist(
    id: checklist.id,
    journey: checklist.journey,
    items: items,
    conversationId: checklist.conversationId,
    createdAt: checklist.createdAt,
    updatedAt: latestTime(checklist.updatedAt, now),
  );
}

DateTime latestTime(DateTime a, DateTime b) => a.isAfter(b) ? a : b;

const signInRequired =
    HistoryException('Sign in to access your saved history.');
const conversationMissing =
    HistoryException('This conversation is unavailable.');
const checklistMissing = HistoryException('This checklist is unavailable.');
