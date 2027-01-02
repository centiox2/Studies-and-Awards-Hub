import 'database.dart';

/// Fallback for unsupported targets. The conditional import in
/// `database_bootstrap.dart` replaces this on io and web platforms.
Future<AppDatabase> openPlatformDatabase(
  String directory, {
  String? key,
  bool rollingBackup = true,
}) async {
  throw UnsupportedError(
    'This platform is not supported by S&A Hub (io and web only).',
  );
}

/// False: neither the browser nor a file backend is in use.
bool get isWebDatabase => false;

String resolvePlatformDataDirectory(String legacy, String target) => target;

String platformDataDirectory(String support) => support;

/// Not on this platform: the browser's database isn't encrypted.
bool hasEncryptedDatabase(String directory) => false;

String databaseFileIn(String directory) => '$directory/client_tracker.db';

/// Nothing to set aside on this platform.
void setAsideLockedDatabase(String path) {}

/// Nothing to copy on this platform.
Future<void> startRollingBackup(String dbPath, {String? key}) async {}

/// Not on this platform: the open database is read instead.
String readForBackup(String dbPath, {String? key}) =>
    throw UnsupportedError('No database file to read.');
