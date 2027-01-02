import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Online session tokens, kept in the platform credential vault (Windows
/// Credential Manager, Android Keystore, iOS Keychain) and never in the
/// SQLite database or plain preferences.
///
/// Values are loaded once at startup, before Riverpod restores the session,
/// so reads are synchronous. Writes go to the vault in order in the
/// background. In the browser there is no vault: tokens live in this
/// instance only, for the lifetime of the tab.
class SessionSecrets {
  SessionSecrets([this._storage]);

  static const _prefix = 'sa_hub_session:';

  /// Sign-ins ended here without internet, one a line, until they're ended
  /// online too.
  static const endedKey = 'ended_sign_ins';

  final FlutterSecureStorage? _storage;
  final _values = <String, String>{};
  Future<void> _writes = Future.value();

  static Future<SessionSecrets> load() async {
    final storage = kIsWeb ? null : const FlutterSecureStorage();
    final secrets = SessionSecrets(storage);
    if (storage != null) {
      try {
        final saved = await storage.readAll();
        for (final entry in saved.entries) {
          if (entry.key.startsWith(_prefix)) {
            secrets._values[entry.key] = entry.value;
          }
        }
      } catch (e) {
        // A credential-vault failure means a fresh sign-in, never a
        // fallback to plaintext storage.
        debugPrint('SessionSecrets: vault unavailable (${e.runtimeType})');
      }
    }
    return secrets;
  }

  String? get(String key) => _values['$_prefix$key'];

  /// Where this device's own key is kept: see [deviceKey].
  static const deviceKeyName = 'device_key';

  /// This device's own key, made the first time it's asked for. It goes
  /// with every question to the online database, so a sign-in copied from
  /// here doesn't work anywhere else (docs/safer-sign-in.md).
  String get deviceKey {
    final kept = get(deviceKeyName);
    if (kept != null && kept.length == 64) return kept;
    final dice = Random.secure();
    final made = [
      for (var i = 0; i < 32; i++)
        dice.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    set(deviceKeyName, made);
    return made;
  }

  /// Where [key] is kept in secure storage (the phone's background check
  /// reads the signed-in account from there).
  static String storageKey(String key) => '$_prefix$key';

  void set(String key, String? value) {
    final storageKey = '$_prefix$key';
    if (value == null) {
      _values.remove(storageKey);
    } else {
      _values[storageKey] = value;
    }
    final storage = _storage;
    if (storage == null) return;
    _writes = _writes
        .then((_) async {
          if (value == null) {
            await storage.delete(key: storageKey);
          } else {
            await storage.write(key: storageKey, value: value);
          }
        })
        .catchError((Object e) {
          // Never fall back to a plaintext store when the vault is unavailable.
          debugPrint('SessionSecrets: vault write failed (${e.runtimeType})');
        });
  }

  /// Profile tokens older versions kept in plain preferences. Startup
  /// deletes them rather than moving them into the vault: they may already
  /// have been copied (backups, synced folders), so the profile signs in
  /// once more and gets a token that never touched plaintext storage.
  static Future<void> removeLegacyProfileTokens(SharedPreferences prefs) async {
    for (final key in legacyProfileKeys) {
      // Each removal writes the settings file again (Windows).
      if (prefs.containsKey(key)) await prefs.remove(key);
    }
  }

  /// Where versions before 1.9.12 kept profile tokens.
  static const legacyProfileKeys = [
    'cloud_admin_token',
    'cloud_team_token',
    'cloud_director_token',
    'cloud_viewer_token',
  ];
}
