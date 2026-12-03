import '../services/database_key_store.dart';
import 'database.dart';
import 'database_bootstrap_stub.dart'
    if (dart.library.io) 'app_database_io.dart'
    if (dart.library.js_interop) 'app_database_web.dart';

export 'database.dart';
export 'database_bootstrap_stub.dart'
    if (dart.library.io) 'app_database_io.dart'
    if (dart.library.js_interop) 'app_database_web.dart';

/// Opens the app's database in [directory]. With [keys] (every device
/// build; not the browser) the file is encrypted with this device's key,
/// made on first use. A database that is already encrypted while no key is
/// kept is never given a new key: that throws [DatabaseLockedException], so
/// the key can be recovered with the backup password.
///
/// [rollingBackup]: see [openPlatformDatabase].
Future<AppDatabase> openAppDatabase(
  String directory, {
  DatabaseKeyStore? keys,
  bool rollingBackup = true,
}) async {
  if (keys == null || isWebDatabase) {
    return openPlatformDatabase(directory, rollingBackup: rollingBackup);
  }
  var key = await keys.read();
  if (key == null) {
    if (hasEncryptedDatabase(directory)) {
      throw DatabaseLockedException(databaseFileIn(directory));
    }
    key = await keys.create();
  }
  return openPlatformDatabase(
    directory,
    key: key,
    rollingBackup: rollingBackup,
  );
}
