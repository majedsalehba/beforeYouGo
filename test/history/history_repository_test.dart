import 'package:beforeyougo_voice/history/beforeyougo_history.dart';
import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';
import 'package:flutter_test/flutter_test.dart';

import 'history_test_data.dart';

void main() {
  late MemoryHistoryStore store;
  late HistoryRepository history;

  setUp(() {
    store = MemoryHistoryStore();
    history = store.forUser('alice');
  });

  test('creates conversations and sorts them by most recent activity',
      () async {
    await history.createConversation(call('first'));
    await history.createConversation(call('second', seconds: 5));
    expect((await history.listConversations()).map((c) => c.id),
        ['second', 'first']);

    await history.saveMessage('first', message('reply', second: 6));
    await history.createConversation(call('first'));
    final ordered = await history.listConversations();
    expect(ordered.map((c) => c.id), ['first', 'second']);
    expect(ordered.first.preview, 'Pack a water bottle');
  });

  test('stores both speakers in creation order and skips unusable lines',
      () async {
    await history.createConversation(call('voice'));
    await history.saveMessage('voice', message('later', second: 5));
    await history.saveMessage(
      'voice',
      message('first', speaker: TranscriptSpeaker.user),
    );
    await history.saveMessage('voice', message('partial', isFinal: false));
    await history.saveMessage('voice', message('failed', failed: true));
    await history.saveMessage('voice', message('empty', text: ' \n '));
    await history.saveMessage('voice', message(''));

    final saved = await history.listMessages('voice');
    expect(saved.map((entry) => entry.id), ['first', 'later']);
    expect(saved.map((entry) => entry.speaker), [
      TranscriptSpeaker.user,
      TranscriptSpeaker.assistant,
    ]);
  });

  test('duplicate and older revisions cannot overwrite the latest line',
      () async {
    await history.createConversation(call('one'));
    await history.createConversation(call('two'));
    final original = message('item/1');
    final revised = message('item/1', updated: 8, text: 'Pack a large bottle');
    await history.saveMessage('one', original);
    await history.saveMessage('one', original);
    await history.saveMessage('one', revised);
    await history.saveMessage('one', original);
    await history.saveMessage('two', original);

    expect(await history.listMessages('one'), [revised]);
    expect(await history.listMessages('two'), [original]);
  });

  test('deletes all conversation messages and preserves saved checklists',
      () async {
    await history.createConversation(call('voice'));
    await history.saveMessage('voice', message('reply'));
    final list = await history.saveChecklist(
      checklistFixture(),
      conversationId: 'voice',
    );
    await history.deleteConversation('voice');
    await history.deleteConversation('voice');
    expect(await history.listConversations(), isEmpty);
    await expectLater(
        history.listMessages('voice'), throwsA(isA<HistoryException>()));
    expect((await history.getChecklist(list.id)).conversationId, 'voice');
    await history.createConversation(call('voice'));
    expect(await history.listMessages('voice'), isEmpty);
  });

  test('persists packed and unpacked states across opens and revisions',
      () async {
    final saved = await history.saveChecklist(checklistFixture());
    final committed = await history.setItemPacked(saved.id, 'water', true);
    expect(committed.progress, 0.5);
    expect((await history.listChecklists()).single.packedCount, 1);

    final reopened = store.forUser('alice');
    final revised = await reopened.saveChecklist(
      checklistFixture(revised: true),
      checklistId: saved.id,
    );
    expect(revised.createdAt, saved.createdAt);
    expect(revised.items.first.reason, 'Bring extra water.');
    expect(revised.items.map((item) => item.packed), [true, false, false]);

    await reopened.setItemPacked(saved.id, 'water', false);
    expect((await history.getChecklist(saved.id)).packedCount, 0);
    await reopened.deleteChecklist(saved.id);
    expect(await history.listChecklists(), isEmpty);
  });

  test('reports invalid checklist items and missing updates', () async {
    final fixture = checklistFixture();
    await expectLater(
      history.saveChecklist(GeneratedChecklist(
        journey: fixture.journey,
        items: [fixture.items.first, fixture.items.first],
      )),
      throwsA(isA<HistoryException>()),
    );
    final list = await history.saveChecklist(fixture);
    await expectLater(
      history.setItemPacked(list.id, 'missing', true),
      throwsA(isA<HistoryException>()),
    );
    expect((await history.getChecklist(list.id)).packedCount, 0);
  });

  test('repositories scope conversations, messages and checklists by user',
      () async {
    final bob = store.forUser('bob');
    await history.createConversation(call('shared-id'));
    await history.saveMessage('shared-id', message('one'));
    final aliceList = await history.saveChecklist(checklistFixture());

    expect(await bob.listConversations(), isEmpty);
    expect(await bob.listChecklists(), isEmpty);
    await expectLater(
        bob.listMessages('shared-id'), throwsA(isA<HistoryException>()));
    await expectLater(
        bob.getChecklist(aliceList.id), throwsA(isA<HistoryException>()));
    await bob.createConversation(call('shared-id'));
    await bob.deleteConversation('shared-id');
    expect((await history.listMessages('shared-id')).length, 1);
  });
}
