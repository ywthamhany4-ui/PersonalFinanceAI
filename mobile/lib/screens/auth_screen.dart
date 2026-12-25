import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  bool _register = false;
  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final auth = context.read<AuthProvider>();
    if (_register) {
      await auth.register(_email.text, _password.text, _name.text);
    } else {
      await auth.signIn(_email.text, _password.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    return Scaffold(
        body: SafeArea(
            child: Center(
                child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: Form(
                            key: _form,
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const Icon(Icons.account_balance_wallet,
                                      size: 64, color: Color(0xFF142B4A)),
                                  const SizedBox(height: 16),
                                  Text(
                                      _register
                                          ? 'إنشاء حساب'
                                          : 'مرحباً بعودتك',
                                      textAlign: TextAlign.center,
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineSmall
                                          ?.copyWith(
                                              fontWeight: FontWeight.bold)),
                                  const SizedBox(height: 8),
                                  const Text('سجّل دخولك لإدارة مصروفاتك بأمان',
                                      textAlign: TextAlign.center),
                                  const SizedBox(height: 28),
                                  if (_register)
                                    TextFormField(
                                        controller: _name,
                                        decoration: const InputDecoration(
                                            labelText: 'الاسم'),
                                        validator: (v) =>
                                            (v == null || v.trim().isEmpty)
                                                ? 'أدخل اسمك'
                                                : null),
                                  if (_register) const SizedBox(height: 12),
                                  TextFormField(
                                      controller: _email,
                                      keyboardType: TextInputType.emailAddress,
                                      decoration: const InputDecoration(
                                          labelText: 'البريد الإلكتروني',
                                          prefixIcon:
                                              Icon(Icons.email_outlined)),
                                      validator: (v) =>
                                          (v == null || !v.contains('@'))
                                              ? 'أدخل بريداً إلكترونياً صالحاً'
                                              : null),
                                  const SizedBox(height: 12),
                                  TextFormField(
                                      controller: _password,
                                      obscureText: true,
                                      decoration: const InputDecoration(
                                          labelText: 'كلمة المرور',
                                          prefixIcon: Icon(Icons.lock_outline)),
                                      validator: (v) => (v == null ||
                                              v.length < 6)
                                          ? 'كلمة المرور يجب أن تكون ٦ أحرف على الأقل'
                                          : null),
                                  if (auth.error != null)
                                    Padding(
                                        padding: const EdgeInsets.only(top: 12),
                                        child: Text(auth.error!,
                                            style: TextStyle(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .error))),
                                  const SizedBox(height: 20),
                                  FilledButton(
                                      onPressed:
                                          auth.isLoading ? null : _submit,
                                      child: auth.isLoading
                                          ? const SizedBox(
                                              height: 20,
                                              width: 20,
                                              child: CircularProgressIndicator(
                                                  strokeWidth: 2))
                                          : Text(_register
                                              ? 'إنشاء الحساب'
                                              : 'تسجيل الدخول')),
                                  if (!_register)
                                    TextButton(
                                        onPressed: auth.isLoading
                                            ? null
                                            : () async {
                                                if (_email.text
                                                    .trim()
                                                    .isEmpty) {
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(const SnackBar(
                                                          content: Text(
                                                              'أدخل بريدك الإلكتروني أولاً')));
                                                  return;
                                                }
                                                await auth
                                                    .resetPassword(_email.text);
                                                if (context.mounted &&
                                                    auth.error == null) {
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(const SnackBar(
                                                          content: Text(
                                                              'تم إرسال رابط إعادة تعيين كلمة المرور')));
                                                }
                                              },
                                        child: const Text('نسيت كلمة المرور؟')),
                                  TextButton(
                                      onPressed: () => setState(() {
                                            _register = !_register;
                                          }),
                                      child: Text(_register
                                          ? 'لديك حساب؟ تسجيل الدخول'
                                          : 'ليس لديك حساب؟ إنشاء حساب'))
                                ])))))));
  }
}
