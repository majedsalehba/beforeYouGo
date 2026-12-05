# BeforeYouGo history and saved checklists

Import `package:beforeyougo_voice/history/beforeyougo_history.dart` for
conversation recording, saved checklists, and packing progress. The standalone
voice demo can use a memory store, the Firebase Local Emulator Suite, or a
configured native Firebase app.

## Module API

| Area | Public interface |
| --- | --- |
| Models | `ConversationRecord`, `Journey`, `PackingItem`, `GeneratedChecklist`, `SavedChecklist` |
| Repository | `createConversation`, `saveMessage`, `listConversations`, `listMessages`, `deleteConversation`, `saveChecklist`, `listChecklists`, `getChecklist`, `setItemPacked`, `deleteChecklist` |
| Storage backends | `FirestoreHistoryRepository` and `MemoryHistoryStore.forUser` |
| Identity | `HistoryIdentity.uid`, `FirebaseHistoryIdentity` and its optional `ensureDemoSignIn()` |
| Voice recording | `VoiceHistoryRecorder.start()`, `stop()`, `toggle()`, `conversationId`, `writeError`, `isSaving`, `retryFailedWrites()`, `waitForWrites()`, `dispose()` |
| Screens | `ConversationHistoryScreen`, `ConversationDetailsScreen`, `SavedChecklistsScreen`, `ChecklistDetailsScreen` |

The recorder subscribes to the public `VoiceSessionController.finalizedTurns`
before each call starts. It captures the call ID with that subscription and
keeps database operations separate from the call. Failed writes stay queued
for retry. Both user and assistant turns are recorded once finalized. Partial,
failed, and empty turns are skipped. Successful calls get a record even when
nobody speaks. Each message revision updates the document for its transport
item ID when the new `updatedAt` is later.

## Firestore schema

| Path | Fields |
| --- | --- |
| `users/{uid}` | UID namespace. A parent profile is optional and can use the team's own schema and rules. |
| `users/{uid}/conversations/{conversationId}` | Timestamp fields `createdAt` and `updatedAt`, short `preview`, and boolean `deleting`. |
| `users/{uid}/conversations/{conversationId}/messages/{messageId}` | `TranscriptEntry.toJson()` fields `id`, `speaker`, `text`, `isFinal`, `failed`, `createdAt`, and `updatedAt`. Dates use UTC ISO 8601. The document ID is `m_` followed by the Base64URL-encoded transcript ID. |
| `users/{uid}/checklists/{checklistId}` | Timestamp fields `createdAt` and `updatedAt`, optional `conversationId`, `journey` with `destination`, `purpose`, and `duration`, and up to 100 `items` with `itemId`, `item`, `category`, `reason`, `packed`, and `required`. |

Lists use Firestore's `updatedAt` index for newest-first order. Conversation
details decode the existing transcript JSON using `TranscriptEntry.fromJson()`
and sort by `createdAt` with a message ID tiebreaker. Checklist transactions
preserve packing progress during regeneration and concurrent item edits.

Conversation deletion marks the parent as deleting, which blocks new messages
through the rules. The repository deletes message documents in batches of 400
and removes the parent after a server query confirms the collection is empty.
An interrupted cleanup leaves a row with a retry action. A linked checklist
remains saved and retains its source ID as a historical reference.
Deleting a checklist removes its document and packing state independently.

## Configure the BeforeYouGo cloud project

The team uses Firebase project `beforeyougo-9f01a` on the Spark plan. The
Android application ID `com.example.beforeyougo_voice` is registered as
Firebase app `1:969817680784:android:dd90009a46dca47b4aa115`.
The default Firestore database was created in production mode. The demo
signs in anonymously. The Google provider is enabled in Firebase Console for
future integration.

From the repository root, run these PowerShell commands. Complete the Google
sign-in in the browser using an account with access to the existing project.
FlutterFire reuses the existing Android registration for this application ID
or registers it in the same project if it is missing.

```powershell
npm.cmd install --global firebase-tools
dart pub global activate flutterfire_cli
$env:Path = "$(npm.cmd prefix --global);$env:Path"
firebase.cmd login
dart pub global run flutterfire_cli:flutterfire configure --project=beforeyougo-9f01a --platforms=android --android-package-name=com.example.beforeyougo_voice --android-out=android/app/google-services.json --out=lib/firebase_options.dart --yes
```

