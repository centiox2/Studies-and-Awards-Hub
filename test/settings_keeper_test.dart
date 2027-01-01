import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/services/settings_keeper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// The settings file after a power cut (Windows leaves it full of zeros).
void main() {
  late Directory dir;
  late File file;
  late SettingsKeeper keeper;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('settings');
    file = File('${dir.path}/shared_preferences.json');
    keeper = SettingsKeeper(file, wait: const Duration(milliseconds: 20));
  });
  tearDown(() {
    SettingsKeeper.found = SettingsFound.fine;
    dir.deleteSync(recursive: true);
  });

  Object? read(File f) => jsonDecode(f.readAsStringSync());

  test('settings that are fine, or not there yet, are left alone', () {
    expect(keeper.restore(), SettingsFound.fine);
    expect(file.existsSync(), isFalse);
    file.writeAsStringSync('{"a":1}');
    expect(keeper.restore(), SettingsFound.fine);
    expect(read(file), {'a': 1});
    expect(keeper.damaged.existsSync(), isFalse);
  });

  test(
    'full of zeros: the copy comes back, the damaged file is kept',
    () async {
      file.writeAsStringSync('{"draft":"Call Ana — ✓"}');
      await keeper.keep();
      file.writeAsBytesSync(List.filled(500, 0));
      expect(keeper.restore(), SettingsFound.restored);
      expect(SettingsKeeper.found, SettingsFound.restored);
      expect(read(file), {'draft': 'Call Ana — ✓'});
      expect(keeper.damaged.lengthSync(), 500);
      expect(keeper.restore(), SettingsFound.fine);
    },
  );

  for (final (what, bytes) in [
    ('empty', <int>[]),
    ('cut off half way', utf8.encode('{"draft":"Ca')),
  ]) {
    test('$what counts as damaged too', () async {
      file.writeAsStringSync('{"a":1}');
      await keeper.keep();
      file.writeAsBytesSync(bytes);
      expect(keeper.restore(), SettingsFound.restored);
      expect(read(file), {'a': 1});
    });
  }

  test('no copy, or a damaged one: set aside, so new ones can begin', () {
    file.writeAsBytesSync(List.filled(500, 0));
    keeper.copy.writeAsBytesSync(List.filled(500, 0));
    expect(keeper.restore(), SettingsFound.lost);
    expect(file.existsSync(), isFalse);
    expect(keeper.damaged.lengthSync(), 500);
  });

  test('a damaged file never takes the copy’s place', () async {
    file.writeAsStringSync('{"a":1}');
    await keeper.keep();
    file.writeAsBytesSync(List.filled(500, 0));
    await keeper.keep();
    expect(read(keeper.copy), {'a': 1});
  });

  test('each change is in the copy a moment later', () async {
    final before = SharedPreferencesStorePlatform.instance;
    addTearDown(() => SharedPreferencesStorePlatform.instance = before);
    final store = _FileStore(file);
    SharedPreferencesStorePlatform.instance = store;
    keeper.watch();
    keeper.watch(); // once is enough
    final watched = SharedPreferencesStorePlatform.instance as WatchedSettings;
    expect(watched.inner, same(store));

    Future<void> copied(Object expected) async {
      for (var i = 0; i < 200; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        if (keeper.copy.existsSync() && '${read(keeper.copy)}' == '$expected') {
          return;
        }
      }
      fail(
        'The copy is ${keeper.copy.existsSync() ? read(keeper.copy) : null}',
      );
    }

    await watched.setValue('String', 'flutter.a', 'x');
    await watched.setValue('String', 'flutter.b', 'y');
    await copied({'flutter.a': 'x', 'flutter.b': 'y'});
    await watched.remove('flutter.a');
    await copied({'flutter.b': 'y'});
    await watched.clearWithParameters(
      ClearParameters(filter: PreferencesFilter(prefix: 'flutter.')),
    );
    await copied(<String, Object>{});
    expect(
      await watched.getAllWithParameters(
        GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')),
      ),
      isEmpty,
    );
  });
}

/// Writes its settings to a file, as Windows does.
class _FileStore extends InMemorySharedPreferencesStore {
  _FileStore(this.file) : super.empty();

  final File file;

  Future<bool> _save() async {
    file.writeAsStringSync(jsonEncode(await getAll()));
    return true;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    await super.setValue(valueType, key, value);
    return _save();
  }

  @override
  Future<bool> remove(String key) async {
    await super.remove(key);
    return _save();
  }

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) async {
    await super.clearWithParameters(parameters);
    return _save();
  }
}
