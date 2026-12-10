import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

import 'cloud/cloud_api.dart' show CloudException;

import 'app_diagnostic_log.dart';
import 'app_info.dart';

/// Catches unexpected errors anywhere in the app and sends them online
/// (Settings › Problems), so they're seen before anyone has to report them.
/// The same error isn't sent twice in a session, and at most 20 a session.
abstract final class ErrorReporter {
  /// Set by the app once it can reach the online database.
  static Future<void> Function(Map<String, Object?> report)? send;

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
    final detail = AppDiagnosticLog.describeError(error, stack, where: where);
    AppDiagnosticLog.recordError(source, detail);
    final key = '${detail.message}|${detail.stack}';
    if (_sent.contains(key) || _sent.length >= _maxPerSession) return;
    _sent.add(key);
    final s = send;
    if (s == null) return;
    unawaited(
      Future<void>.sync(
        () => s({
          'message': detail.message,
          'stack': detail.stack,
          'version': AppInfo.version,
          'platform': AppInfo.platform,
          'source': source.name,
          'context': context(),
        }),
      ).catchError((Object _) {}),
    );
  }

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
  static void reset() => _sent.clear();
}