FlutterFire generates `android/app/google-services.json` and
`lib/firebase_options.dart`. Both are ignored by Git. Gradle reads the Android
JSON when present, and the demo initializes Firebase from the resulting
Android resources when cloud mode is selected. The Android runner removes
Firebase's eager initialization provider so the same checkout can select the
local Firebase project when running in emulator mode.

Share `firebase.json`, `firestore.rules`, and `firestore.indexes.json` through
Git. `firebase.json` contains project and app IDs and the file locations for
the generated configuration. Each developer with Firebase project access
regenerates the client files with the command above. Keep service-account
JSON, signing keys, APKs, and SDK-generated build outputs out of Git.

### Deploy rules and indexes with project approval

Review the project's active Cloud Firestore rules and indexes before deploying.
Preserve any unrelated rules, composite indexes, and field exemptions when
merging changes into the team configuration. Run this command after project
approval.

```powershell
firebase.cmd deploy --only firestore:rules,firestore:indexes --project beforeyougo-9f01a
```

### Use Firebase from the team app

In the team's app, initialize Firebase and open a repository inside its
signed-in account scope. The generated Dart options are available for explicit
initialization.

```dart
WidgetsFlutterBinding.ensureInitialized();
final app = await Firebase.initializeApp(
  options: DefaultFirebaseOptions.currentPlatform,
);
final auth = FirebaseAuth.instanceFor(app: app);
final identity = FirebaseHistoryIdentity(auth);
// Run inside the sign-in flow, after a user is available.
await auth.authStateChanges().firstWhere((user) => user != null);
// For anonymous demo sign-in, use await identity.ensureDemoSignIn().
final history = FirestoreHistoryRepository(
  firestore: FirebaseFirestore.instanceFor(app: app),
  identity: identity,
);
```

