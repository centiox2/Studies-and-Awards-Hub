import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud/cloud_api.dart' show CloudException;

import 'app_diagnostic_log.dart';
import 'app_info.dart';
import 'closing.dart';
import 'usage/usage.dart';

/// Catches unexpected errors anywhere in the app and sends them online
/// (App insights › Errors), so they're seen before anyone has to report
/// them. The same error isn't sent twice in a session, and at most 20 a
/// session. What can't be sent yet (at start-up, before signing in, or with
/// no connection) waits on the device, with its time.
abstract final class ErrorReporter {
  /// Set by the app once it can reach the online database. Comes back with
  /// whether the report was taken; what wasn't waits ([sendWaiting]).
  static Future<bool> Function(Map<String, Object?> report)? send;

  static const _waitingKey = 'errors.waiting';
  static const _maxWaiting = 10;
  static const _maxWaitingContext = 4000;
  static Future<void> _queue = Future.value();

  /// The app standing still this long is reported.
  static const frozenAfter = Duration(seconds: 3);

  static final _sent = <String>{};
  static final _shown = Expando<bool>('shown');
  static const _maxPerSession = 20;

  /// Hooks Flutter's and the platform's error handlers (keeping the
  /// existing ones).
  static void install() {
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      previous?.call(details);
      // Layout overflows in release are cosmetic; still worth knowing.
      record(
        details.exception,
        details.stack,
        source: DiagnosticEvent.flutterError,
        where: details.context?.toDescription(),
      );
    };
    final platformPrevious = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      record(error, stack);
      return platformPrevious?.call(error, stack) ?? true;
    };
  }

  static void record(
    Object error,
    StackTrace? stack, {
    DiagnosticEvent source = DiagnosticEvent.unhandledError,
    String? where,
  }) {
    if (Closing.begun) return;
    final detail = AppDiagnosticLog.describeError(error, stack, where: where);
    AppDiagnosticLog.recordError(source, detail);
    final key = '${detail.message}|${detail.stack}';
    if (_sent.contains(key) || _sent.length >= _maxPerSession) return;
    _sent.add(key);
    Usage.crashed();
    _deliver({
      'message': detail.message,
      'stack': detail.stack,
      'version': AppInfo.version,
      'platform': AppInfo.platform,
      'source': source.name,
      'context': context(),
    });
  }

  /// The app stood still for [time] on the page that's open. Once a page a
  /// session.
  static void frozen(Duration time) {
    final page = AppDiagnosticLog.page;
    // (Starting up is heavy, and timed on its own.)
    if (page.isEmpty) return;
    final seconds = time.inSeconds;
    AppDiagnosticLog.recordTrail(DiagnosticEvent.frozen, '$seconds s');
    Usage.slow(seconds);
    final message = 'Stood still on $page';
    if (_sent.length >= _maxPerSession || !_sent.add(message)) return;
    _deliver({
      'message': message,
      'stack': '',
      'version': AppInfo.version,
      'platform': AppInfo.platform,
      'source': DiagnosticEvent.frozen.name,
      'context': context(),
    });
  }

  /// The run before this one, of [version], stopped without being closed;
  /// [trail] is the last of its log.
  static void endedUnexpectedly({
    required String version,
    required DateTime? at,
    required List<String> trail,
  }) {
    AppDiagnosticLog.recordTrail(DiagnosticEvent.ended, 'v$version');
    _deliver({
      'message': 'Closed unexpectedly',
      'stack': '',
      'version': version,
      'platform': AppInfo.platform,
      'source': DiagnosticEvent.ended.name,
      if (at != null) 'at': at.millisecondsSinceEpoch ~/ 1000,
      'context': [
        if (osVersion.isNotEmpty) 'system $osVersion',
        '',
        ...trail,
      ].join('\n'),
    });
  }

  static void _deliver(Map<String, Object?> report) {
    final s = send;
    unawaited(() async {
      var taken = false;
      if (s != null) {
        try {
          taken = await s(report);
        } catch (_) {}
      }
      if (!taken) await _keep(report);
    }());
  }

  /// One after the other, so none writes over another's.
  static Future<void> _inTurn(
    Future<void> Function(SharedPreferences prefs) work,
  ) => _queue = _queue.then((_) async {
    try {
      await work(await SharedPreferences.getInstance());
    } catch (_) {
      // Reporting must never be a problem of its own.
    }
  });

  static Future<void> _keep(Map<String, Object?> report) => _inTurn((
    prefs,
  ) async {
    final context = '${report['context'] ?? ''}';
    final all = [
      ...?prefs.getStringList(_waitingKey),
      jsonEncode({
        'at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ...report,
        // (The end of it: what came just before.)
        if (context.length > _maxWaitingContext)
          'context': context.substring(context.length - _maxWaitingContext),
      }),
    ];
    await prefs.setStringList(
      _waitingKey,
      all.length > _maxWaiting ? all.sublist(all.length - _maxWaiting) : all,
    );
  });

  /// Sends what waited on this device: once signed in, and when the
  /// connection is back.
  static Future<void> sendWaiting() => _inTurn((prefs) async {
    final s = send;
    final all = prefs.getStringList(_waitingKey);
    if (s == null || all == null || all.isEmpty) return;
    final left = [...all];
    for (final raw in all) {
      Map<String, Object?>? report;
      try {
        report = (jsonDecode(raw) as Map).cast<String, Object?>();
      } catch (_) {}
      try {
        if (report != null && !await s(report)) break;
      } catch (_) {
        break;
      }
      left.removeAt(0);
    }
    if (left.length == all.length) return;
    left.isEmpty
        ? await prefs.remove(_waitingKey)
        : await prefs.setStringList(_waitingKey, left);
  });

  /// Where it happened and what led to it: the session, page, window and
  /// system, then the last things done (keys and counts, nothing typed).
  static String context() {
    String screen = '';
    try {
      final view = WidgetsBinding.instance.platformDispatcher.implicitView;
      if (view != null) {
        final size = view.physicalSize / view.devicePixelRatio;
        screen =
            '${size.width.round()}×${size.height.round()} '
            '@${view.devicePixelRatio.toStringAsFixed(2)}x';
      }
    } catch (_) {}
    return [
      'session ${AppDiagnosticLog.session} · page '
          '${AppDiagnosticLog.page.isEmpty ? '?' : AppDiagnosticLog.page}'
          '${screen.isEmpty ? '' : ' · window $screen'}',
      if (osVersion.isNotEmpty) 'system $osVersion',
      '',
      ...AppDiagnosticLog.trail(),
    ].join('\n');
  }

  /// The operating system and its version (set at start-up on devices).
  static String osVersion = '';

  /// An error someone was shown at [where] (a failed save, say). Every one
  /// goes in the log on this device; one that's a fault in the app rather
  /// than the connection or a refusal from the server is also reported
  /// like a crash.
  static void shown(String where, Object error, [StackTrace? stack]) {
    try {
      if (_shown[error] == true) return;
      _shown[error] = true;
    } catch (_) {}
    AppDiagnosticLog.noteShown(where, error);
    Usage.problem();
    if (isAppFault(error)) {
      record(
        error,
        stack ?? StackTrace.current,
        source: DiagnosticEvent.handled,
      );
    }
  }

  /// A mistake in the app itself (a wrong type, a missing value…), as
  /// opposed to no connection or the server saying no.
  static bool isAppFault(Object error) =>
      error is! CloudException &&
      (error is TypeError ||
          error is StateError ||
          error is ArgumentError ||
          error is RangeError ||
          error is NoSuchMethodError ||
          error is UnsupportedError ||
          error is AssertionError ||
          error is FormatException);

  @visibleForTesting
  static void reset() {
    _sent.clear();
    _queue = Future.value();
  }
}
