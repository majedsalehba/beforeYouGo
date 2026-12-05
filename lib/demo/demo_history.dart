import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../history/beforeyougo_history.dart';

/// Storage choices and fixture for the standalone voice harness.
class DemoHistory {
  /// Memory is the default. Use `emulator` or `firebase` to opt in.
  static const mode = String.fromEnvironment(
    'BEFOREYOUGO_HISTORY',
    defaultValue: 'memory',
  );

  static const _cloudProject = 'beforeyougo-9f01a';
  static const _emulatorProject = 'demo-beforeyougo';

  Future<({FirebaseHistoryIdentity identity, FirebaseFirestore firestore})>?
      _configured;

  /// Opens the configured repository and signs in for the Firebase demo.
  Future<HistoryRepository> open() async {
    if (mode == 'memory') return MemoryHistoryStore().forUser('local-demo');
    if (mode != 'emulator' && mode != 'firebase') {
      throw const HistoryException(
          'Choose memory, emulator or firebase for history.');
    }
    final ({
      FirebaseHistoryIdentity identity,
      FirebaseFirestore firestore
    }) services;
    try {
      services = await (_configured ??= _connect());
    } on Object {
      _configured = null;
      rethrow;
    }
    await services.identity.ensureDemoSignIn();
    return FirestoreHistoryRepository(
      firestore: services.firestore,
      identity: services.identity,
    );
  }

  Future<({FirebaseHistoryIdentity identity, FirebaseFirestore firestore})>
      _connect() async {
    final emulator = mode == 'emulator';
    final project = emulator ? _emulatorProject : _cloudProject;
    // The native Firestore plugin resolves a default app when its delegate
    // first loads, even when the Firestore instance is for a named app.
    final app = emulator
        ? await Firebase.initializeApp(
            name: '[DEFAULT]',
            demoProjectId: project,
          )
        : await Firebase.initializeApp();
    if (app.options.projectId != project) {
      throw HistoryException('Configure Firebase for $project and try again.');
    }
    final auth = FirebaseAuth.instanceFor(app: app);
    final firestore = FirebaseFirestore.instanceFor(app: app);
    if (emulator) {
      const override = String.fromEnvironment('BEFOREYOUGO_EMULATOR_HOST');
      final host = override.isNotEmpty
          ? override
          : (!kIsWeb && defaultTargetPlatform == TargetPlatform.android
              ? '10.0.2.2'
              : '127.0.0.1');
      await auth.useAuthEmulator(host, 9099);
      firestore.useFirestoreEmulator(host, 8080);
    }
    return (identity: FirebaseHistoryIdentity(auth), firestore: firestore);
  }

  /// Explicitly labelled test input for the structured checklist handoff.
  static GeneratedChecklist exampleChecklist() => GeneratedChecklist(
        journey: const Journey(
          destination: 'Example · Pulau Ubin',
          purpose: 'Day hike',
          duration: '1 day',
        ),
        items: const [
          PackingItem(
            itemId: 'water',
            item: 'Water bottle',
            category: 'Hydration',
            reason: 'Refill before heading out on the trail.',
            required: true,
          ),
          PackingItem(
            itemId: 'rain-jacket',
            item: 'Rain jacket',
            category: 'Clothing',
            reason: 'Stay dry if a shower passes through.',
          ),
          PackingItem(
            itemId: 'offline-map',
            item: 'Offline trail map',
            category: 'Navigation',
            reason: 'Check the route when mobile reception drops.',
          ),
        ],
      );
}
