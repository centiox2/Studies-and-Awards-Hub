import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/repositories/auth_repository.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'test_helpers.dart';

/// 3.0.2: faster sign-in, two references on a task, the Team board kept
/// between tabs, and less on the page.
void main() {
  group('task references', () {
    test('an application and a student, saved in one text', () {
      const refs = TaskRefs(
        applications: ['Brian Sample'],
        trackers: ['Doreen Kiptoo'],
      );
      expect(
        refs.text,
        'Applications: Brian Sample · Student tracker: Doreen Kiptoo',
      );
      final back = TaskRefs.parse(refs.text);
      expect(back.applications, ['Brian Sample']);
      expect(back.trackers, ['Doreen Kiptoo']);
      expect(TaskRefs.parse('Student tracker: Ivy').applications, isEmpty);
      expect(const TaskRefs().text, '');
      expect(const TaskRefs().isEmpty, isTrue);
    });

    test('an older free-text reference shows as the application one', () {
      final old = TaskRefs.parse('Case 12 · visa file');
      expect(old.applications, ['Case 12', 'visa file']);
      expect(old.trackers, isEmpty);
    });

    test('several students of each kind, each once', () {
      var refs = const TaskRefs()
          .adding('Ben Mwangi', tracker: true)
          .adding('Cara Kaplan', tracker: true)
          .adding('Ben Mwangi', tracker: true)
          .adding('Siobhan', tracker: false);
      expect(
        refs.text,
        'Applications: Siobhan · Student tracker: Ben Mwangi · Cara Kaplan',
      );
      final back = TaskRefs.parse(refs.text);
      expect(back.trackers, ['Ben Mwangi', 'Cara Kaplan']);
      expect(back.applications, ['Siobhan']);
      expect(back.short, 'Ben Mwangi +2');
      refs = back.removing('Ben Mwangi', tracker: true);
      expect(refs.names, ['Cara Kaplan', 'Siobhan']);
    });
  });

  group('sign-in', () {
    const user = AppUser(
      id: 4,
      username: 'grace',
      fullName: 'Grace Otieno',
      role: UserRole.team,
    );

    test(
      'the offline check made ahead works for the next offline sign-in',
      () async {
        final db = openInMemoryDatabase();
        addTearDown(db.close);
        final auth = AuthRepository(db);
        expect(auth.hasSignedInBefore, isFalse);
        final prepared = await AuthRepository.prepareHash('a long password');
        auth.saveSignIn(
          user,
          'a long password',
          token: 't',
          remember: false,
          prepared: prepared,
        );
        expect(auth.hasSignedInBefore, isTrue);
        expect(auth.verifyOffline('grace', 'a long password')?.id, 4);
        expect(auth.verifyOffline('grace', 'wrong password'), isNull);
        expect(
          (await auth.verifyOfflineAsync('grace', 'a long password'))?.id,
          4,
        );
        expect(await auth.verifyOfflineAsync('grace', 'nope'), isNull);
      },
    );

    test('in the app the work is done in a background worker', () async {
      AuthRepository.hashOffScreen = true;
      AuthRepository.iterationsForTests = 1000;
      addTearDown(() {
        AuthRepository.hashOffScreen = false;
        AuthRepository.iterationsForTests = null;
      });
      final db = openInMemoryDatabase();
      addTearDown(db.close);
      final auth = AuthRepository(db);
      final prepared = await AuthRepository.prepareHash('a long password');
      expect(prepared.hash, startsWith(r'pbkdf2$1000$'));
      auth.saveSignIn(
        user,
        'a long password',
        token: null,
        remember: false,
        prepared: prepared,
      );
      expect(
        (await auth.verifyOfflineAsync('grace', 'a long password'))?.id,
        4,
      );
    });
  });

  group('Team board', () {
    Future<int Function()> pumpTeam(
      WidgetTester tester, {
      Size size = const Size(1440, 1000),
    }) async {
      var lists = 0;
      // Team opens on its tasks.
      SharedPreferences.setMockInitialValues({
        TeamLayoutNotifier.key: TeamLayout.tasks.name,
      });
      final db = openInMemoryDatabase();
      addTearDown(db.close);
      seedSampleData(db);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            adminSessionProvider.overrideWith(SignedInSession.new),
            navTabProvider.overrideWith(() => InitialTab(AppTab.dailyReports)),
            accountsEnabledProvider.overrideWithValue(true),
            reportViewProvider.overrideWithValue(sampleReportsStart()),
            dailyReportsProvider.overrideWithValue(
              DailyReportsService((name, [p]) async {
                if (name == 'report_list') lists++;
                return sampleReportCalls(name, p);
              }),
            ),
          ],
          child: const ClientTrackerApp(),
        ),
      );
      return () => lists;
    }

    testWidgets('back from My board: shown at once, then updated', (
      tester,
    ) async {
      final lists = await pumpTeam(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tab-Team')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('team-board')), findsOneWidget);
      final first = lists();
      await tester.tap(find.byKey(const ValueKey('tab-My week')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tab-Team')));
      // The first frame: the board as it was, not a loading placeholder.
      await tester.pump();
      expect(find.byKey(const ValueKey('team-board')), findsOneWidget);
      expect(find.text('Call the embassy about visa slots'), findsOneWidget);
      await tester.pumpAndSettle();
      // …and brought up to date.
      expect(lists(), greaterThan(first));
    });

    testWidgets('reporting: who has reported beside the department totals', (
      tester,
    ) async {
      await pumpTeam(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tab-Insights')));
      await tester.pumpAndSettle();
      final who = find.text('Who has reported');
      final totals = find.text('Department totals');
      await tester.ensureVisible(who);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(totals).dx,
        greaterThan(tester.getTopLeft(who).dx + 300),
      );
      expect(
        (tester.getCenter(totals).dy - tester.getCenter(who).dy).abs(),
        lessThan(4),
      );
      expect(
        find.text('Who has reported, and the figures for a period.'),
        findsNothing,
      );
      // A card: whose it is in its top line, no "#21" line, no "To do"
      // chip in the To do column.
      await tester.ensureVisible(find.byKey(const ValueKey('tab-Team')));
      await tester.tap(find.byKey(const ValueKey('tab-Team')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('board-whose-21')), findsOneWidget);
      expect(find.text('#21'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('board-card-22')),
          matching: find.text('To do'),
        ),
        findsNothing,
      );
    });
  });
}
