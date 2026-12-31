import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/screens/revenue/currency_converter.dart';
import 'package:client_tracker/screens/revenue/revenue_insights.dart';
import 'package:client_tracker/screens/revenue/revenue_screen.dart';
import 'package:client_tracker/services/exchange_rates.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'flutter_test_config.dart' show testRates;
import 'test_helpers.dart';

/// Revenue in 3.48: the student a payment is for, the currency converter,
/// and Insights compared like for like.
void main() {
  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(1400, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        availableAppTabsProvider.overrideWithValue([
          AppTab.revenue,
          AppTab.students,
        ]),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(studentsCacheProvider.notifier)
        .put(
          StudentsData.fromJson({
            'version': 'v1',
            'columns': <Object?>[],
            'me': 7,
            'sees_all': true,
            'students': [
              for (final (id, name) in [
                ('r1', 'Ellis Reed'),
                ('r2', 'Amina Said'),
              ])
                {
                  'id': id,
                  'n': name,
                  's': 'Ongoing',
                  'c': 'Tori',
                  'u': 7,
                  'f': 1,
                },
            ],
          }),
        );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(body: page),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  group('the student a payment is for', () {
    final day = DateTime(2026, 11, 2);
    const ellis = PaymentStudent('r1', 'Ellis Reed');

    test('is kept, changed, taken off, put back and searched', () {
      final repo = RevenueRepository(db);
      final id = repo.add(day, 150000, note: 'Cash', student: ellis);
      expect(repo.entry(id)!.student, ellis);
      expect(repo.search('ellis').single.id, id);
      // Left as it is when an edit doesn't say.
      repo.update(id, amountCents: 160000, note: 'Cash');
      final kept = repo.entry(id)!;
      expect(kept.student, ellis);
      repo.update(
        id,
        amountCents: 160000,
        note: 'Cash',
        student: PaymentStudent.none,
      );
      expect(repo.entry(id)!.student.isNone, isTrue);
      expect(repo.changes().first.action, 'edited');
      repo.revert(kept);
      expect(repo.entry(id)!.student, ellis);
      repo.delete(id);
      repo.restore(kept);
      expect(repo.entry(id)!.student, ellis);
      expect(RevenueEntry.fromJson(kept.toJson())!.sameAs(kept), isTrue);
    });

    test('comes before what the payer’s name suggests', () {
      final repo = RevenueRepository(db);
      final chosen = repo.add(day, 100, note: 'Cash', student: ellis);
      final named = repo.add(day, 200, note: 'M-Pesa · Ellis Reed');
      // Paid by Ellis for someone else.
      repo.add(
        day,
        300,
        note: 'M-Pesa · Ellis Reed',
        student: const PaymentStudent('r2', 'Amina Said'),
      );
      final his = repo.paymentsForStudent('Ellis Reed', studentId: 'r1');
      expect(
        {for (final (e, m) in his) e.id: m},
        {chosen: PaymentMatch.chosen, named: PaymentMatch.name},
      );
      expect(
        repo.paymentsForStudent('Amina Said', studentId: 'r2').single.$2,
        PaymentMatch.chosen,
      );
    });

    testWidgets('is chosen when adding a payment', (tester) async {
      await pump(tester, const RevenueScreen());
      await tester.enterText(
        find.byKey(const ValueKey('revenue-amount')),
        '1500',
      );
      await tester.tap(find.byKey(const ValueKey('revenue-student')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pick-student-r2')), findsOne);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('pick-student-search')),
          matching: find.byType(TextField),
        ),
        'elli',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pick-student-r2')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('pick-student-r1')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      final now = DateTime.now();
      expect(
        RevenueRepository(db).entriesFor(now).single.student,
        const PaymentStudent('r1', 'Ellis Reed'),
      );
      // The next one starts without.
      expect(
        tester
            .widget<StudentBox>(find.byKey(const ValueKey('revenue-student')))
            .student
            .isNone,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('the currency converter', () {
    test('goes both ways, and keeps what the service said', () {
      expect(testRates.convert(130, Money.kes, Money.gbp), closeTo(.8, 1e-9));
      expect(testRates.convert(.8, Money.gbp, Money.kes), closeTo(130, 1e-9));
      final again = ExchangeRates.fromText(testRates.toText())!;
      expect(again.perDollar, testRates.perDollar);
      expect(again.at, testRates.at);
      expect(ExchangeRates.fromText('{'), isNull);
    });

    test('refuses an answer without all its rates', () {
      Map<String, Object?> answer(Object? kes) => {
        'result': 'success',
        'time_last_update_unix': 1798675200,
        'time_next_update_unix': 1798761600,
        'rates': {
          'USD': 1,
          'KES': kes,
          'AUD': 1.6,
          'GBP': .8,
          'EUR': .9,
          'NZD': 1.75,
          'CAD': 1.4,
        },
      };
      expect(ExchangeRates.fromService(answer(130)).perDollar[Money.kes], 130);
      for (final bad in [null, 0, -1, '130']) {
        expect(
          () => ExchangeRates.fromService(answer(bad)),
          throwsFormatException,
        );
      }
      expect(
        () => ExchangeRates.fromService({'result': 'error'}),
        throwsFormatException,
      );
    });

    testWidgets('shows an amount in the others, and turns round', (
      tester,
    ) async {
      await pump(
        tester,
        const SingleChildScrollView(child: CurrencyConverter()),
        size: const Size(390, 900),
      );
      await tester.enterText(
        find.byKey(const ValueKey('converter-amount')),
        '13,000',
      );
      await tester.pump();
      expect(find.text('AUD 160.00'), findsOne);
      expect(find.text('GBP 80.00'), findsOne);
      expect(find.text('1 GBP = 162.50 KSh'), findsOne);
      await tester.tap(find.byKey(const ValueKey('converter-GBP')));
      await tester.pumpAndSettle();
      expect(find.text('80.00'), findsOne);
      expect(find.text('KSh 13,000.00'), findsOne);
      expect(find.byKey(const ValueKey('converter-GBP')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('says when it couldn’t get them', (tester) async {
      final was = fetchExchangeRates;
      addTearDown(() => fetchExchangeRates = was);
      fetchExchangeRates = () async => throw Exception('no connection');
      await pump(
        tester,
        const SingleChildScrollView(child: CurrencyConverter()),
      );
      expect(find.byKey(const ValueKey('rates-failed')), findsOne);
      fetchExchangeRates = was;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('converter-AUD')), findsOne);
    });
  });

  test('Insights compares like for like', () {
    (DateTime, DateTime) before(InsightsPeriod p, DateTime a, DateTime b) =>
        insightsBefore(p, a, b);
    // On a Monday: with last Monday, not Sunday.
    expect(
      before(InsightsPeriod.week, DateTime(2027, 1, 11), DateTime(2027, 1, 11)),
      (DateTime(2027, 1, 4), DateTime(2027, 1, 4)),
    );
    expect(
      before(InsightsPeriod.month, DateTime(2027), DateTime(2027, 1, 10)),
      (DateTime(2026, 12), DateTime(2026, 12, 10)),
    );
    // Whole months, whatever their length.
    expect(
      before(InsightsPeriod.month, DateTime(2026, 12), DateTime(2026, 12, 31)),
      (DateTime(2026, 11), DateTime(2026, 11, 30)),
    );
    expect(
      before(InsightsPeriod.month, DateTime(2027, 2), DateTime(2027, 2, 28)),
      (DateTime(2027), DateTime(2027, 1, 31)),
    );
    expect(before(InsightsPeriod.year, DateTime(2028), DateTime(2028, 2, 29)), (
      DateTime(2027),
      DateTime(2027, 2, 28),
    ));
    expect(
      before(InsightsPeriod.custom, DateTime(2027, 1, 5), DateTime(2027, 1, 7)),
      (DateTime(2027, 1, 2), DateTime(2027, 1, 4)),
    );
  });
}
