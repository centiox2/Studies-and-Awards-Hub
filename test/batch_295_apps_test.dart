import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/screens/applications/application_parts.dart';
import 'package:client_tracker/screens/applications/applications_table.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/students/students_screen.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';

import 'test_helpers.dart';

/// 2.9.5, Applications: the same person in Student tracker, time to offer
/// and COE per institution, one look for the three views, saved filters.
void main() {
  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  final today = DateTime.now();
  String ago(int days) =>
      DateFormat('MMMM d, y').format(today.subtract(Duration(days: days)));
  String csv() =>
      'Student name,RTO name,Country,Doc submit date,App submitted date,'
      'Offer letter received date,COE issue date,Status,Assignee,To do list\n'
      'Alice Late,ECU,Australia,,"${ago(40)}",,,Awaiting offer letter,Ellis,\n'
      'Ben Recent,ECU,Australia,,"${ago(3)}",,,Awaiting offer letter,Devon,\n'
      'Cara Offered,ECU,Australia,,"${ago(50)}","${ago(30)}","${ago(10)}",'
      'COE ISSUED/DONE,Ellis,\n'
      'Dan Fees,ECU,Australia,,"${ago(40)}","${ago(30)}",,'
      'To pay school fees,,\n'
      'Eve Quick,SCU,Australia,,"${ago(12)}","${ago(7)}",,'
      'To pay school fees,Parker,\n'
      'Logan Draft,UOW,Australia,,,,,Statement building,Parker,\n';

  test('the same person in both trackers, whatever the order or case', () {
    expect(sameStudentName('Wanjiru Kamau', 'kamau  WANJIRU'), isTrue);
    expect(sameStudentName('Mary-Jane Otieno', 'Mary Jane Otieno'), isTrue);
    expect(sameStudentName('Wanjiru Kamau', 'Wanjiru Kamau Grace'), isFalse);
    // One word is too little to go on.
    expect(sameStudentName('Wanjiru', 'Wanjiru'), isFalse);
  });

  test('days to offer and to COE, by institution', () {
    final apps = (ApplicationRepository(db)..importCsv(csv())).all();
    final rows = institutionTimelines(apps, today: today);
    final ecu = rows.firstWhere((r) => r.rto == 'ECU');
    // Cara: 20 days to offer, Dan: 10; Cara's COE 20 days after.
    expect(ecu.offers, 2);
    expect(ecu.daysToOffer, 15);
    expect(ecu.coes, 1);
    expect(ecu.daysToCoe, 20);
    // Alice waits (Ben is under a week but still waiting).
    expect(ecu.waiting, 2);
    final scu = rows.firstWhere((r) => r.rto == 'SCU');
    expect(scu.daysToOffer, 5);
    expect(scu.daysToCoe, isNull);
    // UOW has no dates to go on.
    expect(rows.where((r) => r.rto == 'UOW'), isEmpty);
    // The busiest first.
    expect(rows.first.rto, 'ECU');
  });

  Future<ProviderContainer> pumpApplications(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        adminSessionProvider.overrideWith(SignedInSession.new),
        currentUserProvider.overrideWith(
          () => _Person(
            AppUser(
              id: 1,
              username: 'ellis',
              fullName: 'Ellis Brown',
              role: UserRole.admin,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    container.read(appActionsProvider).selectTab(AppTab.applications);
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('Quick view shows time to offer and COE per institution', (
    tester,
  ) async {
    ApplicationRepository(db).importCsv(csv());
    await pumpApplications(tester);
    final panel = find.byKey(const ValueKey('institution-timeline'));
    await tester.ensureVisible(panel);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: panel,
        matching: find.byKey(const ValueKey('timeline-ECU')),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved filters: My overdue offers, save, reuse, forget; the '
      'table uses the same filters', (tester) async {
    ApplicationRepository(db).importCsv(csv());
    await pumpApplications(tester);
    await tester.tap(find.text('All applications'));
    await tester.pumpAndSettle();

    // Ellis is signed in: their overdue offers are one tap away.
    await tester.tap(find.byKey(const ValueKey('saved-filter-mine')));
    await tester.pumpAndSettle();
    expect(find.text('Alice Late'), findsOneWidget);
    expect(find.text('Cara Offered'), findsNothing);
    expect(find.text('Ben Recent'), findsNothing);

    // Save the filters by name.
    await tester.tap(find.byKey(const ValueKey('applications-clear-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('applications-in-progress')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('applications-save-filter')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('saved-filter-name')),
      'Open ones',
    );
    await tester.tap(find.byKey(const ValueKey('saved-filter-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('saved-filter-Open ones')), findsOne);

    // The table has the same filters, and the saved one.
    await tester.tap(find.byKey(const ValueKey('applications-clear-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();
    expect(find.text('6 rows'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('saved-filter-Open ones')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ApplicationsTable),
        matching: find.text('Cara Offered'),
      ),
      findsNothing,
    );
    expect(find.textContaining('of 6 rows'), findsOneWidget);

    // Forget it.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('saved-filter-Open ones')),
        matching: find.byTooltip('Forget'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('saved-filter-Open ones')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a student’s page lists their applications, and an '
      'application shows the student', (tester) async {
    ApplicationRepository(db).importCsv(csv());
    final data = StudentsData.fromJson({
      'version': 'v1',
      'columns': const [],
      'me': 7,
      'sees_all': true,
      'students': [
        {'id': 'r1', 'n': 'Late Alice', 's': 'Ongoing', 'c': 'Tina', 'u': 7},
      ],
    });
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        adminSessionProvider.overrideWith(SignedInSession.new),
        availableAppTabsProvider.overrideWithValue(const [
          AppTab.applications,
          AppTab.students,
        ]),
      ],
    );
    addTearDown(container.dispose);
    container.read(studentsCacheProvider.notifier).put(data);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showStudentDetails(context, data.students.single, data),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final link = find.byKey(const ValueKey('student-application-alice late'));
    expect(link, findsOneWidget);
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pumpAndSettle();
    // The application's details, and the student back in Student tracker.
    expect(find.byKey(const ValueKey('app-student-link')), findsOneWidget);
    expect(find.byKey(const ValueKey('app-student-r1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('overdue offers read the same in the list as in Quick view', (
    tester,
  ) async {
    ApplicationRepository(db).importCsv(csv());
    await pumpApplications(tester);
    await tester.tap(find.text('All applications'));
    await tester.pumpAndSettle();
    expect(find.byType(OfferWaitPill), findsOneWidget);
    expect(find.text('Offer: 40 days'), findsOneWidget);
  });
}

class _Person extends CurrentUserNotifier {
  _Person(this.user);
  final AppUser user;
  @override
  AppUser? build() => user;
}
