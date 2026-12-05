import 'dart:async';

import 'package:beforeyougo_voice/history/beforeyougo_history.dart';
import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late VoiceSessionController voice;
  late HistoryRepository store;
  late _ControlledHistory repository;
  late VoiceHistoryRecorder recorder;
  Completer<bool>? microphonePermission;

  setUp(() {
    microphonePermission = null;
    voice = VoiceSessionController(
      session: VoiceSession(
        tokenProvider: const StaticTokenProvider(
          RealtimeCredentials(clientSecret: 'mock'),
        ),
        transportFactory: () => MockRealtimeTransport(
          autoPlay: false,
          script: const [MockTurn(user: 'Day hike', assistant: 'Bring water')],
          connectDelay: Duration.zero,
          thinkingDelay: Duration.zero,
          typingInterval: Duration.zero,
          turnGap: Duration.zero,
        ),
        ensureMicrophonePermission: () =>
            microphonePermission?.future ?? Future.value(true),
      ),
      isUsingMock: true,
    );
    store = MemoryHistoryStore().forUser('voice');
    repository = _ControlledHistory(store);
    recorder = VoiceHistoryRecorder(voice: voice, repository: repository);
    addTearDown(voice.dispose);
  });

  test('original mock sends completed turns to a new record on each call',
      () async {
    addTearDown(recorder.dispose);
    await recorder.start();
    final first = recorder.conversationId!;
    voice.commitTurn();
    await _until(
        () => voice.transcript.length == 2 && voice.transcript.last.isFinal);
    await recorder.stop();
    await recorder.waitForWrites();
    final messages = await store.listMessages(first);
    expect(messages.map((entry) => entry.text), [
      'Day hike',
      'Bring water',
    ]);
    expect(messages.map((entry) => entry.speaker), [
      TranscriptSpeaker.user,
      TranscriptSpeaker.assistant,
    ]);

    await recorder.start();
    final second = recorder.conversationId!;
    expect(second, isNot(first));
    voice.commitTurn();
    await _until(
        () => voice.transcript.length == 2 && voice.transcript.last.isFinal);
    await recorder.stop();
    await recorder.waitForWrites();
    expect((await store.listMessages(second)).length, 2);
    expect((await store.listMessages(first)).length, 2);
  });

  test('Stop closes a call still waiting for microphone permission', () async {
    addTearDown(recorder.dispose);
    final permission = microphonePermission = Completer<bool>();
    final starting = recorder.start();
    await _until(
      () => voice.connectionState == VoiceConnectionState.requestingPermission,
    );

    final stopping = recorder.stop();
    await Future<void>.delayed(Duration.zero);
    permission.complete(true);
    await Future.wait([starting, stopping]);
    await recorder.waitForWrites();

    expect(voice.connectionState, VoiceConnectionState.closed);
    expect(await store.listConversations(), isEmpty);
  });

  test('retains database failures and retries without interrupting voice',
      () async {
    addTearDown(recorder.dispose);
    repository.failCreate = true;
    await recorder.start();
    final id = recorder.conversationId!;
    _complete(voice, 'one', 'Original');
    await _until(() => recorder.writeError != null);
    expect(voice.connectionState.isLive, isTrue);
    expect(await store.listConversations(), isEmpty);

    repository.failCreate = false;
    repository.failSave = true;
    await recorder.retryFailedWrites();
    expect(recorder.writeError?.message, 'Database unavailable');
    expect(await store.listMessages(id), isEmpty);

    _complete(voice, 'one', 'Corrected');
    _complete(voice, 'two', 'Second line');
    await Future<void>.delayed(Duration.zero);
    repository.failSave = false;
    await recorder.retryFailedWrites();
    expect(recorder.writeError, isNull);
    expect((await store.listMessages(id)).map((entry) => entry.text), [
      'Corrected',
      'Second line',
    ]);
  });

  test('delayed writes stay with their call after Stop and Start', () async {
    addTearDown(recorder.dispose);
    final blockedWrite = Completer<void>();
    repository.firstSave = blockedWrite.future;
    await recorder.start();
    final first = recorder.conversationId!;
    _complete(voice, 'same-id', 'First call');
    await recorder.stop();

    await recorder.start();
    final second = recorder.conversationId!;
    _complete(voice, 'same-id', 'Second call');
    await recorder.stop();
    blockedWrite.complete();
    await recorder.waitForWrites();
    expect((await store.listMessages(first)).single.text, 'First call');
    expect((await store.listMessages(second)).single.text, 'Second call');
  });

  test('detaches on Stop and drains queued events on dispose', () async {
    await recorder.start();
    final first = recorder.conversationId!;
    _complete(voice, 'one', 'Before Stop');
    await recorder.stop();
    _complete(voice, 'ignored', 'After Stop');
    await recorder.waitForWrites();
    expect((await store.listMessages(first)).map((entry) => entry.id), ['one']);

    await recorder.start();
    final second = recorder.conversationId!;
    _complete(voice, 'two', 'Before dispose');
    recorder.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    _complete(voice, 'ignored', 'After dispose');
    await recorder.waitForWrites();
    expect(
        (await store.listMessages(second)).map((entry) => entry.id), ['two']);
  });
}

void _complete(VoiceSessionController voice, String id, String text) {
  voice.session.transcript.complete(
    itemId: id,
    speaker: TranscriptSpeaker.assistant,
    text: text,
  );
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue);
}

class _ControlledHistory implements HistoryRepository {
  _ControlledHistory(this.delegate);

  final HistoryRepository delegate;
  bool failCreate = false;
  bool failSave = false;
  Future<void>? firstSave;

  @override
  Future<void> createConversation(ConversationRecord conversation) async {
    if (failCreate) throw const HistoryException('Database unavailable');
    await delegate.createConversation(conversation);
  }

  @override
  Future<void> saveMessage(String id, TranscriptEntry entry) async {
    final pending = firstSave;
    firstSave = null;
    await pending;
    if (failSave) throw const HistoryException('Database unavailable');
    await delegate.saveMessage(id, entry);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
