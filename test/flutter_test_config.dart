import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:client_tracker/repositories/auth_repository.dart';
import 'package:client_tracker/screens/revenue/scan_payments.dart';
import 'package:client_tracker/services/backup_service.dart';
import 'package:client_tracker/services/exchange_rates.dart';

/// Runs before every test file. Nothing here answers the clipboard plugin,
/// so pasting on Revenue sees an empty clipboard on every computer (on
/// Windows the real plugin call would never return in a test).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  clipboardPhotos = const EmptyClipboard();
  // A background worker never finishes on the tests' simulated clock.
  AuthRepository.hashOffScreen = false;
  BackupService.offScreen = false;
  // No network in tests; the rates are made up.
  RatesNotifier.keepsFresh = false;
  fetchRates = (reach) async => testRates(reach);
  await testMain();
}

/// 1 US dollar in each currency now: 130 shillings, .8 of a pound… Before, a
/// day at a time (a week at a time for five years), it moved up and down.
RateHistory testRates(RateReach reach, {DateTime? read}) {
  const now = {
    Money.kes: 130.0,
    Money.aud: 1.6,
    Money.gbp: .8,
    Money.eur: .9,
    Money.nzd: 1.75,
    Money.cad: 1.4,
  };
  final at = read ?? DateTime.now();
  final last = DateTime.utc(2027, 1, 4);
  final step = reach == RateReach.years ? 7 : 1;
  final n = reach.back.inDays ~/ step;
  return RateHistory(
    [for (var i = n; i >= 0; i--) last.subtract(Duration(days: i * step))],
    {
      for (final MapEntry(key: m, value: r) in now.entries)
        m: [
          for (var i = n; i >= 0; i--)
            r *
                (1 +
                    .03 * math.sin(i * step / 40) * (m.index + 1) / 3 +
                    (i == 0 ? 0 : .004 * math.sin(i * 1.7 + m.index))),
        ],
    },
    read: at,
  );
}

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
