import 'package:firebase_auth/firebase_auth.dart';
import 'firebase_auth_service.dart';

class AuthRepository {
  AuthRepository({FirebaseAuthService? service})
      : _service = service ?? FirebaseAuthService();
  final FirebaseAuthService _service;

  Stream<User?> get authStateChanges => _service.authStateChanges;
  User? get currentUser => _service.currentUser;
  Future<String?> getIdToken() => _service.getIdToken();
  Future<void> register(String email, String password, String name) async {
    await _service.register(email, password, name);
  }

  Future<void> signIn(String email, String password) async {
    await _service.signIn(email, password);
  }

  Future<void> signOut() => _service.signOut();
  Future<void> sendPasswordReset(String email) =>
      _service.sendPasswordReset(email);
}
