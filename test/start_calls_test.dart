// What opening the app asks the online database, for someone kept signed
// in: each question once.
import 'dart:async';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/models/app_user.dart';
import 'package:client_tracker/repositories/auth_repository.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/cloud_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_sync_test.dart' show FakeCloud;
import 'test_helpers.dart';

class _Asked extends FakeCloud {
  final asked = <String>[];

  @override
  Future<Object?> callFunction(String name, Map<String, Object?> params) {
    final about = {...params}..removeWhere((k, _) => k.contains('token'));
    // (The pretend server asks itself things too: those don't count.)
    if (Zone.current[#server] != true) asked.add('$name $about');
    return switch (name) {
      'grid_list' => Future.value(const <Object?>[]),
      'airtable_status' => Future.value(const <String, Object?>{}),
      'students_read' => Future.value(const {
        'version': '1',
        'students': <Object?>[],
      }),
      _ => runZoned(
        () => super.callFunction(name, params),
        zoneValues: {#server: true},
      ),
    };
  }

  @override
  Future<String> usersStatus() {
    asked.add('users_status');
    return super.usersStatus();
  }

  @override
  Future<AppUser> userSession(String token) {
    asked.add('user_session');
    return super.userSession(token);
  }

  @override
  Future<SnapshotAnswer> snapshotChanged(
    String token,
    String? mark,
    Map<String, String> have,
  ) {
    asked.add('sync_read_changed');
    return super.snapshotChanged(token, mark, have);
  }
}

void main() {
  testWidgets('opening the app asks each thing once', (tester) async {
    SharedPreferences.setMockInitialValues({});
    AuthRepository.iterationsForTests = 10;
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    final cloud = _Asked()
      ..addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    final signedIn = await cloud.userLogin('admin', 'admin-pass-1', true);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final overrides = [
      databaseProvider.overrideWithValue(db),
      cloudApiFactoryProvider.overrideWithValue(() => cloud),
      accountsEnabledProvider.overrideWithValue(true),
    ];

    /// Opens the app, leaves it for ten seconds and closes it: what was
    /// asked.
    Future<List<String>> open() async {
      final app = ProviderContainer(overrides: overrides);
      final auth = app.read(authRepositoryProvider);
      if (auth.rememberedUser == null) {
        auth.saveSignIn(
          signedIn.user,
          'admin-pass-1',
          token: signedIn.token,
          remember: true,
        );
      }
      cloud.asked.clear();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: app,
          child: const ClientTrackerApp(),
        ),
      );
      expect(find.byType(HomeShell), findsOneWidget);
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 100));
      }
      final all = [...cloud.asked];
      await tester.pumpWidget(const SizedBox());
      app.dispose();
      await tester.pump(const Duration(minutes: 11));
      return all;
    }

    // The first time a device joins, it sends and reads more.
    await open();
    final asked = await open();

    final times = <String, int>{};
    for (final a in asked) {
      times[a] = (times[a] ?? 0) + 1;
    }
    expect(asked, contains('sync_read_changed'));
    expect({
      for (final e in times.entries)
        if (e.value > 1) e.key: e.value,
    }, isEmpty);
  });
}
