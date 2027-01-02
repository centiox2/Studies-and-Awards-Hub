import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'database.dart';
import '../services/app_diagnostic_log.dart';

/// Where this device keeps its database: per-user application data
/// (`%LOCALAPPDATA%` on Windows, the app's private support folder
/// elsewhere), not the user's Documents folder, which is often synced to
/// OneDrive and visible to other apps.
String platformDataDirectory(String support) {
  final local = Platform.isWindows
      ? Platform.environment['LOCALAPPDATA']
      : null;
  return local != null && p.isAbsolute(local)
      ? p.join(local, 'Studies and Awards', 'ClientTracker')
      : p.join(support, 'ClientTracker');
}

/// Moves the data folder used by versions before 1.9.12 ([legacy]) to
/// [target] in one rename, so the database, its WAL and the rolling
/// backups stay together. Returns the folder to open: [target], or
/// [legacy] when it couldn't be moved (another copy of the app still has
/// it open, say) so the data is never left unreachable; the move is tried
/// again at the next launch.
String resolvePlatformDataDirectory(String legacy, String target) {
  final source = Directory(legacy);
  if (Directory(target).existsSync() || !source.existsSync()) return target;
  try {
    Directory(p.dirname(target)).createSync(recursive: true);
    source.renameSync(target);
    return target;
  } on FileSystemException {
    return legacy;
  }
}

/// Opens the SQLite database on io platforms (Windows, Android, iOS).
/// Exposed through a conditional import in `database_bootstrap.dart`.
///
/// With [key] (64 hex digits, this device's database key) the file is
/// encrypted: a database from before encryption, and its rolling copies,
/// are encrypted in place first. Throws [DatabaseLockedException] when the
/// file is encrypted and [key] doesn't open it.
///
/// [rollingBackup]: make this launch's rolling copy first. The app passes
/// false and calls [startRollingBackup] once its window is up, so the copy
/// (seconds, for a large database) never delays opening.
AppDatabase openPlatformDatabase(
  String directory, {
  String? key,
  bool rollingBackup = true,
}) {
  Directory(directory).createSync(recursive: true);
  final dbPath = databaseFileIn(directory);

  if (key != null) {
    _checkKey(key);
    if (isPlainDatabase(dbPath)) encryptDatabaseFile(dbPath, key);
    for (var i = 1; i <= AppDatabase.rollingBackupCount; i++) {
      final copy = '$dbPath.bak$i';
      if (!isPlainDatabase(copy)) continue;
      try {
        encryptDatabaseFile(copy, key);
      } catch (_) {
        // An unreadable old copy is no use: it mustn't stay readable.
        _deleteQuietly(copy);
      }
    }
  }

  if (rollingBackup) makeRollingBackup(dbPath, key: key);

  final raw = key == null ? _open(dbPath) : openKeyed(dbPath, key);
  try {
    _whenFree(() => raw.execute('PRAGMA journal_mode = WAL;'));
    raw.execute('PRAGMA foreign_keys = ON;');
    raw.execute('PRAGMA busy_timeout = 5000;');
    // A larger page cache (16 MB, from 2 MB): the file is encrypted, so
    // every page read again from disk is decrypted again; sorting and
    // grouping stays in memory. Neither changes what is stored or when.
    raw.execute('PRAGMA cache_size = -16384;');
    raw.execute('PRAGMA temp_store = MEMORY;');
    final hasSignIns = raw
        .select(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'user_signins';",
        )
        .isNotEmpty;
    final hadPlaintextTokens =
        hasSignIns &&
        raw
            .select(
              'SELECT 1 FROM user_signins WHERE token IS NOT NULL LIMIT 1;',
            )
            .isNotEmpty;
    AppDatabase.migrate(raw);
    if (hadPlaintextTokens) {
      raw.execute('VACUUM;');
      raw.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    }
    return AppDatabase.internal(dbPath, raw);
  } catch (e) {
    raw.close();
    rethrow;
  }
}

String databaseFileIn(String directory) =>
    p.join(directory, 'client_tracker.db');

/// True when [directory] holds a database that is encrypted (so only its
/// own key opens it).
bool hasEncryptedDatabase(String directory) {
  final file = File(databaseFileIn(directory));
  return file.existsSync() &&
      file.lengthSync() > 0 &&
      !isPlainDatabase(file.path);
}

/// Moves a database this device can't open (with its journal files and
/// its key's recovery copy) aside as `client_tracker.db.locked-<time>`, so
/// a new one can start. Nothing is deleted: it can still be opened later
/// if its key turns up.
void setAsideLockedDatabase(String path) {
  final stamp = DateTime.now().millisecondsSinceEpoch;
  for (final suffix in ['', '-wal', '-shm', '.keylock']) {
    final f = File('$path$suffix');
    if (f.existsSync()) f.renameSync('$path.locked-$stamp$suffix');
  }
}

