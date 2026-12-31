import 'dart:async';
import 'dart:typed_data';

import 'package:client_tracker/repositories/auth_repository.dart';
import 'package:client_tracker/screens/revenue/scan_payments.dart';
import 'package:client_tracker/services/exchange_rates.dart';

/// Runs before every test file. Nothing here answers the clipboard plugin,
/// so pasting on Revenue sees an empty clipboard on every computer (on
/// Windows the real plugin call would never return in a test).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  clipboardPhotos = const EmptyClipboard();
  // A background worker never finishes on the tests' simulated clock.
  AuthRepository.hashOffScreen = false;
  // No network in tests; the rates are made up.
  ExchangeRatesNotifier.keepsFresh = false;
  fetchExchangeRates = () async => testRates;
  await testMain();
}

/// 1 US dollar in each currency: 130 shillings, half a pound…
final testRates = ExchangeRates(
  const {
    Money.kes: 130,
    Money.aud: 1.6,
    Money.gbp: .8,
    Money.eur: .9,
    Money.nzd: 1.75,
    Money.cad: 1.4,
  },
  at: DateTime(2027, 1, 4, 3),
  next: DateTime(2100),
);

/// A clipboard with no photo on it.
class EmptyClipboard extends ClipboardPhotos {
  const EmptyClipboard({this.supported = false});

  @override
  final bool supported;

  @override
  Future<List<String>> files() async => const [];

  @override
  Future<Uint8List?> image() async => null;
}
