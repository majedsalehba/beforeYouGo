import 'package:firebase_auth/firebase_auth.dart';

import '../repositories/history_repository.dart';

/// Reads the team's Firebase Auth user. Anonymous sign-in is optional.
class FirebaseHistoryIdentity implements HistoryIdentity {
  /// Uses the Auth instance that belongs to the same app as Firestore.
  const FirebaseHistoryIdentity(this.auth);

  /// Auth instance supplied by the app.
  final FirebaseAuth auth;

  @override
  String? get uid => auth.currentUser?.uid;

  /// Waits for a restored account before starting the anonymous demo sign-in.
  Future<void> ensureDemoSignIn() async {
    try {
      if (await auth.authStateChanges().first != null) return;
      final result = await auth.signInAnonymously();
      if (result.user == null) {
        throw const HistoryException('The demo could not sign in. Try again.');
      }
    } on FirebaseAuthException catch (error) {
      final message = error.code == 'operation-not-allowed'
          ? 'Enable anonymous sign-in for this Firebase demo.'
          : 'The demo could not sign in. Check your connection and try again.';
      throw HistoryException(message, cause: error);
    }
  }
}
