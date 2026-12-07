import '../services/session_secrets.dart';

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../database/database.dart';
import '../models/app_user.dart';
import '../models/user_role.dart';

/// The admin password that guards the workspace (data entry and editing).
/// Reports are open to anyone using the app without signing in.
///
/// This gates the app on a shared computer; it is not network security —
/// anyone with access to the database file can still read the client counts.
/// The password is never stored, only a salted PBKDF2-HMAC-SHA256 hash, in
/// the `app_accounts` row with role 'admin'.
class AuthRepository {
  AuthRepository(this._db, [SessionSecrets? secrets])
    : _secrets = secrets ?? (_memorySecrets[_db] ??= SessionSecrets());

  static final _memorySecrets = Expando<SessionSecrets>();
  final SessionSecrets _secrets;
  static const _accountTokenKey = 'account';

  String? profileToken(String key) => _secrets.get(key);
  void setProfileToken(String key, String? token) => _secrets.set(key, token);

  final AppDatabase _db;

  /// PBKDF2 rounds for new hashes. Each hash keeps its own count
  /// (`pbkdf2$ROUNDS$HASH`), so a change here never locks anyone out
  /// and older hashes are upgraded the next time the password is checked.
  static const int defaultIterations = 120000;

  /// Rounds hashes had before the count was stored with them.
  static const int legacyIterations = 20000;

  /// Tests only: fewer rounds so they run quickly. Never set in the app.
  @visibleForTesting
  static int? iterationsForTests;

  static int get _iterations => iterationsForTests ?? defaultIterations;

  /// Password hashes for sign-in are worked out in a background worker so
  /// the screen doesn't freeze. Tests turn this off (flutter_test_config):
  /// their simulated clock can't wait for a worker. Same hash either way.
  static bool hashOffScreen = true;

  static Future<R> _offScreen<A, R>(R Function(A) work, A args) =>
      hashOffScreen ? compute(work, args) : Future.value(work(args));

  static const int minPasswordLength = AppUser.minPasswordLength;

  bool get hasAdminPassword => _db.raw
      .select("SELECT 1 FROM app_accounts WHERE role = 'admin';")
      .isNotEmpty;

  /// Creates or replaces the admin password.
  void setAdminPassword(String password) {
    if (password.length < minPasswordLength) {
      throw ArgumentError(
        'Password must be at least $minPasswordLength characters.',
      );
    }
    _storeAdmin(password);
  }

  void _storeAdmin(String password) {
    final salt = _randomSalt();
    _db.raw.execute(
      'INSERT INTO app_accounts (role, password_hash, salt, updated_at) '
      "VALUES ('admin', ?, ?, ?) "
      'ON CONFLICT(role) DO UPDATE SET password_hash = excluded.password_hash, '
      'salt = excluded.salt, updated_at = excluded.updated_at;',
      [
        _hash(password, salt),
        base64Encode(salt),
        DateTime.now().toIso8601String(),
      ],
    );
  }

  bool verifyAdmin(String password) {
    final rows = _db.raw.select(
      "SELECT password_hash, salt FROM app_accounts WHERE role = 'admin';",
    );
    if (rows.isEmpty) return false;
    final salt = base64Decode(rows.first['salt']! as String);
    final expected = rows.first['password_hash']! as String;
    final ok = _check(password, salt, expected);
    // An older (shorter) password still opens; it just gets more rounds.
    if (ok && _needsUpgrade(expected)) _storeAdmin(password);
    return ok;
  }

  // ---- The other profiles (Admin team, Director, Team) -------------------

  /// Whether [role] needs a password. Unknown (never set here or seen
  /// online) counts as open.
  bool isLocked(UserRole role) => _db.raw.select(
    'SELECT 1 FROM profile_passwords WHERE role = ? AND locked = 1;',
    [role.serverName],
  ).isNotEmpty;

