import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/state/app_state.dart';

/// Starts the app already signed in as admin, skipping the sign-in step in
/// widget tests that are about the workspace.
class SignedInSession extends AdminSessionNotifier {
  @override
  UserRole? build() => UserRole.admin;
}

/// The Director profile: sees everything, revenue included; changes
/// nothing (what used to be the open, signed-out view).
class DirectorSession extends AdminSessionNotifier {
  @override
  UserRole? build() => UserRole.director;
}

/// An in-memory database for widget tests that drive the app by its page
/// names: the full sidebar starts open, as if the user had expanded the
/// icon rail once. Tests about the rail itself use [openInMemoryDatabase].
AppDatabase openWorkspaceTestDatabase() {
  final db = openInMemoryDatabase();
  db.raw.execute(
    "INSERT INTO sync_state (k, v) VALUES ('sidebar_collapsed', '0');",
  );
  return db;
}
