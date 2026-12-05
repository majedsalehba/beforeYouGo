import 'dart:async';

import 'package:beforeyougo_voice/demo/voice_demo_app.dart';
import 'package:beforeyougo_voice/history/beforeyougo_history.dart';
import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Start stays disabled until history opens after a retry', (
    tester,
  ) async {
    final first = Completer<HistoryRepository>();
    final retry = Completer<HistoryRepository>();
    final attempts = [first.future, retry.future].iterator;
    await tester.pumpWidget(
      MaterialApp(
        home: VoiceDemoScreen(openHistory: () {
          attempts.moveNext();
          return attempts.current;
        }),
      ),
    );

    final startButton = find.descendant(
      of: find.byType(VoiceStartButton),
      matching: find.byType(InkWell),
    );
    expect(tester.widget<InkWell>(startButton).onTap, isNull);

    first.completeError(const HistoryException('Could not sign in.'));
    await tester.pumpAndSettle();
    expect(find.text('Could not sign in.'), findsOneWidget);
    expect(tester.widget<InkWell>(startButton).onTap, isNull);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(tester.widget<InkWell>(startButton).onTap, isNull);

    retry.complete(MemoryHistoryStore().forUser('demo-test'));
    await tester.pumpAndSettle();
    expect(tester.widget<InkWell>(startButton).onTap, isNotNull);
  });
}
