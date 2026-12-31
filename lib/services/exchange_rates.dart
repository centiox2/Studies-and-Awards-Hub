import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../state/app_state.dart';
import 'error_reporter.dart';

/// The currencies of the converter, shilling first.
enum Money {
  kes('KSh', 'Kenyan shilling'),
  aud('AUD', 'Australian dollar'),
  gbp('GBP', 'British pound'),
  eur('EUR', 'Euro'),
  nzd('NZD', 'New Zealand dollar'),
  cad('CAD', 'Canadian dollar');

  const Money(this.short, this.label);

  /// As it's written before an amount.
  final String short;
  final String label;
  String get code => name.toUpperCase();

  static Money? of(String? code) =>
      values.where((m) => m.code == code).firstOrNull;
}

/// How far back rates are read: each day of a year, or each week of five.
enum RateReach {
  year(Duration(days: 368)),
  years(Duration(days: 5 * 365 + 9));

  const RateReach(this.back);
  final Duration back;
}

/// What one currency was in another on a day.
typedef RatePoint = ({DateTime day, double rate});

/// What one US dollar was in each currency, day by day. (All against one
/// currency: any two are worked out from it.) The last day is today's rate.
@immutable
class RateHistory {
  const RateHistory(this.days, this.perDollar, {required this.read});

  /// The oldest first; midnight, UTC.
  final List<DateTime> days;

  /// As many for each currency as there are [days].
  final Map<Money, List<double>> perDollar;

  /// When this device read them.
  final DateTime read;

  static const freshFor = Duration(hours: 6);

  bool stale(DateTime now) =>
      now.difference(read) >= freshFor || read.isAfter(now);

  double _on(int i, Money from, Money to) =>
      from == to ? 1 : perDollar[to]![i] / perDollar[from]![i];

  /// How much of [to] one [from] is now.
  double rate(Money from, Money to) => _on(days.length - 1, from, to);

  double convert(double amount, Money from, Money to) =>
      amount * rate(from, to);

  /// One [from] in [to] since [since] (null: all there is).
  List<RatePoint> points(Money from, Money to, {DateTime? since}) => [
    for (final (i, d) in days.indexed)
      if (since == null || !d.isBefore(since)) (day: d, rate: _on(i, from, to)),
  ];

  static final _epoch = DateTime.utc(1970);

  String toText() => jsonEncode({
    'read': read.toUtc().toIso8601String(),
    'days': [for (final d in days) d.difference(_epoch).inDays],
    for (final e in perDollar.entries) e.key.code: e.value,
  });

  static RateHistory? fromText(String? text) {
    if (text == null) return null;
    try {
      final j = jsonDecode(text) as Map;
      final days = [
        for (final n in j['days'] as List)
          _epoch.add(Duration(days: (n as num).toInt())),
      ];
      final rates = {
        for (final m in Money.values)
          m: [for (final n in j[m.code] as List) _good(n, m)],
      };
      if (days.length < 2 || rates.values.any((r) => r.length != days.length)) {
        return null;
      }
      return RateHistory(
        days,
        rates,
        read: DateTime.parse(j['read'] as String).toLocal(),
      );
    } catch (_) {
      return null;
    }
  }

  /// As the rates' service answers: a row for each day and currency. A day
  /// without one of them keeps the rate of the day before. Throws when it
  /// isn't usable: a missing or impossible rate is worse than none.
  static RateHistory fromService(Object? body, {required DateTime read}) {
    if (body is! List) throw const FormatException('not the rates');
    final byDay = <DateTime, Map<Money, double>>{};
    for (final row in body) {
      if (row is! Map || row['base'] != 'USD') {
        throw const FormatException('not the rates');
      }
      final money = Money.of(row['quote'] as String?);
      if (money == null) continue;
      final d = DateTime.parse(row['date'] as String);
      (byDay[DateTime.utc(d.year, d.month, d.day)] ??= {})[money] = _good(
        row['rate'],
        money,
      );
    }
    final days = <DateTime>[];
    final rates = {for (final m in Money.values) m: <double>[]};
    final last = <Money, double>{};
    for (final day in byDay.keys.toList()..sort()) {
      last.addAll(byDay[day]!);
      if (last.length < Money.values.length) continue;
      days.add(day);
      for (final m in Money.values) {
        rates[m]!.add(last[m]!);
      }
    }
    if (days.length < 2) throw const FormatException('too few rates');
    return RateHistory(days, rates, read: read);
  }

  static double _good(Object? n, Money m) => switch (n) {
    final num n when n > 0 && n.isFinite => n.toDouble(),
    _ => throw FormatException('no rate for ${m.code}'),
  };
}

/// Asks for the rates. (Only the rates: nothing about the office is sent.)
/// Tests give their own.
Future<RateHistory> Function(RateReach reach) fetchRates = _fetch;

/// Who gives them: central banks' daily rates, put together.
final ratesSource = Uri.https('frankfurter.dev');

Future<RateHistory> _fetch(RateReach reach) async {
  final now = DateTime.now();
  final from = now.toUtc().subtract(reach.back).toIso8601String();
  final answer = await http
      .get(
        Uri.https('api.frankfurter.dev', '/v2/rates', {
          'from': from.substring(0, 10),
          'base': 'USD',
          'quotes': [for (final m in Money.values) m.code].join(','),
          if (reach == RateReach.years) 'group': 'week',
        }),
      )
      .timeout(const Duration(seconds: 20));
  if (answer.statusCode != 200) {
    throw http.ClientException('rates ${answer.statusCode}');
  }
  return RateHistory.fromService(jsonDecode(answer.body), read: now);
}

class RatesState {
  const RatesState({this.rates, this.loading = false, this.failed = false});

  /// The newest known: also from another day, when there's no connection.
  final RateHistory? rates;
  final bool loading;

  /// The last try didn't work.
  final bool failed;
}

/// The rates while something shows them: at once what the device kept, then
/// new ones; again every few hours while they're in sight.
final ratesProvider = NotifierProvider.autoDispose
    .family<RatesNotifier, RatesState, RateReach>(RatesNotifier.new);

class RatesNotifier extends Notifier<RatesState> {
  RatesNotifier(this.reach);

  final RateReach reach;
  String get _kept => 'rates.${reach.name}';
  Timer? _next;

  /// Whether new ones are read by themselves when they're due (not in
  /// tests, where a waiting timer is a mistake).
  static bool keepsFresh = true;

  @override
  RatesState build() {
    ref.onDispose(() => _next?.cancel());
    final kept = RateHistory.fromText(ref.read(uiPrefProvider).get(_kept));
    if (kept == null || kept.stale(DateTime.now())) {
      Future(refresh);
      return RatesState(rates: kept, loading: true);
    }
    _again(RateHistory.freshFor - DateTime.now().difference(kept.read));
    return RatesState(rates: kept);
  }

  void _again(Duration wait) {
    _next?.cancel();
    if (keepsFresh) _next = Timer(wait + const Duration(minutes: 1), refresh);
  }

  Future<void> refresh() async {
    if (!ref.mounted) return;
    final before = state.rates;
    state = RatesState(rates: before, loading: true);
    try {
      final rates = await fetchRates(reach);
      if (!ref.mounted) return;
      ref.read(uiPrefProvider).set(_kept, rates.toText());
      state = RatesState(rates: rates);
      _again(RateHistory.freshFor);
    } catch (e) {
      ErrorReporter.shown('exchange rates', e);
      if (!ref.mounted) return;
      state = RatesState(rates: before, failed: true);
      _again(const Duration(minutes: 14));
    }
  }
}