void _checkKey(String key) {
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) {
    throw ArgumentError('A database key is 64 hex digits.');
  }
}

/// Sets the encryption on a newly opened connection: SQLCipher's format
/// (version 4: AES-256-CBC, HMAC-SHA512 per page) with a raw 256-bit key,
/// so no password stretching is needed.
void applyDatabaseKey(Database db, String key) {
  db.execute("PRAGMA cipher = 'sqlcipher';");
  db.execute('PRAGMA legacy = 4;');
  db.execute("PRAGMA key = \"x'$key'\";");
}

/// Opens the file at [path], ready to wait its turn. After a power cut the
/// first to open the database puts its journal in order, with the file to
/// itself: another connection then (a second copy of the app starting beside
/// the first, say) has to wait for that from its very first read.
Database _open(String path) =>
    sqlite3.open(path)..execute('PRAGMA busy_timeout = 250;');

/// Runs [first], the first thing done with a newly opened database, again
/// for up to ten seconds while another connection has the file to itself.
T _whenFree<T>(T Function() first) {
  final waited = Stopwatch()..start();
  while (true) {
    try {
      return first();
    } on SqliteException catch (e) {
      // 5: in use ("busy"), 6: locked.
      final busy = e.resultCode == 5 || e.resultCode == 6;
      if (!busy || waited.elapsed > const Duration(seconds: 10)) rethrow;
      sleep(const Duration(milliseconds: 50));
    }
  }
}

/// Opens the encrypted database at [path] with [key], or throws
/// [DatabaseLockedException] when the key doesn't open it.
Database openKeyed(String path, String key) {
  final db = _open(path);
  try {
    applyDatabaseKey(db, key);
    _whenFree(() => db.select('SELECT count(*) FROM sqlite_master;'));
    return db;
  } on SqliteException catch (e) {
    db.close();
    // 26: "file is not a database" — what a wrong key looks like.
    if (e.resultCode == 26) throw DatabaseLockedException(path);
    rethrow;
  } catch (_) {
    db.close();
    rethrow;
  }
}

/// True when [path] is an unencrypted SQLite file.
bool isPlainDatabase(String path) {
  final file = File(path);
  if (!file.existsSync() || file.lengthSync() < 16) return false;
  final raf = file.openSync();
  try {
    return String.fromCharCodes(raf.readSync(16)) == 'SQLite format 3\u0000';
  } finally {
    raf.closeSync();
  }
}

/// Encrypts the unencrypted database at [path] in place with [key]. A copy
/// is kept until the encrypted file has been opened and checked, then
/// overwritten and removed; if anything fails the original is put back.
void encryptDatabaseFile(String path, String key) {
  _checkKey(key);
  final safety = '$path.encrypting';
  _deleteQuietly(safety);
  // Everything in the write-ahead log goes into the file first.
  final plain = sqlite3.open(path);
  try {
    plain.execute('PRAGMA busy_timeout = 5000;');
    plain.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    plain.execute('PRAGMA journal_mode = DELETE;');
  } finally {
    plain.close();
  }
  File(path).copySync(safety);
  try {
    final db = sqlite3.open(path);
    try {
      db.execute("PRAGMA cipher = 'sqlcipher';");
      db.execute('PRAGMA legacy = 4;');
      db.execute("PRAGMA rekey = \"x'$key'\";");
    } finally {
      db.close();
    }
    if (isPlainDatabase(path)) {
      throw StateError('The database was not encrypted.');
    }
    final check = openKeyed(path, key);
    try {
      final ok = check.select('PRAGMA quick_check;').first.values.first;
      if (ok != 'ok') throw StateError('Encrypted database failed its check.');
    } finally {
      check.close();
    }
  } catch (_) {
    File(safety).copySync(path);
    _deleteQuietly(safety);
    rethrow;
  }
  _wipe(safety);
  for (final leftover in ['$path-wal', '$path-shm', '$path-journal']) {
    _wipe(leftover);
  }
}

/// Overwrites a file with zeros before deleting it (best effort: an SSD or
/// a synced folder may still keep older copies of its blocks).
void _wipe(String path) {
  try {
    final f = File(path);
    if (!f.existsSync()) return;
    final raf = f.openSync(mode: FileMode.append);
    try {
      final length = raf.lengthSync();
      raf.setPositionSync(0);
      const chunk = 1 << 16;
      final zeros = List<int>.filled(chunk, 0);
      for (var at = 0; at < length; at += chunk) {
        raf.writeFromSync(zeros, 0, at + chunk > length ? length - at : chunk);
      }
      raf.flushSync();
    } finally {
      raf.closeSync();
    }
    f.deleteSync();
  } catch (_) {
    _deleteQuietly(path);
  }
}

