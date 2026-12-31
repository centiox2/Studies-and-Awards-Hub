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
}

/// What one US dollar is in each currency, and when that was so. (All
/// against one currency: any two are worked out from it.)
@immutable
class ExchangeRates {
  const ExchangeRates(this.perDollar, {required this.at, required this.next});

  final Map<Money, double> perDollar;

  /// When these rates were published.
  final DateTime at;

  /// When new ones are due.
  final DateTime next;

  /// How much of [to] one [from] is.
  double rate(Money from, Money to) => perDollar[to]! / perDollar[from]!;

  double convert(double amount, Money from, Money to) =>
      from == to ? amount : amount * rate(from, to);

  bool stale(DateTime now) => !now.isBefore(next);

  String toText() => jsonEncode({
    'at': at.toUtc().toIso8601String(),
    'next': next.toUtc().toIso8601String(),
    for (final e in perDollar.entries) e.key.code: e.value,
  });

  static ExchangeRates? fromText(String? text) {
    if (text == null) return null;
    try {
      final j = jsonDecode(text) as Map;
      return ExchangeRates(
        _rates(j),
        at: DateTime.parse(j['at'] as String).toLocal(),
        next: DateTime.parse(j['next'] as String).toLocal(),
      );
    } catch (_) {
      return null;
    }
  }

  /// As the rates' service answers. Throws when it isn't usable: a missing
  /// or impossible rate is worse than none.
  static ExchangeRates fromService(Object? body) {
    if (body is! Map || body['result'] != 'success' || body['rates'] is! Map) {
      throw const FormatException('not the rates');
    }
    DateTime stamp(String key) =>
        DateTime.fromMillisecondsSinceEpoch((body[key] as num).toInt() * 1000);
    return ExchangeRates(
      _rates(body['rates'] as Map),
      at: stamp('time_last_update_unix'),
      next: stamp('time_next_update_unix'),
    );
  }

  static Map<Money, double> _rates(Map<Object?, Object?> j) => {
    for (final m in Money.values)
      m: switch (j[m.code]) {
        final num n when n > 0 && n.isFinite => n.toDouble(),
        _ => throw FormatException('no rate for ${m.code}'),
      },
  };
}

/// Asks for the rates. (Only the rates: nothing about the office is sent.)
/// Tests give their own.
Future<ExchangeRates> Function() fetchExchangeRates = _fetch;

Future<ExchangeRates> _fetch() async {
  final answer = await http
      .get(Uri.https('open.er-api.com', '/v6/latest/USD'))
      .timeout(const Duration(seconds: 15));
  if (answer.statusCode != 200) {
    throw http.ClientException('rates ${answer.statusCode}');
  }
  return ExchangeRates.fromService(jsonDecode(answer.body));
}

class RatesState {
  const RatesState({this.rates, this.loading = false, this.failed = false});

  /// The newest known: also from another day, when there's no connection.
  final ExchangeRates? rates;
  final bool loading;

  /// The last try didn't work.
  final bool failed;
}

/// The rates while something shows them: at once what the device kept, then
/// today's; again when new ones are due.
final exchangeRatesProvider =
    NotifierProvider.autoDispose<ExchangeRatesNotifier, RatesState>(
      ExchangeRatesNotifier.new,
    );

class ExchangeRatesNotifier extends Notifier<RatesState> {
  static const _kept = 'exchange.rates';
  Timer? _next;

  /// Whether new ones are read by themselves when they're due (not in
  /// tests, where a waiting timer is a mistake).
  static bool keepsFresh = true;

  @override
  RatesState build() {
    ref.onDispose(() => _next?.cancel());
    final kept = ExchangeRates.fromText(ref.read(uiPrefProvider).get(_kept));
    if (kept == null || kept.stale(DateTime.now())) {
      Future(refresh);
      return RatesState(rates: kept, loading: true);
    }
    _again(kept.next);
    return RatesState(rates: kept);
  }

  void _again(DateTime at) {
    _next?.cancel();
    if (!keepsFresh) return;
    // A minute after they're due, and never more often than each quarter of
    // an hour (new ones that are late, or no connection).
    var wait = at.difference(DateTime.now()) + const Duration(minutes: 1);
    if (wait < const Duration(minutes: 15)) wait = const Duration(minutes: 15);
    _next = Timer(wait, refresh);
  }

  Future<void> refresh() async {
    if (!ref.mounted) return;
    final before = state.rates;
    state = RatesState(rates: before, loading: true);
    try {
      final rates = await fetchExchangeRates();
      if (!ref.mounted) return;
      ref.read(uiPrefProvider).set(_kept, rates.toText());
      state = RatesState(rates: rates);
      _again(rates.next);
    } catch (e) {
      ErrorReporter.shown('exchange rates', e);
      if (!ref.mounted) return;
      state = RatesState(rates: before, failed: true);
      _again(DateTime.now());
    }
  }
}
