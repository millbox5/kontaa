import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureStorage {
  // `resetOnError` clears entries this device can no longer decrypt (a wiped
  // or broken keystore, or values restored onto another phone). Without it
  // those phones fail every licence and session read instead of simply
  // starting over.
  static final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
  );

  /// Store a value securely
  Future<void> write({required String key, required String value}) async {
    await _storage.write(key: key, value: value);
  }

  /// Read a value securely
  Future<String?> read({required String key}) async {
    return await _storage.read(key: key);
  }

  /// Remove a value securely
  Future<void> delete({required String key}) async {
    await _storage.delete(key: key);
  }

  /// Clear all secure storage
  Future<void> clear() async {
    await _storage.deleteAll();
  }

  /// Check if a key exists
  Future<bool> exists({required String key}) async {
    final value = await read(key: key);
    return value != null;
  }
}
