import 'dart:io';

import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/session_secrets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('sa_hub_dirs_'));
  tearDown(() => root.deleteSync(recursive: true));

  group('resolvePlatformDataDirectory', () {
    test('moves the old folder with everything in it', () {
      final legacy = p.join(root.path, 'Documents', 'ClientTracker');
      final target = p.join(root.path, 'Support', 'ClientTracker');
      Directory(legacy).createSync(recursive: true);
      File(p.join(legacy, 'client_tracker.db')).writeAsStringSync('db');
      File(p.join(legacy, 'client_tracker.db-wal')).writeAsStringSync('wal');

      expect(resolvePlatformDataDirectory(legacy, target), target);
      expect(Directory(legacy).existsSync(), isFalse);
      expect(
        File(p.join(target, 'client_tracker.db')).readAsStringSync(),
        'db',
      );
      expect(
        File(p.join(target, 'client_tracker.db-wal')).readAsStringSync(),
        'wal',
      );
    });

    test('a new install uses the new folder', () {
      final target = p.join(root.path, 'Support', 'ClientTracker');
      expect(
        resolvePlatformDataDirectory(p.join(root.path, 'missing'), target),
        target,
      );
    });

    test('never overwrites a folder that is already in place', () {
      final legacy = p.join(root.path, 'Documents', 'ClientTracker');
      final target = p.join(root.path, 'Support', 'ClientTracker');
      Directory(legacy).createSync(recursive: true);
      Directory(target).createSync(recursive: true);
      File(p.join(target, 'client_tracker.db')).writeAsStringSync('current');

      expect(resolvePlatformDataDirectory(legacy, target), target);
      expect(Directory(legacy).existsSync(), isTrue);
      expect(
        File(p.join(target, 'client_tracker.db')).readAsStringSync(),
        'current',
      );
    });

    test('keeps using the old folder when it cannot be moved', () {
      final legacy = p.join(root.path, 'Documents', 'ClientTracker');
      Directory(legacy).createSync(recursive: true);
      // The new folder's parent is a file, so the move must fail.
      final blocker = File(p.join(root.path, 'Support'))..writeAsStringSync('');
      final target = p.join(blocker.path, 'ClientTracker');

      expect(resolvePlatformDataDirectory(legacy, target), legacy);
      expect(Directory(legacy).existsSync(), isTrue);
    });
  });

  test('legacy plaintext profile tokens are removed', () async {
    SharedPreferences.setMockInitialValues({
      for (final key in SessionSecrets.legacyProfileKeys) key: 'token',
      'unrelated': 'kept',
    });
    final prefs = await SharedPreferences.getInstance();
    await SessionSecrets.removeLegacyProfileTokens(prefs);
    for (final key in SessionSecrets.legacyProfileKeys) {
      expect(prefs.containsKey(key), isFalse);
    }
    expect(prefs.getString('unrelated'), 'kept');
  });
}
