import 'package:firebase_auth/firebase_auth.dart';

class FirebaseAuthService {
  FirebaseAuthService({FirebaseAuth? auth})
      : _auth = auth ?? FirebaseAuth.instance;
  final FirebaseAuth _auth;

  Stream<User?> get authStateChanges => _auth.authStateChanges();
  User? get currentUser => _auth.currentUser;
  Future<String?> getIdToken() async => _auth.currentUser?.getIdToken();

  Future<UserCredential> register(
      String email, String password, String name) async {
    final result = await _auth.createUserWithEmailAndPassword(
        email: email.trim(), password: password);
    await result.user?.updateDisplayName(name.trim());
    await result.user?.reload();
    return result;
  }

  Future<UserCredential> signIn(String email, String password) =>
      _auth.signInWithEmailAndPassword(email: email.trim(), password: password);
  Future<void> signOut() => _auth.signOut();
  Future<void> sendPasswordReset(String email) =>
      _auth.sendPasswordResetEmail(email: email.trim());
}
