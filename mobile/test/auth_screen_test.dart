import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:personal_finance_ai/core/auth/auth_repository.dart';
import 'package:personal_finance_ai/providers/auth_provider.dart';
import 'package:personal_finance_ai/screens/auth_screen.dart';

class FakeAuthRepository implements AuthRepository {
  final _stream = StreamController<User?>.broadcast();
  @override
  User? get currentUser => null;
  @override
  Stream<User?> get authStateChanges => _stream.stream;
  @override
  Future<String?> getIdToken() async => null;
  @override
  Future<void> register(String email, String password, String name) async {}
  @override
  Future<void> sendPasswordReset(String email) async {}
  @override
  Future<void> signIn(String email, String password) async {}
  @override
  Future<void> signOut() async {}
}

void main() {
  test('resolved Firebase restoration does not leave the auth gate waiting',
      () {
    final provider =
        AuthProvider(FakeAuthRepository(), initialStateResolved: true);
    expect(provider.isRestoring, isFalse);
    provider.dispose();
  });

  testWidgets('shows Arabic sign in and registration controls', (tester) async {
    final provider = AuthProvider(FakeAuthRepository());
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: provider, child: const MaterialApp(home: AuthScreen())));
    expect(find.text('تسجيل الدخول'), findsOneWidget);
    await tester.tap(find.text('ليس لديك حساب؟ إنشاء حساب'));
    await tester.pumpAndSettle();
    expect(find.text('إنشاء الحساب'), findsOneWidget);
    expect(find.text('الاسم'), findsOneWidget);
    provider.dispose();
  });
}
