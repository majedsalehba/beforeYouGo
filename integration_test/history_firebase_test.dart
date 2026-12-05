import 'package:beforeyougo_voice/history/beforeyougo_history.dart';
import 'package:beforeyougo_voice/voice/beforeyougo_voice.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('persists history, enforces ownership and cleans up messages', (
    tester,
  ) async {
    // Native Firestore initializes its platform delegate through the default
    // app, even though each test account uses its own named app.
    await Firebase.initializeApp(
      name: '[DEFAULT]',
      demoProjectId: _emulatorProjectId,
    );
    final owner = await _emulatorClient('owner');
    final other = await _emulatorClient('other');
    addTearDown(owner.app.delete);
    addTearDown(other.app.delete);
    final repository = owner.repository;
    final ownerUid = owner.identity.uid!;
    final conversations =
        owner.db.collection('users').doc(ownerUid).collection('conversations');
    final messages = conversations.doc('call').collection('messages');

    await repository.createConversation(call('call'));
    await repository.createConversation(call('recent', seconds: 5));
    expect(
      (await repository.listConversations()).map((record) => record.id),
      ['recent', 'call'],
    );
    final original = message('transport/item');
    final user = message('user/item',
        speaker: TranscriptSpeaker.user,
        text: 'What should I bring?',
        created: 0);
    final corrected =
        message('transport/item', updated: 8, text: 'Pack more water');
    await repository.saveMessage('call', user);
    await repository.saveMessage('call', original);
    await repository.saveMessage('call', original);
    await repository.saveMessage('call', corrected);
    await repository.saveMessage('call', original);
    await repository.saveMessage('call', message('partial', isFinal: false));
    await repository.saveMessage('call', message('failed', failed: true));
    await repository.saveMessage('recent', original);
    expect((await repository.listMessages('recent')).single, original);
    expect(
      (await repository.listConversations()).map((record) => record.id),
      ['call', 'recent'],
    );
    expect(await repository.listMessages('call'), [user, corrected]);
    expect((await messages.get()).docs.length, 2);

    final saved = await repository.saveChecklist(
      checklistFixture(),
      conversationId: 'call',
    );
    await Future.wait([
      repository.setItemPacked(saved.id, 'water', true),
      repository.setItemPacked(saved.id, 'map', true),
    ]);
    await repository.saveChecklist(
      checklistFixture(revised: true),
      checklistId: saved.id,
    );
    final reopened = owner.repository;
    expect((await reopened.getChecklist(saved.id)).packedCount, 2);
    expect((await reopened.listChecklists()).single.conversationId, 'call');
    expect(await reopened.listMessages('call'), [user, corrected]);

    final outsiderCall = other.db.doc('users/$ownerUid/conversations/call');
    final outsiderChecklist =
        other.db.doc('users/$ownerUid/checklists/${saved.id}');
    final denied = throwsA(
      isA<FirebaseException>()
          .having((error) => error.code, 'code', 'permission-denied'),
    );
    const server = GetOptions(source: Source.server);
    expect(await other.repository.listConversations(), isEmpty);
    expect(await other.repository.listChecklists(), isEmpty);
    await expectLater(outsiderCall.get(server), denied);
    await expectLater(outsiderCall.delete(), denied);
    await expectLater(outsiderCall.collection('messages').get(server), denied);
    await expectLater(outsiderChecklist.get(server), denied);
    await expectLater(outsiderChecklist.update({'items': <Object>[]}), denied);

    final parent = conversations.doc('call');
    final directMessage = corrected.toJson()..['id'] = 'late';
    await expectLater(parent.delete(), denied);
    await expectLater(
      messages.doc('partial').set({...directMessage, 'isFinal': false}),
      denied,
    );
    await parent.update({'deleting': true});
    await expectLater(messages.doc('late').set(directMessage), denied);
    await repository.deleteConversation('call');
    await repository.deleteConversation('call');
    expect((await parent.get(server)).exists, isFalse);
    expect((await messages.get(server)).docs, isEmpty);
    expect((await repository.getChecklist(saved.id)).packedCount, 2);
    await repository.deleteConversation('recent');
    await repository.deleteChecklist(saved.id);
    expect(await repository.listChecklists(), isEmpty);

    await owner.identity.auth.signOut();
    await expectLater(
        repository.listConversations(), throwsA(isA<HistoryException>()));
    await expectLater(parent.get(server), denied);
  });
}

const _emulatorProjectId = 'demo-beforeyougo';

Future<_EmulatorClient> _emulatorClient(String role) async {
  final app = await Firebase.initializeApp(
    name: '$role-${DateTime.now().microsecondsSinceEpoch}',
    demoProjectId: _emulatorProjectId,
  );
  const override = String.fromEnvironment('BEFOREYOUGO_EMULATOR_HOST');
  final host = override.isNotEmpty
      ? override
      : !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? '10.0.2.2'
          : '127.0.0.1';
  final auth = FirebaseAuth.instanceFor(app: app);
  await auth.useAuthEmulator(host, 9099);
  final db = FirebaseFirestore.instanceFor(app: app);
  db.useFirestoreEmulator(host, 8080);
  final identity = FirebaseHistoryIdentity(auth);
  await identity.ensureDemoSignIn();
  return _EmulatorClient(app, identity, db);
}

class _EmulatorClient {
  _EmulatorClient(this.app, this.identity, this.db);

  final FirebaseApp app;
  final FirebaseHistoryIdentity identity;
  final FirebaseFirestore db;

  FirestoreHistoryRepository get repository => FirestoreHistoryRepository(
        firestore: db,
        identity: identity,
      );
}

final _start = DateTime.utc(2026, 12, 5);

ConversationRecord call(String id, {int seconds = 0}) {
  final start = _start.add(Duration(seconds: seconds));
  return ConversationRecord(id: id, createdAt: start, updatedAt: start);
}

TranscriptEntry message(
  String id, {
  TranscriptSpeaker speaker = TranscriptSpeaker.assistant,
  String text = 'Pack a water bottle',
  int created = 1,
  int updated = 1,
  bool isFinal = true,
  bool failed = false,
}) =>
    TranscriptEntry(
      id: id,
      speaker: speaker,
      text: text,
      createdAt: _start.add(Duration(seconds: created)),
      updatedAt: _start.add(Duration(seconds: updated)),
      isFinal: isFinal,
      failed: failed,
    );

GeneratedChecklist checklistFixture({bool revised = false}) =>
    GeneratedChecklist(
      journey: const Journey(destination: 'Pulau Ubin'),
      items: [
        const PackingItem(
            itemId: 'water', item: 'Water bottle', required: true),
        const PackingItem(itemId: 'map', item: 'Trail map'),
        if (revised) const PackingItem(itemId: 'torch', item: 'Torch'),
      ],
    );