  /// Sets [role]'s password; empty leaves the profile open.
  void setProfilePassword(UserRole role, String password) {
    if (password.isEmpty) {
      _putProfile(role, locked: false);
      return;
    }
    if (password.length < minPasswordLength) {
      throw ArgumentError(
        'Password must be at least $minPasswordLength characters.',
      );
    }
    final salt = _randomSalt();
    _putProfile(
      role,
      locked: true,
      hash: _hash(password, salt),
      salt: base64Encode(salt),
    );
  }

  /// What the online database says: locked or open. Only the lock changes:
  /// any hash already stored here is kept (the same password), and so is
  /// "Keep me signed in".
  void markProfile(UserRole role, {required bool locked}) {
    if (isLocked(role) == locked) return;
    _db.raw.execute(
      'INSERT INTO profile_passwords (role, locked, updated_at) '
      'VALUES (?, ?, ?) '
      'ON CONFLICT(role) DO UPDATE SET locked = excluded.locked, '
      'updated_at = excluded.updated_at;',
      [role.serverName, locked ? 1 : 0, DateTime.now().toIso8601String()],
    );
  }

  /// Checks [password] for [role] on this device: true or false, or null
  /// when it can't be checked here (locked online, never opened here).
  bool? verifyProfile(UserRole role, String password) {
    final rows = _db.raw.select(
      'SELECT locked, password_hash, salt FROM profile_passwords '
      'WHERE role = ?;',
      [role.serverName],
    );
    if (rows.isEmpty || rows.first['locked'] != 1) return true;
    final hash = rows.first['password_hash'] as String?;
    final salt = rows.first['salt'] as String?;
    if (hash == null || salt == null) return null;
    return _check(password, base64Decode(salt), hash);
  }

  // ---- Keep me signed in on this device ----------------------------------

  /// The profile this device opens straight into, if someone chose "Keep
  /// me signed in" (the admin is never kept).
  UserRole? get rememberedProfile {
    final rows = _db.raw.select(
      'SELECT role FROM profile_passwords WHERE stay_signed_in = 1 LIMIT 1;',
    );
    if (rows.isEmpty) return null;
    final name = rows.first['role'];
    return UserRole.others.where((r) => r.serverName == name).firstOrNull;
  }

  /// Opens [role] straight away on this device from now on. [version]: the
  /// password's online version, if known.
  void rememberProfile(UserRole role, {String? version}) {
    forgetProfile();
    _db.raw.execute(
      'INSERT INTO profile_passwords (role, locked, updated_at, '
      'stay_signed_in, version) VALUES (?, 0, ?, 1, ?) '
      'ON CONFLICT(role) DO UPDATE SET stay_signed_in = 1, '
      'version = excluded.version;',
      [role.serverName, DateTime.now().toIso8601String(), version],
    );
  }

  /// Back to the profile screen at launch.
  void forgetProfile() =>
      _db.raw.execute('UPDATE profile_passwords SET stay_signed_in = 0;');

  /// The password version kept with "Keep me signed in" (null: unknown).
  String? rememberedVersion(UserRole role) {
    final rows = _db.raw.select(
      'SELECT version FROM profile_passwords WHERE role = ?;',
      [role.serverName],
    );
    return rows.isEmpty ? null : rows.first['version'] as String?;
  }

  void setRememberedVersion(UserRole role, String? version) => _db.raw.execute(
    'UPDATE profile_passwords SET version = ? WHERE role = ?;',
    [version, role.serverName],
  );

  void _putProfile(
    UserRole role, {
    required bool locked,
    String? hash,
    String? salt,
  }) {
    _db.raw.execute(
      'INSERT INTO profile_passwords (role, locked, password_hash, salt, '
      'updated_at) VALUES (?, ?, ?, ?, ?) '
      // A new password (or none) ends "Keep me signed in".
      'ON CONFLICT(role) DO UPDATE SET locked = excluded.locked, '
      'password_hash = excluded.password_hash, salt = excluded.salt, '
      'updated_at = excluded.updated_at, stay_signed_in = 0, version = NULL;',
      [
        role.serverName,
        locked ? 1 : 0,
        hash,
        salt,
        DateTime.now().toIso8601String(),
      ],
    );
  }

