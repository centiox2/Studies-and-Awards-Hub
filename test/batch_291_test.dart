import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/screens/dashboard/people_cards.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';

import 'test_helpers.dart';

/// 2.9.1: Overview cards — the week's money Monday to Sunday, choosing
/// which cards show, and the My day, Students and Department cards.
void main() {
  String ddmmyyyy(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';
  final today = DateUtils.dateOnly(DateTime.now());

  Student student(
    String id,
    String name, {
    String status = 'Ongoing',
    String? note,
    String contact = 'Tori',
    int? contactId = 7,
  }) => Student.fromJson({
    'id': id,
    'n': name,
    's': status,
    'd': 'Visa',
    'c': contact,
    'u': contactId,
    'f': 1,
    if (note != null) 'x': {'Notes': note},
  });

  group('needsFollowUp', () {
    test('a student in progress with an old or undated note needs one', () {
      final old = ddmmyyyy(today.subtract(const Duration(days: 45)));
      final recent = ddmmyyyy(today.subtract(const Duration(days: 3)));
      expect(
        needsFollowUp(student('a', 'A', note: '$old Tori - call'), today),
        isTrue,
      );
      expect(needsFollowUp(student('b', 'B', note: 'no date'), today), isTrue);
      expect(needsFollowUp(student('c', 'C'), today), isTrue);
      expect(
        needsFollowUp(student('d', 'D', note: '$recent Tori - paid'), today),
        isFalse,
      );
    });

    test('granted, stopped and finished students never do', () {
      expect(
        needsFollowUp(student('a', 'A', status: 'Visa granted'), today),
        isFalse,
      );
      expect(
        needsFollowUp(student('b', 'B', status: 'Refund'), today),
        isFalse,
      );
      expect(
        needsFollowUp(
          student('c', 'C', contact: 'NO FURTHER TRACKING NEEDED'),
          today,
        ),
        isFalse,
      );
    });
  });

  test('an account carries the Overview cards the admin gave it', () {
    final user = AppUser.fromJson({
      'id': 3,
      'username': 'tori',
      'full_name': 'Tori',
      'role': 'employee',
      'cards': ['myDay'],
    });
    expect(user.cards, {'myDay'});
    expect(AppUser.fromJson(user.toJson()).cards, {'myDay'});
    expect(
      AppUser.fromJson({
        'id': 4,
        'username': 'jem',
        'full_name': 'Jem',
        'role': 'employee',
      }).cards,
      isEmpty,
    );
  });

  group('cards', () {
    late AppDatabase db;
    setUp(() => db = openWorkspaceTestDatabase());
    tearDown(() => db.close());

    StudentsData data({required bool seesAll}) => StudentsData.fromJson({
      'version': 'v1',
      'columns': [
        {'name': 'Notes', 'type': 'multilineText'},
      ],
      'me': 7,
      'sees_all': seesAll,
      'students': [
        {
          'id': 'r1',
          'n': 'Quiet Student',
          's': 'Ongoing',
          'c': 'Tori',
          'u': 7,
          'f': 1,
        },
        {
          'id': 'r2',
          'n': 'Busy Student',
          's': 'On hold',
          'c': 'Tori',
          'u': 7,
          'f': 1,
          'x': {'Notes': '${ddmmyyyy(today)} Tori - called'},
        },
        {
          'id': 'r3',
          'n': 'Granted Student',
          's': 'Visa granted',
          'c': 'Jem',
          'u': 8,
        },
      ],
    });

    Future<ProviderContainer> pumpCard(
      WidgetTester tester,
      Widget card, {
      required StudentsData students,
      List<AppTab> tabs = const [AppTab.students],
    }) async {
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          overviewStudentsProvider.overrideWith((ref) async {}),
          availableAppTabsProvider.overrideWithValue(tabs),
        ],
      );
      addTearDown(container.dispose);
      container.read(studentsCacheProvider.notifier).put(students);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(body: SingleChildScrollView(child: card)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('Students: your own counts and who has gone quiet', (
      tester,
    ) async {
      await pumpCard(
        tester,
        const StudentsOverviewPanel(),
        students: data(seesAll: false),
      );
      expect(find.text('Your students'), findsOneWidget);
      String count(StudentStage st) => (tester.widget<Text>(
        find
            .descendant(
              of: find.byKey(ValueKey('overview-students-${st.name}')),
              matching: find.bySubtype<Text>(),
            )
            .first,
      )).data!;
      expect(count(StudentStage.active), '1');
      expect(count(StudentStage.hold), '1');
      expect(count(StudentStage.granted), '0');
      expect(find.text('Quiet Student'), findsOneWidget);
      expect(find.text('Busy Student'), findsNothing);
    });

    testWidgets('Students: everyone’s when you see every student', (
      tester,
    ) async {
      await pumpCard(
        tester,
        const StudentsOverviewPanel(),
        students: data(seesAll: true),
      );
      expect(find.text('Everyone’s students'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find
                  .descendant(
                    of: find.byKey(const ValueKey('overview-students-granted')),
                    matching: find.bySubtype<Text>(),
                  )
                  .first,
            )
            .data,
        '1',
      );
    });

    testWidgets('My day lists my students to follow up', (tester) async {
      await pumpCard(tester, const MyDayPanel(), students: data(seesAll: true));
      expect(find.text('Students to follow up'), findsOneWidget);
      expect(find.text('Quiet Student'), findsOneWidget);
      // Granted, and not mine.
      expect(find.text('Granted Student'), findsNothing);
      expect(find.text('Busy Student'), findsNothing);
      // No Daily reports, no to-do page: those sections don't show.
      expect(find.text('Tasks due'), findsNothing);
      expect(find.text('To-dos for today'), findsNothing);
    });
  });

  testWidgets('Department says when no department is set', (tester) async {
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        availableAppTabsProvider.overrideWithValue(const []),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(body: DepartmentPanel()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('My department'), findsOneWidget);
    expect(find.textContaining('No department is set'), findsOneWidget);
  });

  group('Overview', () {
    late AppDatabase db;
    setUp(() => db = openWorkspaceTestDatabase());
    tearDown(() => db.close());

    Future<void> pumpApp(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            adminSessionProvider.overrideWith(SignedInSession.new),
          ],
          child: const ClientTrackerApp(),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Money in shows the whole week, Monday to Sunday', (
      tester,
    ) async {
      WeekRepository(db).createWeekFor(DateTime.now());
      await pumpApp(tester);
      await openOverview(tester);
      for (var day = 1; day <= 7; day++) {
        expect(
          find.byKey(ValueKey('overview-revenue-$day')),
          findsOneWidget,
          reason: 'weekday $day',
        );
      }
    });

    testWidgets('cards can be hidden and shown again', (tester) async {
      final week = WeekRepository(db).createWeekFor(DateTime.now());
      ClientCountRepository(db).saveCount(
        dayId: WeekRepository(db).getDays(week.id).first.id,
        staffId: StaffRepository(db).getAll().first.id,
        newClients: 2,
        existingClients: 1,
      );
      await pumpApp(tester);
      await openOverview(tester);
      expect(find.text('Top staff this week'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('overview-cards')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('board-show-top-staff')),
        80,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('board-picker')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.byKey(const ValueKey('board-show-top-staff')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Top staff this week'), findsNothing);

      // Remembered on this device.
      await pumpApp(tester);
      expect(find.text('Top staff this week'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('overview-cards')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('board-reset')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Top staff this week'), findsOneWidget);
    });
  });
}
