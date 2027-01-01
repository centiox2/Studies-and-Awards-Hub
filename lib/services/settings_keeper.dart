import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import 'app_diagnostic_log.dart';

/// What [SettingsKeeper.restore] found at start-up.
enum SettingsFound {
  /// Fine, or there are none yet.
  fine,

  /// Damaged: the kept copy took their place.
  restored,

  /// Damaged, with no copy to go back to: set aside, and new ones begin.
  lost,
}

/// Looks after the settings file on Windows. It holds more than settings
/// (drafts, work waiting to be sent), and Windows writes it in place: a power
/// cut or a forced shut-down just after a change can leave it full of zeros,
/// and from then on nothing in it could be read or saved.
///
/// A copy is kept beside it, written to the disk itself before it takes the
/// older copy's place, so one of the two is always whole.
class SettingsKeeper {
  SettingsKeeper(this.file, {this.wait = const Duration(seconds: 3)});

  final File file;

  /// After a change, how long until it's in the copy: changes come in
  /// bursts, and one copy has them all.
  final Duration wait;

  /// What the last start found (said once the app is open).
  static SettingsFound found = SettingsFound.fine;

  File get copy => File('${file.path}.safe');
  File get damaged => File('${file.path}.damaged');

  Timer? _timer;
  Future<void> _writing = Future.value();

  static bool _whole(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes)) is Map;
    } catch (_) {
      return false;
    }
  }

  /// Puts the settings right before anything reads them.
  SettingsFound restore() {
    try {
      final had = copy.existsSync() ? copy.readAsBytesSync() : null;
      final good = had != null && _whole(had);
      if (!file.existsSync()) {
        if (!good) return found = SettingsFound.fine;
      } else {
        if (_whole(file.readAsBytesSync())) return found = SettingsFound.fine;
        // Kept, not deleted: there may be something to get out of it.
        if (damaged.existsSync()) damaged.deleteSync();
        file.renameSync(damaged.path);
      }
      if (!good) return found = SettingsFound.lost;
      file.writeAsBytesSync(had, flush: true);
      return found = SettingsFound.restored;
    } catch (e, s) {
      // The app opens without them rather than not at all.
      AppDiagnosticLog.noteHandled('settings_restore', e, s);
      return found = SettingsFound.fine;
    }
  }

  /// The settings changed: the copy follows in a moment.
  void changed() => _timer ??= Timer(wait, () {
    _timer = null;
    unawaited(keep());
  });

  /// Makes the copy now.
  Future<void> keep() => _writing = _writing.then((_) async {
    try {
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      if (!_whole(bytes)) return;
      final next = File('${copy.path}.new');
      await next.writeAsBytes(bytes, flush: true);
      await next.rename(copy.path);
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('settings_copy', e, s);
    }
  });

  /// Keeps the copy up with every change made from here on.
  void watch() {
    final store = SharedPreferencesStorePlatform.instance;
    if (store is WatchedSettings) return;
    SharedPreferencesStorePlatform.instance = WatchedSettings(store, changed);
    changed();
  }
}

/// [inner], with [onChanged] told of each change.
@visibleForTesting
class WatchedSettings extends SharedPreferencesStorePlatform {
  WatchedSettings(this.inner, this.onChanged);

  final SharedPreferencesStorePlatform inner;
  final VoidCallback onChanged;

  Future<bool> _then(Future<bool> change) async {
    final done = await change;
    onChanged();
    return done;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      _then(inner.setValue(valueType, key, value));

  @override
  Future<bool> remove(String key) => _then(inner.remove(key));

  @override
  Future<bool> clear() => _then(inner.clear());

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) =>
      _then(inner.clearWithParameters(parameters));

  @override
  Future<Map<String, Object>> getAll() => inner.getAll();

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) => inner.getAllWithParameters(parameters);
}
