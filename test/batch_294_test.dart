import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/models/staff.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/screens/revenue/revenue_screen.dart';
import 'package:client_tracker/screens/settings/users_section.dart';
import 'package:client_tracker/screens/students/students_screen.dart';
import 'package:client_tracker/services/print_views.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';

import 'print_fonts_files.dart';
import 'test_helpers.dart';

/// 2.9.4: Revenue (one summary card, PDF download, lazy list, codes
/// entered twice), Staff (link accounts by first name) and payments on a
/// student's page.
void main() {
  group('transaction codes', () {
    test('found anywhere in the note, O read as zero', () {
      expect(
        transactionCodeOf('UJ3H98O13S · M-Pesa · Pius Otieno'),
        'UJ3H98013S',
      );
      expect(
        transactionCodeOf('M-Pesa · Brian Sample · UK123ABCDEFG'),
        'UK123ABCDEFG',
      );
      expect(transactionCodeOf('Cash from the front desk'), isNull);
      // A word in capitals is not a code.
      expect(transactionCodeOf('M-Pesa · ABCDEFGHIJ'), isNull);
    });

    test('the same code on two payments is a duplicate', () {
      final db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      final repo = RevenueRepository(db);
      repo.add(
        DateTime(2026, 11, 3),
        500000,
        note: 'UK1ABC2DEF · M-Pesa · Jane',
      );
      repo.add(
        DateTime(2026, 11, 4),
        500000,
        note: 'M-Pesa · Jane · UK1ABC2DEF',
      );
      repo.add(
        DateTime(2026, 11, 4),
        100000,
        note: 'XY9ZZZ8WWW · M-Pesa · Tom',
      );
      repo.add(DateTime(2026, 11, 5), 100000, note: 'Cash');
      final groups = repo.duplicateGroups();
      expect(groups, hasLength(1));
      expect(groups.single, hasLength(2));
    });
  });

  group('payments and students', () {
    test('by the full name, in the payer or the account', () {
      expect(
        matchPaymentToStudent(
          'UK1… · M-Pesa · David Payer · Acc: Wanjiru Kamau',
          'Wanjiru Kamau',
        ),
        PaymentMatch.name,
      );
      expect(
        matchPaymentToStudent('M-Pesa · Kamau Wanjiru Grace', 'Wanjiru Kamau'),
        PaymentMatch.name,
      );
      expect(
        matchPaymentToStudent('M-Pesa · Peter Kamau', 'Wanjiru Kamau'),
        PaymentMatch.surname,
      );
      expect(
        matchPaymentToStudent('M-Pesa · Peter Otieno', 'Wanjiru Kamau'),
        isNull,
      );
      // One word is too little to go on.
      expect(matchPaymentToStudent('M-Pesa · Wanjiru', 'Wanjiru'), isNull);
    });

    testWidgets('a student’s page shows what they paid', (tester) async {
      final db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      final repo = RevenueRepository(db);
      repo.add(
        DateTime(2026, 11, 3),
        1250000,
        note: 'UK1ABC2DEF · M-Pesa · Wanjiru Kamau',
        purpose: 'Application fee',
      );
      repo.add(DateTime(2026, 11, 9), 300000, note: 'M-Pesa · Peter Kamau');
      repo.add(DateTime(2026, 11, 9), 300000, note: 'M-Pesa · Someone Else');
      final data = StudentsData.fromJson({
        'version': 'v1',
        'columns': const [],
        'me': 7,
        'sees_all': true,
        'students': [
          {
            'id': 'r1',
            'n': 'Wanjiru Kamau',
            's': 'Ongoing',
            'c': 'Tori',
            'u': 7,
          },
        ],
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            adminSessionProvider.overrideWith(SignedInSession.new),
          ],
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
      expect(find.text('Payments'), findsOneWidget);
      expect(find.textContaining('in 1 payment'), findsOneWidget);
      expect(find.byKey(const ValueKey('student-payments-surname')), findsOne);
      expect(find.textContaining('Someone Else'), findsNothing);

      // Tapping one shows it whole.
      await tester.tap(find.textContaining('UK1ABC2DEF'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('timeline-payment')), findsOne);
      expect(find.text('Application fee'), findsWidgets);
    });
  });

  test('accounts are matched to tracker names by first name', () {
    AppUser user(int id, String name, {int? staffId}) => AppUser.fromJson({
      'id': id,
      'username': name.split(' ').first.toLowerCase(),
      'full_name': name,
      'role': UserRole.adminTeam.serverName,
      'staff_id': staffId,
    });
    Staff staff(int id, String name) => Staff(
      id: id,
      name: name,
      active: true,
      displayOrder: id,
      createdAt: DateTime(2026),
    );
    final links = staffLinkSuggestions(
      [
        user(1, 'Tori Wanjiku'),
        user(2, 'Jem Atieno', staffId: 12), // already linked
        user(3, 'Mary Njeri'),
        user(4, 'Mary Akinyi'), // two Marys: by hand
        user(5, 'Ellis Brown'),
      ],
      [
        staff(11, 'Tori'),
        staff(12, 'Jem'),
        staff(13, 'Mary'),
        staff(14, 'Alex'),
      ],
    );
    expect(
      [for (final (u, s) in links) '${u.fullName}→${s.name}'],
      ['Tori Wanjiku→Tori'],
    );
  });

  test('a period’s payments as a PDF', () async {
    final bytes = await revenueToPdf(
      [
        RevenueEntry(
          id: 1,
          date: DateTime(2026, 11, 3),
          amountCents: 1250000,
          note: 'UK1ABC2DEF · M-Pesa · Wanjiru Kamau',
          createdAt: DateTime(2026, 11, 3, 10),
          purpose: 'Application fee',
        ),
        RevenueEntry(
          id: 2,
          date: DateTime(2026, 11, 4),
          amountCents: -200000,
          note: 'Refund',
          createdAt: DateTime(2026, 11, 4, 9),
        ),
      ],
      title: 'Revenue · November 2026',
      from: DateTime(2026, 11, 1),
      to: DateTime(2026, 11, 30),
      currency: 'KSh',
      fonts: filePrintFonts(),
    );
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
  });

  group('Revenue page', () {
    late AppDatabase db;
    setUp(() => db = openWorkspaceTestDatabase());
    tearDown(() => db.close());

    Future<void> pumpRevenue(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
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
      container.read(appActionsProvider).selectTab(AppTab.revenue);
      await tester.pumpAndSettle();
    }

    testWidgets('the day: total, what it was for and the week in one card', (
      tester,
    ) async {
      final today = DateUtils.dateOnly(DateTime.now());
      RevenueRepository(db)
        ..add(today, 1000000, purpose: 'Application fee')
        ..add(today, 250000, purpose: 'IELTS');
      await pumpRevenue(tester);
      final card = find.byKey(const ValueKey('revenue-summary'));
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('Application fee')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.textContaining('Week of')),
        findsOneWidget,
      );
    });

    testWidgets('All transactions builds rows as they scroll into view, and '
        'says when a code was entered twice', (tester) async {
      final now = DateTime.now();
      final first = DateTime(now.year, now.month);
      final repo = RevenueRepository(db);
      db.transaction(() {
        for (var i = 0; i < 300; i++) {
          repo.add(
            DateTime(first.year, first.month, 1 + i % now.day),
            100000 + i,
            note: 'M-Pesa · Payer $i',
          );
        }
      });
      repo.add(first, 500000, note: 'UK1ABC2DEF · M-Pesa · Jane');
      repo.add(first, 500000, note: 'UK1ABC2DEF · M-Pesa · Jane');
      await pumpRevenue(tester);
      await tester.tap(find.text('All transactions'));
      await tester.pumpAndSettle();
      final built = find.byType(RevenueEntryRow).evaluate().length;
      expect(built, greaterThan(0));
      expect(built, lessThan(100), reason: '$built of 302 built');

      await tester.tap(find.byKey(const ValueKey('revenue-duplicates')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('revenue-duplicates-list')), findsOne);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('revenue-duplicates-list')),
          matching: find.byType(RevenueEntryRow),
        ),
        findsNWidgets(2),
      );
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('revenue-download')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
