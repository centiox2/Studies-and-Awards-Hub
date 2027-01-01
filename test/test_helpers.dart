import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/parts/fields.dart';
import 'package:flutter/material.dart' show TextField;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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

/// Opens a view of the app directly, wherever it is in the menu.
Future<void> openView(WidgetTester tester, AppTab view) async {
  ProviderScope.containerOf(tester.element(find.byType(HomeShell)))
      .read(navTabProvider.notifier)
      .set(view);
  await tester.pumpAndSettle();
}

/// The app opens on Home: goes on to the Overview, for tests about it.
Future<void> openOverview(WidgetTester tester) async {
  ProviderScope.containerOf(tester.element(find.byType(HomeShell)))
      .read(navTabProvider.notifier)
      .set(AppTab.home);
  await tester.pumpAndSettle();
}

/// The box under the label [name].
Finder fieldCalled(String name) => find.descendant(
  of: find.widgetWithText(AppField, name),
  matching: find.byType(TextField),
);
