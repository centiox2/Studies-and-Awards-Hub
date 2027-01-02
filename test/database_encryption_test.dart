import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/services/backup_crypto.dart';
import 'package:client_tracker/services/backup_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final key = 'ab' * 32;
  final otherKey = 'cd' * 32;
  late Directory dir;
  late String dbPath;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('enc');
    dbPath = databaseFileIn(dir.path);
  });
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  bool fileContains(String path, String text) =>
      latin1.decode(File(path).readAsBytesSync()).contains(text);

  void addStaff(AppDatabase db, String name) => db.raw.execute(
    "INSERT INTO staff (id, name, created_at) VALUES (new_id(), ?, 'now');",
    [name],
  );

  test('a database from before encryption is encrypted in place', () {
    // An older, unencrypted database with a rolling copy.
    var db = openPlatformDatabase(dir.path);
    addStaff(db, 'Zebedee Secretname');
    db.close();
    makeRollingBackup(dbPath);
    expect(isPlainDatabase(dbPath), isTrue);
    expect(isPlainDatabase('$dbPath.bak1'), isTrue);

    db = openPlatformDatabase(dir.path, key: key);
    expect(
      db.raw.select("SELECT 1 FROM staff WHERE name = 'Zebedee Secretname'"),
      hasLength(1),
    );
    db.close();

    expect(isPlainDatabase(dbPath), isFalse);
    expect(fileContains(dbPath, 'Zebedee Secretname'), isFalse);
    for (var i = 1; i <= AppDatabase.rollingBackupCount; i++) {
      final copy = '$dbPath.bak$i';
      if (!File(copy).existsSync()) continue;
      expect(isPlainDatabase(copy), isFalse, reason: copy);
      expect(fileContains(copy, 'Zebedee Secretname'), isFalse, reason: copy);
    }
    expect(File('$dbPath.encrypting').existsSync(), isFalse);

    // Without the key it can't be read; with another key it's "locked".
    final raw = sqlite3.open(dbPath);
    expect(
      () => raw.select('SELECT * FROM staff'),
      throwsA(isA<SqliteException>()),
    );
    raw.close();
    expect(
      () => openPlatformDatabase(dir.path, key: otherKey),
      throwsA(isA<DatabaseLockedException>()),
    );
    expect(hasEncryptedDatabase(dir.path), isTrue);
  });

  // After a power cut the first copy of the app to open the database has it
  // to itself for a moment; a second one starting beside it failed at once.
  for (final encrypted in [true, false]) {
    test('opening waits while another copy has the '
        '${encrypted ? 'encrypted ' : ''}database to itself', () async {
      final k = encrypted ? key : null;
      openPlatformDatabase(dir.path, key: k).close();
      final port = ReceivePort();
      final path = dbPath;
      final done = _holdAlone(path, k, port.sendPort);
      await port.first;
      final waited = Stopwatch()..start();
      final db = openPlatformDatabase(dir.path, key: k, rollingBackup: false);
      expect(waited.elapsedMilliseconds, greaterThan(300));
      expect(db.raw.select('SELECT count(*) FROM staff'), hasLength(1));
      db.close();
      await done;
    });
  }

  test('rolling copies of an encrypted database are encrypted too', () {
    var db = openPlatformDatabase(dir.path, key: key);
    addStaff(db, 'Quillon Hiddenname');
    db.close();
    db = openPlatformDatabase(dir.path, key: key); // makes .bak1
    db.close();
    final copy = '$dbPath.bak1';
    expect(File(copy).existsSync(), isTrue);
    expect(isPlainDatabase(copy), isFalse);
    expect(fileContains(copy, 'Quillon Hiddenname'), isFalse);
    final opened = openKeyed(copy, key);
    expect(
      opened.select("SELECT 1 FROM staff WHERE name = 'Quillon Hiddenname'"),
      hasLength(1),
    );
    // Kept sign-ins are still taken out of the copies.
    expect(opened.select('SELECT * FROM user_signins'), isEmpty);
    opened.close();
  });

  test('a locked database can be set aside, keeping the file', () {
    openPlatformDatabase(dir.path, key: key).close();
    setAsideLockedDatabase(dbPath);
    expect(File(dbPath).existsSync(), isFalse);
    expect(
      dir.listSync().any((f) => f.path.contains('client_tracker.db.locked-')),
      isTrue,
    );
    final fresh = openPlatformDatabase(dir.path, key: otherKey);
    fresh.close();
  });

  for (final offScreen in [true, false]) {
    test('the day’s backup holds all there is, on a background thread: '
        '$offScreen', () async {
      BackupService.offScreen = offScreen;
      addTearDown(() => BackupService.offScreen = false);
      final db = openPlatformDatabase(dir.path, key: key);
      final service = BackupService(db, deviceKey: key);
      // Saved only now, so still in the journal beside the file.
      addStaff(db, 'Ophelia Backupname');
      final plain = await service.open((await service.backup()).json);
      Object? tables(String json) => (jsonDecode(json) as Map)['tables'];
      expect(tables(plain), tables(db.exportToJson()));
      await service.setPassword('a long backup password');
      expect(await service.checkPassword('a long backup password'), isTrue);
      expect(await service.checkPassword('not it at all'), isFalse);
      final sealed = (await service.backup()).json;
      await expectLater(
        service.open(sealed, password: 'wrong password!!'),
        throwsA(isA<BackupCryptoException>()),
      );
      expect(
        await service.open(sealed, password: 'a long backup password'),
        contains('Ophelia Backupname'),
      );
      db.close();
    });
  }

  test('backups are sealed for this device until a password is set', () async {
    final db = openPlatformDatabase(dir.path, key: key);
    addStaff(db, 'Ophelia Backupname');
    final service = BackupService(db, deviceKey: key);
    final result = await service.backup();
    expect(result.json.contains('Ophelia'), isFalse);
    expect(BackupCrypto.parse(result.json)!.needsPassword, isFalse);
    expect(await service.open(result.json), contains('Ophelia Backupname'));
    // Another device can't open it.
    final elsewhere = BackupService(db, deviceKey: otherKey);
    await expectLater(
      elsewhere.open(result.json),
      throwsA(
        isA<BackupCryptoException>().having(
          (e) => e.code,
          'code',
          'other_device',
        ),
      ),
    );
    db.close();
  });

  test('with a backup password, backups open anywhere with it', () async {
    final db = openPlatformDatabase(dir.path, key: key);
    addStaff(db, 'Ophelia Backupname');
    final service = BackupService(db, deviceKey: key);
    await service.setPassword('a long backup password');
    expect(await service.checkPassword('a long backup password'), isTrue);
    expect(await service.checkPassword('not it at all'), isFalse);

    final sealed = (await service.backup()).json;
    expect(BackupService.needsPassword(sealed), isTrue);
    // A device with another key (or none: the browser) opens it with the
    // password.
    final elsewhere = BackupService(db);
    await expectLater(
      elsewhere.open(sealed),
      throwsA(
        isA<BackupCryptoException>().having(
          (e) => e.code,
          'code',
          'password_needed',
        ),
      ),
    );
    final plain = await elsewhere.open(
      sealed,
      password: 'a long backup password',
    );
    expect(plain, contains('Ophelia Backupname'));

    // Restoring keeps the current backup password, and the safety copy
    // saved first is encrypted.
    final lockBefore = service.lock!.id;
    await service.restoreJson(plain);
    expect(service.lock!.id, lockBefore);
    final safety = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.contains('before_restore_'))
        .single;
    expect(safety.readAsStringSync().contains('Ophelia'), isFalse);
    db.close();
  });

  test('the database key can be recovered with the backup password', () async {
    final db = openPlatformDatabase(dir.path, key: key);
    final service = BackupService(db, deviceKey: key);
    await service.saveKeyRecovery(key); // no password yet: nothing saved
    expect(BackupService.hasKeyRecovery(dbPath), isFalse);
    await service.setPassword('a long backup password');
    await service.saveKeyRecovery(key);
    expect(BackupService.hasKeyRecovery(dbPath), isTrue);
    expect(
      File(BackupService.recoveryFileFor(dbPath)).readAsStringSync(),
      isNot(contains(key)),
    );
    db.close();

    expect(
      await BackupService.recoverKey(dbPath, 'a long backup password'),
      key,
    );
    await expectLater(
      BackupService.recoverKey(dbPath, 'wrong password!!'),
      throwsA(isA<BackupCryptoException>()),
    );
  });

  test('older plain backup files are encrypted in place', () async {
    final db = openPlatformDatabase(dir.path, key: key);
    final service = BackupService(db, deviceKey: key);
    final old = File('${dir.path}/before_restore_1.json')
      ..writeAsStringSync(db.exportToJson());
    addStaff(db, 'x');
    await service.sealOldSafetyCopies();
    final text = old.readAsStringSync();
    expect(BackupCrypto.parse(text), isNotNull);
    expect(jsonDecode(await service.open(text)), isA<Map<String, Object?>>());
    db.close();
  });

  test(
    'the rolling copy is made in the background while the app works',
    () async {
      var db = openPlatformDatabase(dir.path, key: key);
      addStaff(db, 'Before Copy');
      db.close();

      final watch = Stopwatch()..start();
      db = openPlatformDatabase(dir.path, key: key, rollingBackup: false);
      final opened = watch.elapsedMilliseconds;
      expect(File('$dbPath.bak1').existsSync(), isFalse);

      final copying = startRollingBackup(dbPath, key: key);
      // The app keeps writing while the copy is made.
      addStaff(db, 'During Copy');
      await copying;
      db.close();

      final copy = openKeyed('$dbPath.bak1', key);
      expect(
        copy.select("SELECT 1 FROM staff WHERE name = 'Before Copy'"),
        hasLength(1),
      );
      copy.close();
      expect(isPlainDatabase('$dbPath.bak1'), isFalse);
      expect(opened, lessThan(5000));
    },
  );
}

/// Another copy of the app, with the database to itself for a second.
Future<void> _holdAlone(String path, String? key, SendPort held) =>
    Isolate.run(() {
      final db = sqlite3.open(path);
      if (key != null) applyDatabaseKey(db, key);
      db.execute('PRAGMA locking_mode = EXCLUSIVE;');
      db.execute('CREATE TABLE held (x);');
      held.send(true);
      sleep(const Duration(seconds: 1));
      db.execute('DROP TABLE held;');
      db.close();
    });
