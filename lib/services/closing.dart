import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'app_diagnostic_log.dart';

/// Letting go of everything when the app is closed, one step after the
/// other. Whatever goes wrong in one, the next still runs and the app still
/// ends: Windows takes back what was left.
abstract final class Closing {
  /// Set by main(), in the order they're done.
  static List<FutureOr<void> Function()> steps = const [];

  /// A step that hangs doesn't keep the app open.
  static const longest = Duration(seconds: 2);

  /// Everything is being let go of: an error now (a timer that finds the
  /// database closed, say) is nobody's problem.
  static bool get begun => _begun;
  static bool _begun = false;

  @visibleForTesting
  static void again() => _begun = false;

  static Future<void> run() async {
    if (_begun) return;
    _begun = true;
    for (final step in steps) {
      try {
        await Future.sync(step).timeout(longest);
      } catch (e, s) {
        AppDiagnosticLog.noteHandled('closing', e, s);
      }
    }
    // (Last, with anything that went wrong.)
    try {
      AppDiagnosticLog.flushRoutine();
      await AppDiagnosticLog.flush().timeout(longest);
    } catch (_) {}
  }
}
