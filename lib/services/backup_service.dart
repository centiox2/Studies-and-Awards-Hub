import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../database/database_bootstrap.dart';
import 'backup_crypto.dart';

/// Result of a backup operation.
class BackupResult {
  BackupResult({
    required this.json,
    required this.suggestedName,
    required this.createdAt,
  });

  /// The file's contents: an encrypted backup (see [BackupCrypto]).
  final String json;
  final String suggestedName;
  final DateTime createdAt;
}

/// Creates and restores backups of all staff, weeks, counts, revenue,
/// applications and settings: one file that can be moved to another
/// computer.
///
/// Backups are encrypted. With a backup password set (Settings ›
/// Backups), each is sealed with ML-KEM-768 and AES-256-GCM and opens on
/// any computer with the password. Before one is set, they're sealed with
/// this device's key and open only here. (The browser build has no device
/// key: there, backups are encrypted only once a backup password is set.)
class BackupService {
  BackupService(this._db, {String? deviceKey})
    : _deviceKey = deviceKey == null ? null : _hex(deviceKey);

  final AppDatabase _db;
  final Uint8List? _deviceKey;

  /// Reading all the data, encrypting and opening it happen on a background
  /// thread: on the one that draws, the app stood still meanwhile. Off in
  /// tests (they run on a simulated clock).
  static bool offScreen = true;

  static Future<R> _apart<A, R>(Future<R> Function(A) work, A args) =>
      offScreen ? compute(work, args) : work(args);

  /// Where the backup key pair (public key and password-locked private
  /// key) is kept: a synced setting, so every device seals backups for the
  /// same password.
  static const lockSetting = 'backup_lock';

