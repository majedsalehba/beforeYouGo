import 'dart:async';

import 'package:beforeyougo_voice/history/beforeyougo_history.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'history_test_data.dart';

void main() {
  testWidgets('conversation list opens sorted messages and confirms deletion', (
    tester,
  ) async {
    final repository = MemoryHistoryStore().forUser('widget-account');
    await repository.createConversation(call('first'));
    await repository.saveMessage(
        'first', message('one', text: 'An earlier line'));
    await repository.saveMessage(
      'first',
      message('two', text: 'Pack sunscreen', second: 2),
    );
    await tester.pumpWidget(
      MaterialApp(home: ConversationHistoryScreen(repository: repository)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pack sunscreen'));
    await tester.pumpAndSettle();

    expect(find.text('An earlier line'), findsOneWidget);
    expect(find.text('Pack sunscreen'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('An earlier line')).dy,
      lessThan(tester.getTopLeft(find.text('Pack sunscreen')).dy),
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete conversation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No conversations yet'), findsOneWidget);
    expect(await repository.listConversations(), isEmpty);
  });

  testWidgets('loading and authentication errors have a working retry', (
    tester,
  ) async {
    final repository = _DelayedHistory();
    await tester.pumpWidget(
      MaterialApp(home: ConversationHistoryScreen(repository: repository)),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    repository.firstRequest
        .completeError(const HistoryException('Sign in first.'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in first.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No conversations yet'), findsOneWidget);
  });

  testWidgets('checklist detail saves packing progress and can be reopened', (
    tester,
  ) async {
    final repository = MemoryHistoryStore().forUser('widget-account');
    final saved = await repository.saveChecklist(checklistFixture());
    await tester.pumpWidget(
      MaterialApp(home: SavedChecklistsScreen(repository: repository)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pulau Ubin'));
    await tester.pumpAndSettle();
    expect(find.text('0 of 2 packed'), findsOneWidget);
    expect(
        find.textContaining('Hydration · Required · Refill'), findsOneWidget);
    await tester.tap(find.text('Water bottle'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2 packed'), findsOneWidget);
    expect((await repository.getChecklist(saved.id)).progress, 0.5);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('1 of 2 packed'), findsOneWidget);
    await tester.tap(find.text('Pulau Ubin'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<CheckboxListTile>(find.byType(CheckboxListTile).first)
            .value,
        isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete checklist'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('No saved checklists yet.'), findsOneWidget);
  });
}

class _DelayedHistory implements HistoryRepository {
  final firstRequest = Completer<List<ConversationRecord>>();
  bool _requested = false;

  @override
  Future<List<ConversationRecord>> listConversations() {
    if (_requested) return Future.value([]);
    _requested = true;
    return firstRequest.future;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