Rules compare the Firebase Auth UID to the document path and reject signed-out
requests and requests to another user's path. A custom auth system can exchange
a server-issued custom token for a Firebase user. Close the old account's routes
and stop its recorder before signing out or switching accounts. Open a new
recorder and repository for the new account. Firebase Auth restores anonymous
sessions on ordinary restarts. Users may lose access after clearing app data
or uninstalling unless their anonymous account is linked to a sign-in provider.
See [FlutterFire setup](https://firebase.google.com/docs/flutter/setup) and
[Firebase Auth for Flutter](https://firebase.google.com/docs/auth/flutter/start).

## Connect the team components

### Kassem's voice controller

```dart
final voice = VoiceSessionController.forApp();
final recorder = VoiceHistoryRecorder(voice: voice, repository: history);

// In the widget tree.
VoiceStartButton(controller: voice, onToggle: recorder.toggle);
```

Create the recorder before enabling Start. If the voice button is already
mounted during sign-in, pass `enabled: false` until the repository is ready.
Custom buttons can call `recorder.start()` and `recorder.stop()` directly.
Keep the existing mute controls and `VoiceAudioOutput`. Show
`recorder.writeError?.message` with a retry action using
`ListenableBuilder` and `recorder.retryFailedWrites()`. On a deliberate
screen or account shutdown, await `recorder.stop()`, then `waitForWrites()`.
Check for failures and dispose the recorder before the voice controller.
Stop waits for any pending voice startup to settle before closing the call.
The voice widget exposes optional `onToggle` and `enabled` properties for
the integration.

### Faisal's structured checklist generator

Map the final payload to the typed input at this boundary. Capture the
original call's ID when requesting the checklist. Use a stable ID for the
checklist and one stable ID per item to carry packing progress across revisions.

```dart
final sourceId = recorder.conversationId; // Capture when requesting a checklist.
// In the structured generator callback.
final draft = GeneratedChecklist(
  journey: Journey(
    destination: payload.destination,
    purpose: payload.purpose,
    duration: payload.duration,
  ),
  items: payload.items.map((item) => PackingItem(
    itemId: item.id,
    item: item.name,
    category: item.category,
    reason: item.reason,
    required: item.required,
  )),
);
await recorder.waitForWrites();
final saved = await history.saveChecklist(
  draft,
  conversationId: sourceId,
  checklistId: stableGeneratorResultId,
);
```

If the caller omits the checklist ID, use the returned `saved.id` for future
revisions. Checklists generated outside a call can omit `conversationId`.
The voice module exposes raw tool calls. Faisal's component is responsible for
producing the structured payload. The demo menu provides a labelled example
checklist for exercising this handoff.

### Muath's navigation

```dart
Navigator.of(context).push(MaterialPageRoute<void>(
  builder: (_) => ConversationHistoryScreen(
    repository: history,
    activeConversationId: voice.connectionState.canStart
        ? null
        : recorder.conversationId,
  ),
));

Navigator.of(context).push(MaterialPageRoute<void>(
  builder: (_) => SavedChecklistsScreen(repository: history),
));
```

The lists open their own detail routes and inherit the app theme. Supplying
the active call ID disables deletion for that call from the history list.

### Majed's integration and APK

Merge `lib/history/`, the three Firebase dependencies from `pubspec.yaml`,
the rules and exemptions, and the tests into the team app alongside
`lib/voice/`. Adjust package imports if the team app uses a different package
name. The temporary navigation, fixture, and emulator switches live in
`lib/demo/`. The root `android/` runner can build the standalone demo. If the
team already has an Android shell, carry over the Firebase setup and Android
permissions into that shell. Set `minSdk` to at least 24 and use the team
shell's application ID when generating its Firebase client configuration.
See [Platform setup](PLATFORM_SETUP.md#android) for voice permissions. Use a
debug-only cleartext allowance if needed for local HTTP emulators. The demo
runner signs release builds with the debug key. Configure team signing before
distributing a release APK.

## Run from the repository root

```powershell
flutter pub get
flutter analyze
flutter test
```

The repository includes the Android runner. It uses Android compile SDK 37,
min SDK 24, and Flutter's NDK version. On Flutter 3.50.2, install NDK
`28.2.13676358` if Android Studio does not already have it. Use
`flutter devices` to find the emulator ID if it differs from `emulator-5554`.
If Flutter starts the app and keeps waiting for the debug connection on
Windows, retry the launch with `--no-adb-log-filtering`.

### Memory demo

```powershell
flutter run -d emulator-5554 --dart-define=BEFOREYOUGO_HISTORY=memory
```

This is also the default for `flutter run -d emulator-5554`. The memory
store empties when the app process closes.

### Local Firebase emulators

Start the Firebase emulators in one PowerShell window and run the app from
the same repository root in another. Use a Firebase CLI-compatible JDK such
as Android Studio's bundled JDK.

```powershell
firebase.cmd emulators:start --only auth,firestore --project demo-beforeyougo
```

```powershell
flutter run -d emulator-5554 --dart-define=BEFOREYOUGO_HISTORY=emulator
flutter test integration_test/history_firebase_test.dart -d emulator-5554
```

To use a generated web shell, start matching ChromeDriver on port 4444 and run
`flutter drive -d chrome --driver=integration_test/driver.dart --target=integration_test/history_firebase_test.dart`.
Android defaults to `10.0.2.2` and web defaults to localhost. Override the host
with `--dart-define=BEFOREYOUGO_EMULATOR_HOST=...`. Add
`--export-on-exit=build/firebase-data` to preserve emulator data when the server
stops and use `--import=build/firebase-data` on its next start. See
[Firebase Emulator Suite configuration](https://firebase.google.com/docs/emulator-suite/install_and_configure).

### BeforeYouGo cloud Firestore

Run cloud mode after configuration and rules deployment.

```powershell
flutter run -d emulator-5554 --dart-define=BEFOREYOUGO_HISTORY=firebase
flutter build apk --debug --dart-define=BEFOREYOUGO_HISTORY=firebase
```

Start a scripted call and open **Conversation history** from the bookmark
menu. Choose **Save example checklist**, mark one item packed, force-stop the
app, then reopen it. To check the cloud copy, open [Firestore Data in the
BeforeYouGo console](https://console.firebase.google.com/project/beforeyougo-9f01a/firestore/databases/-default-/data)
and inspect the anonymous user's conversation, messages, and checklist.

## Current limits

- Firestore reads and transactions require a connection. Successful writes
  survive app restarts. Failed writes can be retried during the current process.
- Lists have no pagination. The repository loads one conversation's full
  transcript on its details screen.
- Use the repository to delete conversations. A direct delete of a parent
  document in Firestore leaves subcollections in place.
- Removing an item in one revision discards its packing state if it is added
  back later. Upstream message updates need a later `updatedAt` to win.
- Faisal's production structured payload and the team's Google sign-in UI
  remain separate integration work.