  static Uint8List _hex(String hex) => Uint8List.fromList([
    for (var i = 0; i + 1 < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);

  /// The backup key pair, when a backup password has been set.
  BackupLock? get lock {
    final rows = _db.raw.select(
      'SELECT value FROM app_settings WHERE key = ?;',
      [lockSetting],
    );
    return rows.isEmpty
        ? null
        : BackupLock.decode(rows.first['value'] as String?);
  }

  bool get hasPassword => lock != null;

  /// Backups made now are encrypted (always on devices; in the browser
  /// once a backup password is set).
  bool get encrypts => hasPassword || _deviceKey != null;

  /// Sets a new backup password: a new ML-KEM-768 key pair whose private
  /// key it locks. Backups made before keep needing the password they were
  /// made with.
  Future<void> setPassword(String password) async {
    final lock = await _apart(BackupCrypto.createLock, password);
    _writeLock(lock.encode());
  }

  /// True when [password] is the current backup password.
  Future<bool> checkPassword(String password) async {
    final current = lock;
    if (current == null) return false;
    try {
      final key = await _apart(_unlock, (current, password));
      key.fillRange(0, key.length, 0);
      return true;
    } on BackupCryptoException {
      return false;
    }
  }

  void _writeLock(String? encoded) {
    if (encoded == null) {
      _db.raw.execute('DELETE FROM app_settings WHERE key = ?;', [lockSetting]);
      return;
    }
    _db.raw.execute(
      'INSERT INTO app_settings (key, value) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
      [lockSetting, encoded],
    );
  }

  /// All the data, unencrypted (to add to before sealing).
  String plainJson() => _db.exportToJson();

  /// [json] encrypted for a backup file.
  Future<String> seal(String json) async {
    final how = (lock, _deviceKey);
    return how == (null, null) ? json : _apart(_seal, (json, how));
  }

  static Future<String> _seal((String, (BackupLock?, Uint8List?)) a) async {
    final (json, (lock, device)) = a;
    if (lock != null) return BackupCrypto.sealWithLock(json, lock);
    if (device != null) return BackupCrypto.sealForDevice(json, device);
    return json;
  }

  static Future<Uint8List> _unlock((BackupLock, String) a) =>
      BackupCrypto.unlock(a.$1, a.$2);

  static Future<String> _openWithPassword((SealedBackup, String) a) =>
      BackupCrypto.openWithPassword(a.$1, a.$2);

  static Future<String> _openForDevice((SealedBackup, Uint8List) a) =>
      BackupCrypto.openForDevice(a.$1, a.$2);

  /// All the data as it is now, encrypted. From a file it's read on the
  /// background thread too, over its own connection.
  Future<String> _sealedNow() async {
    final device = _deviceKey;
    if (offScreen && !kIsWeb && !p.equals(_db.file, ':memory:')) {
      try {
        return await compute(_sealFile, (_db.file, (lock, device)));
      } catch (_) {
        // Not with this key, or the file is busy: as it always was.
      }
    }
    return seal(plainJson());
  }

  static Future<String> _sealFile((String, (BackupLock?, Uint8List?)) a) async {
    final (file, how) = a;
    final key = how.$2
        ?.map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return _seal((readForBackup(file, key: key), how));
  }

  /// A backup's file name. Millisecond precision: two backups in the same
  /// second must not overwrite each other.
  static String fileName(DateTime at) =>
      'client_tracker_backup_${DateFormat('yyyyMMdd_HHmmss_SSS').format(at)}.json';

  /// Produces an encrypted backup with a suggested file name.
  Future<BackupResult> backup() async {
    final now = DateTime.now();
    return BackupResult(
      json: await _sealedNow(),
      suggestedName: fileName(now),
      createdAt: now,
    );
  }

  /// What a backup file needs to be opened: nothing (a plain backup from
  /// before encryption, or one made on this device), or the backup
  /// password.
  static bool needsPassword(String text) =>
      BackupCrypto.parse(text)?.needsPassword ?? false;

  /// The backup in [text] as plain JSON. Throws [BackupCryptoException]:
  /// `password_needed`, `wrong_password`, `other_device` or `damaged`.
  Future<String> open(String text, {String? password}) async {
    final sealed = BackupCrypto.parse(text);
    if (sealed == null) return text;
    if (sealed.needsPassword) {
      if (password == null) {
        throw const BackupCryptoException('password_needed');
      }
      return _apart(_openWithPassword, (sealed, password));
    }
    final device = _deviceKey;
    if (device == null) throw const BackupCryptoException('other_device');
    return _apart(_openForDevice, (sealed, device));
  }

  /// The current data, encrypted: the safety copy the web saves itself
  /// (there is no folder to write it to there).
  Future<String> currentSealed() => _sealedNow();

  /// Restores [json] (an opened backup), replacing all current data. On io
  /// platforms the current data is first saved, encrypted, as
  /// `before_restore_<timestamp>.json` next to the database so nothing can
  /// be silently lost. The backup password stays as it is now (an older
  /// backup doesn't bring back an older one).
  Future<void> restoreJson(String json) async {
    if (!kIsWeb && !p.equals(_db.file, ':memory:')) {
      try {
        final dbFolder = p.dirname(_db.file);
        File(
          p.join(
            dbFolder,
            'before_restore_${DateTime.now().millisecondsSinceEpoch}.json',
          ),
        ).writeAsStringSync(await currentSealed());
        // Only the latest few are kept.
        final old = _beforeRestoreFiles(dbFolder)
          ..sort((a, b) => b.path.compareTo(a.path));
        for (final f in old.skip(5)) {
          f.deleteSync();
        }
      } catch (_) {
        // Safety copy is best effort.
      }
    }
    final rows = _db.raw.select(
      'SELECT value FROM app_settings WHERE key = ?;',
      [lockSetting],
    );
    final keep = rows.isEmpty ? null : rows.first['value'] as String?;
    _db.transaction(() {
      _db.restoreFromJson(json);
      _writeLock(keep);
    });
  }

  static List<File> _beforeRestoreFiles(String folder) => Directory(folder)
      .listSync()
      .whereType<File>()
      .where(
        (f) =>
            RegExp(r'^before_restore_\d+\.json$').hasMatch(p.basename(f.path)),
      )
      .toList();

  /// Safety copies saved before encryption: encrypted in place.
  Future<void> sealOldSafetyCopies() async {
    if (kIsWeb || p.equals(_db.file, ':memory:') || !encrypts) return;
    for (final f in _beforeRestoreFiles(p.dirname(_db.file))) {
      await sealIfPlain(f);
    }
  }

  /// Encrypts the backup file [f] in place when it is a plain one.
  Future<void> sealIfPlain(File f) async {
    try {
      // (Looked at on every start: only how it begins.)
      if (BackupCrypto.looksSealed(beginningOf(f))) return;
      final text = f.readAsStringSync();
      final sealed = await seal(text);
      if (identical(sealed, text)) return;
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(sealed, flush: true);
      // Over the old contents first, so the plain text isn't left behind
      // in the file's blocks (best effort on SSDs and synced folders).
      f.writeAsStringSync(sealed, flush: true);
      tmp.deleteSync();
    } catch (_) {
      // Unreadable or in use: tried again at the next start.
    }
  }

  /// Keeps a copy of this device's database key next to the database,
  /// sealed for the backup password: if the key is ever lost (a Windows
  /// profile reset, say), the password unlocks the database again.
  Future<void> saveKeyRecovery(String deviceKeyHex) async {
    final current = lock;
    if (current == null || kIsWeb || p.equals(_db.file, ':memory:')) return;
    final file = File(recoveryFileFor(_db.file));
    try {
      if (file.existsSync()) {
        final existing = BackupCrypto.parse(file.readAsStringSync());
        if (existing?.lock?.id == current.id) return;
      }
      final tmp = File('${file.path}.tmp');
      tmp.writeAsStringSync(
        await _apart(_seal, (deviceKeyHex, (current, null))),
        flush: true,
      );
      tmp.renameSync(file.path);
    } catch (_) {
      // Tried again at the next start.
    }
  }

  static String recoveryFileFor(String databaseFile) => '$databaseFile.keylock';

  /// A recovery copy of the database key exists next to [databaseFile].
  static bool hasKeyRecovery(String databaseFile) =>
      !kIsWeb && File(recoveryFileFor(databaseFile)).existsSync();

  /// This device's database key from its recovery file, with the backup
  /// password. Throws [BackupCryptoException] (`wrong_password`, …).
  static Future<String> recoverKey(String databaseFile, String password) async {
    final file = File(recoveryFileFor(databaseFile));
    final sealed = file.existsSync()
        ? BackupCrypto.parse(file.readAsStringSync())
        : null;
    if (sealed == null) throw const BackupCryptoException('damaged');
    final key = await _apart(_openWithPassword, (sealed, password));
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) {
      throw const BackupCryptoException('damaged');
    }
    return key;
  }
}

/// The first characters of [f] (all of them plain letters and signs in a
/// backup, sealed or not).
String beginningOf(File f) {
  final open = f.openSync();
  try {
    return String.fromCharCodes(open.readSync(64));
  } finally {
    open.closeSync();
  }
}
