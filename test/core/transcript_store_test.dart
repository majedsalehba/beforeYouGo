import 'package:beforeyougo_voice/voice/src/core/transcript.dart';
import 'package:beforeyougo_voice/voice/src/core/transcript_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// A clock that advances a second per read, so timestamps are deterministic
/// but still ordered.
DateTime Function() _fakeClock() {
  var tick = 0;
  return () => DateTime.utc(2026, 1, 1).add(Duration(seconds: tick++));
}

void main() {
  late TranscriptStore store;

  setUp(() => store = TranscriptStore(clock: _fakeClock()));
  tearDown(() => store.dispose());

  test('accumulates deltas into one growing line', () {
    store.appendDelta(
        itemId: 'a', speaker: TranscriptSpeaker.assistant, delta: 'Pack ');
    store.appendDelta(
        itemId: 'a', speaker: TranscriptSpeaker.assistant, delta: 'water');

    expect(store.entries, hasLength(1));
    expect(store.entries.single.text, 'Pack water');
    expect(store.entries.single.isFinal, isFalse);
    expect(store.entries.single.isStreaming, isTrue);
  });

  test('keeps lines in the order they were spoken', () {
    store.appendDelta(
        itemId: 'u1', speaker: TranscriptSpeaker.user, delta: 'Desert trip');
    store.appendDelta(
        itemId: 'a1', speaker: TranscriptSpeaker.assistant, delta: 'Got it');

    expect(store.entries.map((e) => e.id), <String>['u1', 'a1']);
    expect(store.entries.first.speaker, TranscriptSpeaker.user);
  });

  test('the completed transcript replaces accumulated deltas', () {
    store.appendDelta(
        itemId: 'a', speaker: TranscriptSpeaker.assistant, delta: 'Pack wat');
    store.complete(
      itemId: 'a',
      speaker: TranscriptSpeaker.assistant,
      text: 'Pack water and sunscreen.',
    );

    expect(store.entries.single.text, 'Pack water and sunscreen.');
    expect(store.entries.single.isFinal, isTrue);
  });

  test('deltas arriving after completion are ignored', () {
    store.complete(
        itemId: 'a', speaker: TranscriptSpeaker.assistant, text: 'Final.');
    store.appendDelta(
        itemId: 'a', speaker: TranscriptSpeaker.assistant, delta: ' stray');

    expect(store.entries.single.text, 'Final.');
  });

  test('completing with no text keeps what the deltas built', () {
    store.appendDelta(
        itemId: 'a', speaker: TranscriptSpeaker.assistant, delta: 'Only this');
    store.complete(
        itemId: 'a', speaker: TranscriptSpeaker.assistant, text: '');

    expect(store.entries.single.text, 'Only this');
    expect(store.entries.single.isFinal, isTrue);
  });

  test('silence does not leave an empty bubble in the chat', () {
    store.appendDelta(
        itemId: 'u', speaker: TranscriptSpeaker.user, delta: '   ');
    store.complete(itemId: 'u', speaker: TranscriptSpeaker.user, text: '');

    expect(store.entries, isEmpty);
  });

  group('finalizedTurns — what the history layer saves', () {
    test('emits once per completed line, never per delta', () async {
      final saved = <TranscriptEntry>[];
      store.finalizedTurns.listen(saved.add);

      store.appendDelta(
          itemId: 'a', speaker: TranscriptSpeaker.assistant, delta: 'Pack ');
      store.appendDelta(
          itemId: 'a', speaker: TranscriptSpeaker.assistant, delta: 'water');
      await Future<void>.delayed(Duration.zero);
      expect(saved, isEmpty, reason: 'deltas must not reach the history layer');

      store.complete(
          itemId: 'a',
          speaker: TranscriptSpeaker.assistant,
          text: 'Pack water.');
      await Future<void>.delayed(Duration.zero);

      expect(saved, hasLength(1));
      expect(saved.single.text, 'Pack water.');
      expect(saved.single.isFinal, isTrue);
    });

    test('completing twice does not double-save', () async {
      final saved = <TranscriptEntry>[];
      store.finalizedTurns.listen(saved.add);

      store.complete(
          itemId: 'a', speaker: TranscriptSpeaker.assistant, text: 'Same.');
      store.complete(
          itemId: 'a', speaker: TranscriptSpeaker.assistant, text: 'Same.');
      await Future<void>.delayed(Duration.zero);

      expect(saved, hasLength(1));
    });

    test('a failed transcription is not published for saving', () async {
      final saved = <TranscriptEntry>[];
      store.finalizedTurns.listen(saved.add);

      store.appendDelta(
          itemId: 'u', speaker: TranscriptSpeaker.user, delta: 'partial');
      store.markFailed(itemId: 'u');
      await Future<void>.delayed(Duration.zero);

      expect(saved, isEmpty);
      expect(store.entries.single.failed, isTrue);
    });
  });

  test('changes stream drives the live chat', () async {
    final snapshots = <int>[];
    store.changes.listen((entries) => snapshots.add(entries.length));

    store.appendDelta(
        itemId: 'a', speaker: TranscriptSpeaker.assistant, delta: 'one');
    store.appendDelta(
        itemId: 'b', speaker: TranscriptSpeaker.assistant, delta: 'two');
    await Future<void>.delayed(Duration.zero);

    expect(snapshots, <int>[1, 2]);
  });

  test('clear empties the conversation', () {
    store.appendDelta(
        itemId: 'a', speaker: TranscriptSpeaker.assistant, delta: 'hi');
    store.clear();

    expect(store.entries, isEmpty);
    expect(store.isEmpty, isTrue);
  });

  test('entries survive a round trip through json', () {
    store.complete(
        itemId: 'a', speaker: TranscriptSpeaker.assistant, text: 'Bring a map.');
    final original = store.entries.single;

    final restored = TranscriptEntry.fromJson(original.toJson());

    expect(restored, original);
  });
}