/// All the data in the file at [dbPath] as a backup has it, read over a
/// connection of its own (so it can be done on a background thread while the
/// app goes on). A file that isn't encrypted is read as it is.
String readForBackup(String dbPath, {String? key}) {
  final raw = key == null || isPlainDatabase(dbPath)
      ? _open(dbPath)
      : openKeyed(dbPath, key);
  try {
    raw.execute('PRAGMA busy_timeout = 5000;');
    // One moment of it, whatever is being saved meanwhile.
    raw.execute('BEGIN;');
    return AppDatabase.internal(dbPath, raw).exportToJson();
  } finally {
    raw.close();
  }
}

/// This launch's rolling copy, made on a background thread (its own
/// connection reads a consistent snapshot while the app keeps working).
Future<void> startRollingBackup(String dbPath, {String? key}) async {
  if (dbPath == ':memory:') return;
  try {
    await Isolate.run(() => makeRollingBackup(dbPath, key: key));
  } catch (_) {
    // Best effort, like the copy itself.
  }
}

/// Rotating copy: current -> .bak1 -> .bak2 … .bakN.
///
/// The copy is made by SQLite itself (`VACUUM INTO`), so it holds every
/// saved change, including those still in the write-ahead log after a
/// crash, and is consistent even if another copy of the app has the file
/// open. Sign-ins kept on this device (online tokens, offline password
/// checks) are taken out of each copy: a backup file must not let anyone
/// sign in as the person. Best-effort: never blocks the app from starting.
///
/// With [key], the copies are encrypted with it like the database.
void makeRollingBackup(String dbPath, {String? key}) {
  final tmp = '$dbPath.bak.tmp';
  try {
    if (!File(dbPath).existsSync()) return;
    _scrubOldBackups(dbPath, key);
    _deleteQuietly(tmp);
    final src = key == null ? _open(dbPath) : openKeyed(dbPath, key);
    try {
      src.execute('PRAGMA busy_timeout = 5000;');
      // An encrypted database's copy is encrypted with the same key.
      src.execute("VACUUM INTO '${tmp.replaceAll("'", "''")}';");
    } finally {
      src.close();
    }
    if (key != null && isPlainDatabase(tmp)) {
      _wipe(tmp);
      return;
    }
    if (!scrubSignIns(tmp, key: key)) {
      _deleteQuietly(tmp);
      return;
    }
    for (var i = AppDatabase.rollingBackupCount - 1; i >= 1; i--) {
      final older = File('$dbPath.bak$i');
      if (older.existsSync()) older.copySync('$dbPath.bak${i + 1}');
    }
    File(tmp).copySync('$dbPath.bak1');
    _deleteQuietly(tmp);
  } catch (_) {
    _deleteQuietly(tmp);
  }
}

/// Takes the kept sign-ins out of the database file at [path], overwriting
/// them on disk. True when the file holds none afterwards.
bool scrubSignIns(String path, {String? key}) {
  try {
    final db = key == null || isPlainDatabase(path)
        ? sqlite3.open(path)
        : openKeyed(path, key);
    try {
      final tables = db.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name IN ('user_signins', 'app_accounts', 'profile_passwords');",
      );
      if (tables.isEmpty) return true;
      db.execute('PRAGMA secure_delete = ON;');
      for (final table in tables) {
        db.execute('DELETE FROM ${table['name']};');
      }
      db.execute('VACUUM;');
      return true;
    } finally {
      db.close();
    }
  } catch (_) {
    return false;
  }
}

/// Copies made before sign-ins were taken out: cleaned once.
void _scrubOldBackups(String dbPath, String? key) {
  final marker = File('$dbPath.bak.clean.v2');
  if (marker.existsSync()) return;
  var all = true;
  for (var i = 1; i <= AppDatabase.rollingBackupCount; i++) {
    final f = File('$dbPath.bak$i');
    if (f.existsSync() && !scrubSignIns(f.path, key: key)) all = false;
  }
  if (all) marker.writeAsStringSync('1');
}

void _deleteQuietly(String path) {
  try {
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
  } catch (e, s) {
    AppDiagnosticLog.noteHandled('delete_temp_file', e, s);
  }
}

/// In-memory database for tests. Only callable on the VM (dart:io).
AppDatabase openInMemoryDatabase() {
  final raw = sqlite3.openInMemory();
  raw.execute('PRAGMA foreign_keys = ON;');
  AppDatabase.migrate(raw);
  AppDatabase.seedTestStaff(raw);
  return AppDatabase.internal(':memory:', raw);
}

/// False on io platforms (the file backend is used).
bool get isWebDatabase => false;