  // ---- Personal accounts on this device ------------------------------------

  /// The account kept signed in here ("Remember me"), with its online
  /// token; null when nobody is.
  ({AppUser user, String token})? get rememberedUser {
    final rows = _db.raw.select(
      'SELECT username, user_json FROM user_signins WHERE remembered = 1 LIMIT 1;',
    );
    if (rows.isEmpty) return null;
    try {
      final user = AppUser.fromJson(
        (jsonDecode(rows.first['user_json']! as String) as Map)
            .cast<String, Object?>(),
      );
      final value = _secrets.get(_accountTokenKey);
      final prefix = '${rows.first['username']}\n';
      return value != null && value.startsWith(prefix)
          ? (user: user, token: value.substring(prefix.length))
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Notes a successful sign-in on this device: the user's details and a
  /// hash of [password] (so they can sign in here without internet), and,
  /// with [remember], the online [token] to open straight in next time.
  /// Only one account is kept signed in at a time.
  void saveSignIn(
    AppUser user,
    String password, {
    required String? token,
    required bool remember,
    PreparedHash? prepared,
  }) {
    final salt = prepared?.salt ?? _randomSalt();
    _db.transaction(() {
      _db.raw.execute('UPDATE user_signins SET remembered = 0, token = NULL;');
      _db.raw.execute(
        'INSERT INTO user_signins (username, user_json, password_hash, salt, '
        'token, remembered, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(username) DO UPDATE SET user_json = excluded.user_json, '
        'password_hash = excluded.password_hash, salt = excluded.salt, '
        'token = excluded.token, remembered = excluded.remembered, '
        'updated_at = excluded.updated_at;',
        [
          user.username,
          jsonEncode(user.toJson()),
          prepared?.hash ?? _hash(password, salt),
          base64Encode(salt),
          null,
          remember && token != null ? 1 : 0,
          DateTime.now().toIso8601String(),
        ],
      );
    });
    _secrets.set(
      _accountTokenKey,
      remember && token != null ? '${user.username}\n$token' : null,
    );
  }

  /// The user's latest details (role, name…) from the online database.
  void updateUser(AppUser user) => _db.raw.execute(
    'UPDATE user_signins SET user_json = ? WHERE username = ?;',
    [jsonEncode(user.toJson()), user.username],
  );

  /// A new online token for the account kept signed in.
  void updateToken(String username, String token) {
    if (rememberedUser?.user.username == username) {
      _secrets.set(_accountTokenKey, '$username\n$token');
    }
  }

  /// Nobody is kept signed in here any more.
  void forgetSignIn() {
    _db.raw.execute('UPDATE user_signins SET remembered = 0, token = NULL;');
    _secrets.set(_accountTokenKey, null);
  }

  /// Removes the local password verifier and any session for this account.
  void forgetUser(String username) {
    final name = username.trim().toLowerCase();
    if (rememberedUser?.user.username == name) forgetSignIn();
    _db.raw.execute('DELETE FROM user_signins WHERE username = ?;', [name]);
  }

  /// The offline password check for a sign-in, worked out away from the
  /// screen (about a second of work that would otherwise freeze it): start
  /// it while the server checks the password, then pass it to [saveSignIn].
  static Future<PreparedHash> prepareHash(String password) {
    final salt = _randomSalt();
    final n = _iterations;
    return _offScreen(
      (args) => PreparedHash(
        args.$2,
        'pbkdf2\$${args.$3}\$${_pbkdf2(args.$1, args.$2, args.$3)}',
      ),
      (password, salt, n),
    );
  }

  /// [verifyOffline], with the slow password check away from the screen.
  Future<AppUser?> verifyOfflineAsync(String username, String password) async {
    final rows = _db.raw.select(
      'SELECT password_hash, salt FROM user_signins WHERE username = ?;',
      [username.trim().toLowerCase()],
    );
    if (rows.isEmpty) return null;
    final hash = rows.first['password_hash'] as String?;
    final salt = rows.first['salt'] as String?;
    if (hash == null || salt == null) return null;
    final ok = await _offScreen(
      (args) => _check(args.$1, base64Decode(args.$2), args.$3),
      (password, salt, hash),
    );
    if (!ok) return null;
    return verifyOffline(username, password, checked: true);
  }

  /// Without internet: the account, if [username] signed in on this device
  /// before with this [password]; null otherwise. [checked]: the password
  /// was already checked ([verifyOfflineAsync]).
  AppUser? verifyOffline(
    String username,
    String password, {
    bool checked = false,
  }) {
    final rows = _db.raw.select(
      'SELECT user_json, password_hash, salt FROM user_signins '
      'WHERE username = ?;',
      [username.trim().toLowerCase()],
    );
    if (rows.isEmpty) return null;
    final hash = rows.first['password_hash'] as String?;
    final salt = rows.first['salt'] as String?;
    if (hash == null || salt == null) return null;
    if (!checked && !_check(password, base64Decode(salt), hash)) return null;
    final user = AppUser.fromJson(
      (jsonDecode(rows.first['user_json']! as String) as Map)
          .cast<String, Object?>(),
    );
    if (_needsUpgrade(hash)) {
      final fresh = _randomSalt();
      _db.raw.execute(
        'UPDATE user_signins SET password_hash = ?, salt = ? WHERE username = ?;',
        [_hash(password, fresh), base64Encode(fresh), user.username],
      );
    }
    return user.active ? user : null;
  }

  /// Whether anyone has signed in on this device before (so the online
  /// accounts are set up).
  bool get hasSignedInBefore =>
      _db.raw.select('SELECT 1 FROM user_signins LIMIT 1;').isNotEmpty;

  /// Whether [username] has signed in on this device before.
  bool knowsUser(String username) => _db.raw.select(
    'SELECT 1 FROM user_signins WHERE username = ?;',
    [username.trim().toLowerCase()],
  ).isNotEmpty;

  static Uint8List _randomSalt() {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(16, (_) => rng.nextInt(256)));
  }

  /// A stored hash: `pbkdf2$ROUNDS$HASH`, or a bare hash from before
  /// the rounds were stored ([legacyIterations]).
  static String _hash(String password, List<int> salt) {
    final n = _iterations;
    return 'pbkdf2\$$n\$${_pbkdf2(password, salt, n)}';
  }

  static bool _check(String password, List<int> salt, String stored) {
    final parts = stored.split(r'$');
    if (parts.length == 3 && parts[0] == 'pbkdf2') {
      final n = int.tryParse(parts[1]);
      if (n == null || n < 1) return false;
      return _constantTimeEquals(_pbkdf2(password, salt, n), parts[2]);
    }
    return _constantTimeEquals(
      _pbkdf2(password, salt, legacyIterations),
      stored,
    );
  }

  static bool _needsUpgrade(String stored) {
    final parts = stored.split(r'$');
    if (parts.length != 3 || parts[0] != 'pbkdf2') return true;
    return (int.tryParse(parts[1]) ?? 0) < _iterations;
  }

  /// PBKDF2-HMAC-SHA256, one 32-byte block (all we need for a 256-bit key).
  static String _pbkdf2(String password, List<int> salt, int iterations) {
    final hmac = Hmac(sha256, utf8.encode(password));
    var u = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
    final out = List<int>.from(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < out.length; j++) {
        out[j] ^= u[j];
      }
    }
    return base64Encode(out);
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}

/// A password's offline check, made by [AuthRepository.prepareHash].
class PreparedHash {
  const PreparedHash(this.salt, this.hash);
  final List<int> salt;
  final String hash;
}
