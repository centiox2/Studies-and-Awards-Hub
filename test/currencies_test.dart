import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/revenue/currencies_view.dart';
import 'package:client_tracker/screens/revenue/rate_chart.dart';
import 'package:client_tracker/screens/revenue/revenue_screen.dart';
import 'package:client_tracker/services/exchange_rates.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'flutter_test_config.dart' show testRates;
import 'grid_fake.dart' show captureShots, loadShotFonts;
import 'test_helpers.dart';

/// Revenue › Currencies: the rates, the converter and the graph.
void main() {
  setUpAll(loadShotFonts);

  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  Finder key(String k) => find.byKey(ValueKey(k));
  String box(WidgetTester t, String which) =>
      t.widget<TextField>(key('converter-$which')).controller!.text;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Widget page = const SingleChildScrollView(child: CurrenciesView()),
    Size size = const Size(1400, 1000),
    double ratio = 1,
    double text = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness, touch: size.width / ratio < 800),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(body: page),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  group('the rates', () {
    Map<String, Object?> row(String day, String quote, Object? rate) => {
      'date': day,
      'base': 'USD',
      'quote': quote,
      'rate': rate,
    };
    List<Object?> day(String d, {Object? kes = 130, bool aud = true}) => [
      row(d, 'KES', kes),
      if (aud) row(d, 'AUD', 1.6),
      row(d, 'GBP', .8),
      row(d, 'EUR', .9),
      row(d, 'NZD', 1.75),
      row(d, 'CAD', 1.4),
    ];
    RateHistory read(List<Object?> rows) =>
        RateHistory.fromService(rows, read: DateTime(2027));

    test('go both ways', () {
      final r = testRates(RateReach.year);
      expect(r.convert(130, Money.kes, Money.gbp), closeTo(.8, 1e-9));
      expect(r.convert(.8, Money.gbp, Money.kes), closeTo(130, 1e-9));
      expect(r.convert(5, Money.eur, Money.eur), 5);
    });

    test('are kept on the device as they were', () {
      final r = testRates(RateReach.year, read: DateTime(2027, 1, 4, 9));
      final again = RateHistory.fromText(r.toText())!;
      expect(again.days, r.days);
      expect(again.perDollar, r.perDollar);
      expect(again.read, r.read);
      for (final bad in [
        null,
        '{',
        '{}',
        '[]',
        r.toText().replaceFirst('130.0', '0'),
      ]) {
        expect(
          RateHistory.fromText(bad),
          isNull,
          reason: '$bad'.split(',').first,
        );
      }
    });

    test('are put in order, and a day without one keeps the last', () {
      final r = read([
        ...day('2026-12-31', kes: 131, aud: false),
        ...day('2026-12-30'),
        row('2026-12-31', 'JPY', 150),
      ]);
      expect(r.days, [DateTime.utc(2026, 12, 30), DateTime.utc(2026, 12, 31)]);
      expect(r.perDollar[Money.kes], [130, 131]);
      expect(r.perDollar[Money.aud], [1.6, 1.6]);
    });

    test('are refused when something is missing or impossible', () {
      for (final bad in [null, 0, -1, '130', double.nan]) {
        expect(
          () => read([...day('2026-12-30'), ...day('2026-12-31', kes: bad)]),
          throwsFormatException,
        );
      }
      expect(() => read(const []), throwsFormatException);
      expect(() => read(day('2026-12-31')), throwsFormatException);
      expect(
        () => RateHistory.fromService({'message': 'x'}, read: DateTime(2027)),
        throwsFormatException,
      );
    });

    test('are old after some hours', () {
      final r = testRates(RateReach.year, read: DateTime(2027, 1, 4, 9));
      expect(r.stale(DateTime(2027, 1, 4, 14)), isFalse);
      expect(r.stale(DateTime(2027, 1, 4, 15)), isTrue);
      // A clock that was wrong.
      expect(r.stale(DateTime(2027, 1, 3)), isTrue);
    });
  });

  test('the graph’s lines are at round values', () {
    expect(niceSteps(83.2, 88.9), [84, 86, 88]);
    expect(niceSteps(1.1, 1.19), [
      closeTo(1.1, 1e-9),
      closeTo(1.125, 1e-9),
      closeTo(1.15, 1e-9),
      closeTo(1.175, 1e-9),
    ]);
    expect(niceSteps(5, 5), [5]);
  });

  testWidgets('either box can be typed in, and they turn round', (
    tester,
  ) async {
    final c = await pump(tester, size: const Size(390, 1600));
    expect(box(tester, 'give'), '100,000');
    await tester.enterText(key('converter-give'), '13,000');
    await tester.pump();
    expect(box(tester, 'get'), '160.00');
    expect(find.text('1 AUD in KSh'), findsOne);
    expect(find.text('KSh 81.25'), findsWidgets);

    await tester.enterText(key('converter-get'), '320');
    await tester.pump();
    expect(box(tester, 'give'), '26,000.00');

    await tester.tap(key('converter-turn'));
    await tester.pumpAndSettle();
    expect(box(tester, 'give'), '320');
    expect(box(tester, 'get'), '26,000.00');
    expect(c.read(uiPrefProvider).get('rates.pair'), 'AUD-KES');
    // The one it's from isn't among the others.
    expect(key('converter-AUD'), findsNothing);
    expect(key('converter-KES'), findsOne);

    await tester.enterText(key('converter-give'), '1..2');
    await tester.pump();
    expect(find.text('Like 1500 or 1,500.50'), findsOne);
    expect(box(tester, 'get'), '');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a currency pressed is converted to', (tester) async {
    final c = await pump(tester);
    await tester.enterText(key('converter-give'), '13,000');
    await tester.pump();
    expect(find.text('KSh 13,000.00 in every currency'), findsOne);
    expect(find.text('GBP 80.00'), findsOne);
    await tester.tap(key('converter-GBP'));
    await tester.pumpAndSettle();
    expect(box(tester, 'get'), '80.00');
    expect(find.text('1 GBP in KSh'), findsOne);
    expect(c.read(uiPrefProvider).get('rates.pair'), 'KES-GBP');
    // The same one on both sides: they change places.
    await tester.tap(key('converter-give-money'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GBP  British pound').last);
    await tester.pumpAndSettle();
    expect(c.read(uiPrefProvider).get('rates.pair'), 'GBP-KES');
  });

  testWidgets('the graph says the rate of a day, and goes back further', (
    tester,
  ) async {
    final asked = <RateReach>[];
    final was = fetchRates;
    addTearDown(() => fetchRates = was);
    fetchRates = (r) async {
      asked.add(r);
      return testRates(r);
    };
    await pump(tester);
    expect(asked, [RateReach.year]);
    RateChart chart() => tester.widget(find.byType(RateChart));
    expect(chart().points, hasLength(92));
    await tester.tap(key('rate-span-month'));
    await tester.pumpAndSettle();
    expect(chart().points, hasLength(31));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getTopLeft(find.byType(RateChart)) + const Offset(1, 100),
    );
    await tester.pump();
    expect(find.text('Sat 5 Dec 2026'), findsOne);
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(key('rate-tip'), findsNothing);

    // Five years are read once they're looked at, and end with today.
    await tester.tap(key('rate-span-years'));
    await tester.pumpAndSettle();
    expect(asked, [RateReach.year, RateReach.years]);
    expect(chart().points.length, greaterThan(250));
    expect(chart().points.last.rate, closeTo(81.25, 1e-9));
    expect(tester.takeException(), isNull);
  });

  testWidgets('says when it couldn’t get them, and tries again', (
    tester,
  ) async {
    final was = fetchRates;
    addTearDown(() => fetchRates = was);
    fetchRates = (_) async => throw Exception('no connection');
    await pump(tester);
    expect(key('rates-failed'), findsOne);
    fetchRates = was;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byType(RateChart), findsOne);
    expect(box(tester, 'get'), isNotEmpty);
  });

  testWidgets('without a connection the kept ones still convert', (
    tester,
  ) async {
    final was = fetchRates;
    addTearDown(() => fetchRates = was);
    fetchRates = (_) async => throw Exception('no connection');
    UiPrefs(db).set(
      'rates.year',
      testRates(RateReach.year, read: DateTime(2027, 1, 4)).toText(),
    );
    await pump(tester);
    expect(find.text('Offline: rates of 4 Jan.'), findsOne);
    expect(box(tester, 'get'), isNotEmpty);
  });

  for (final (name, size, ratio, text, brightness) in [
    ('laptop-light', const Size(1366, 768), 1.0, 1.0, Brightness.light),
    ('hires-dark', const Size(3000, 2000), 2.0, 1.0, Brightness.dark),
    (
      'tablet-portrait-dark',
      const Size(1080, 1728),
      1.5,
      1.15,
      Brightness.dark,
    ),
    ('phone-light', const Size(1080, 2400), 3.0, 1.0, Brightness.light),
    ('phone-large-text', const Size(1080, 2400), 3.0, 1.6, Brightness.dark),
  ]) {
    testWidgets('fits and pictures $name', (tester) async {
      UiPrefs(db).set('revenue.view', 'currencies');
      await pump(
        tester,
        page: const RevenueScreen(),
        size: size,
        ratio: ratio,
        text: text,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      Future<void> shot(String what) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/money-$name-$what.png'),
      );
      if (captureShots) await shot('top');
      final spot = tester.getRect(find.byType(RateChart));
      await tester.ensureVisible(key('currency-others'));
      await tester.pumpAndSettle();
      if (captureShots) await shot('all');
      await tester.ensureVisible(find.byType(RateChart));
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getTopLeft(find.byType(RateChart)) +
            Offset(spot.width * .4, spot.height / 2),
      );
      await tester.pumpAndSettle();
      expect(key('rate-tip'), findsOne);
      if (captureShots) await shot('day');
      await tester.tap(key('rate-span-years'));
      await tester.pumpAndSettle();
      if (captureShots) await shot('years');
      expect(tester.takeException(), isNull);
    });
  }
}
