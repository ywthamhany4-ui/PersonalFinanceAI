import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../core/auth/auth_repository.dart';

class AuthProvider extends ChangeNotifier {
  AuthProvider(this.repository,
      {User? initialUser, bool initialStateResolved = false})
      : currentUser = initialUser,
        isRestoring = !initialStateResolved {
    _subscription = repository.authStateChanges.listen(
      (user) {
        currentUser = user;
        isRestoring = false;
        error = null;
        notifyListeners();
      },
      onError: (_) {
        isRestoring = false;
        error = 'تعذر استعادة جلسة الدخول.';
        notifyListeners();
      },
    );
  }
  final AuthRepository repository;
  StreamSubscription<User?>? _subscription;
  User? currentUser;
  bool isRestoring = true;
  bool isLoading = false;
  String? error;
  Future<void> _run(Future<void> Function() action) async {
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      await action();
    } on FirebaseAuthException catch (e) {
      error = _message(e.code);
    } catch (_) {
      error = 'تعذر إتمام العملية. حاول مرة أخرى.';
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> register(String email, String password, String name) =>
      _run(() => repository.register(email, password, name));
  Future<void> signIn(String email, String password) =>
      _run(() => repository.signIn(email, password));
  Future<void> signOut() => _run(repository.signOut);
  Future<void> resetPassword(String email) =>
      _run(() => repository.sendPasswordReset(email));
  String _message(String code) => switch (code) {
        'weak-password' => 'كلمة المرور ضعيفة.',
        'email-already-in-use' => 'هذا البريد مسجل بالفعل.',
        'invalid-email' => 'البريد الإلكتروني غير صالح.',
        'user-not-found' ||
        'wrong-password' ||
        'invalid-credential' =>
          'بيانات الدخول غير صحيحة.',
        'too-many-requests' => 'محاولات كثيرة. حاول لاحقاً.',
        _ => 'تعذر إتمام العملية. تحقق من الاتصال وحاول مرة أخرى.'
      };
  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}
