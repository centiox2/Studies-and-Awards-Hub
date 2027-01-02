import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// This device's database key: 32 random bytes (as 64 hex digits) kept in
/// the system's secure storage (on Windows, protected by DPAPI for this
/// Windows user; on Android, by a key in the Android Keystore). It never
/// leaves the device and is never put in a backup.
class DatabaseKeyStore {
  DatabaseKeyStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _name = 'sa_hub_database_key_v1';
  static final _valid = RegExp(r'^[0-9a-f]{64}$');

  String? _kept;
  Future<String?>? _asking;

  /// The saved key, or null when there is none. Asked of the system once:
  /// that takes a while on some phones, and the app opens only after it.
  Future<String?> read() async =>
      _kept ??= await (_asking ??= _ask().whenComplete(() => _asking = null));

  Future<String?> _ask() async {
    final saved = await _storage.read(key: _name);
    return saved != null && _valid.hasMatch(saved) ? saved : null;
  }

  /// A new random key, saved and read back before it's used (so a database
  /// is never encrypted with a key that wasn't kept).
  Future<String> create() async {
    final rng = Random.secure();
    final key = [
      for (var i = 0; i < 32; i++)
        rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    await save(key);
    return key;
  }

  /// Keeps [key] (a recovered one, say) as this device's key.
  Future<void> save(String key) async {
    if (!_valid.hasMatch(key)) throw ArgumentError('Not a database key.');
    await _storage.write(key: _name, value: key);
    if (await _storage.read(key: _name) != key) {
      throw StateError('The database key could not be kept in secure storage.');
    }
    _kept = key;
  }
}
