import 'package:beforeyougo_voice/history/beforeyougo_history.dart';
import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';

final startTime = DateTime.utc(2026, 12, 5, 8);

ConversationRecord call(String id, {int seconds = 0}) {
  final start = startTime.add(Duration(seconds: seconds));
  return ConversationRecord(id: id, createdAt: start, updatedAt: start);
}

TranscriptEntry message(
  String id, {
  String text = 'Pack a water bottle',
  int second = 1,
  int? updated,
  bool isFinal = true,
  bool failed = false,
  TranscriptSpeaker speaker = TranscriptSpeaker.assistant,
}) =>
    TranscriptEntry(
      id: id,
      speaker: speaker,
      text: text,
      createdAt: startTime.add(Duration(seconds: second)),
      updatedAt: startTime.add(Duration(seconds: updated ?? second)),
      isFinal: isFinal,
      failed: failed,
    );

GeneratedChecklist checklistFixture({bool revised = false}) =>
    GeneratedChecklist(
      journey: const Journey(
        destination: 'Pulau Ubin',
        purpose: 'A day hike',
        duration: '1 day',
      ),
      items: [
        PackingItem(
          itemId: 'water',
          item: 'Water bottle',
          category: 'Hydration',
          reason: revised ? 'Bring extra water.' : 'Refill before hiking.',
          required: true,
        ),
        const PackingItem(itemId: 'map', item: 'Trail map'),
        if (revised) const PackingItem(itemId: 'torch', item: 'Torch'),
      ],
    );
