import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class OfflineDatabaseKeyStore {
  Future<String?> read();
  Future<void> write(String value);
}

class KeystoreOfflineDatabaseKeyStore implements OfflineDatabaseKeyStore {
  KeystoreOfflineDatabaseKeyStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _name = 'personal_finance_sqlcipher_key_v1';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: _name);

  @override
  Future<void> write(String value) => _storage.write(key: _name, value: value);
}

String createDatabaseKey() {
  final random = Random.secure();
  return List<int>.generate(32, (_) => random.nextInt(256))
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
}
