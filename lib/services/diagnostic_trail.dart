import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'app_diagnostic_log.dart';
import 'device_facts.dart';
import 'error_reporter.dart';
import 'usage/usage.dart';

/// What someone did just before a problem, kept in the diagnostic log:
/// the keyed controls they pressed (the key only, never words on screen
/// or anything typed), the dialogs, menus and pages that opened and
/// closed, and stretches of slow drawing (stutter) on a page.
abstract final class DiagnosticTrail {
  static bool _installed = false;

  /// A frame slower than this to draw counts as slow.
  static const slowFrame = Duration(milliseconds: 200);

  static int _slow = 0;
  static int _worstMs = 0;
  static String _slowPage = '';
  static Timer? _slowTimer;

  /// Where each pointer went down, and what was under it then (before the
  /// press changes the screen); a tap lifts close to where it went down.
  static final _down = <int, (Offset, Set<RenderObject>)>{};

  static void install() {
    if (_installed) return;
    _installed = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    SchedulerBinding.instance.addTimingsCallback(_timings);
  }

  static void _pointer(PointerEvent event) {
    try {
      Usage.touch();
      if (event is PointerDownEvent) {
        _down[event.pointer] = (
          event.position,
          _hitAt(event.position, event.viewId),
        );
      } else if (event is PointerUpEvent) {
        final down = _down.remove(event.pointer);
        if (down == null || (event.position - down.$1).distance > 18) return;
        // Only for a tap, and before the next frame rebuilds anything.
        final key = _keyIn(down.$2);
        if (key != null) {
          AppDiagnosticLog.recordTrail(DiagnosticEvent.tapped, key);
          Usage.tap(key);
        }
      } else if (event is PointerCancelEvent) {
        _down.remove(event.pointer);
      }
    } catch (_) {
      // The trail must never get in the way of the app.
    }
  }

  /// What's under [position] (cheap: the hit test the tap does anyway).
  static Set<RenderObject> _hitAt(Offset position, [int? viewId]) {
    final binding = WidgetsBinding.instance;
    final result = HitTestResult();
    final view = viewId ?? binding.platformDispatcher.implicitView?.viewId;
    if (view == null) return const {};
    binding.hitTestInView(result, position, view);
    return {
      for (final entry in result.path)
        if (entry.target case final RenderObject r) r,
    };
  }

  /// The most specific keyed widget under [position] whose key is safe
  /// to keep, or null.
  @visibleForTesting
  static String? keyAt(Offset position, [int? viewId]) =>
      _keyIn(_hitAt(position, viewId));

  static String? _keyIn(Set<RenderObject> hit) {
    if (hit.isEmpty) return null;
    String? found;
    var foundDepth = -1;
    void visit(Element e, int depth) {
      // A page kept behind this one: nothing on it can be pressed.
      if (e.widget case Offstage(offstage: true)) return;
      final key = e.widget.key;
      if (key is ValueKey<String> &&
          depth > foundDepth &&
          e.renderObject != null &&
          hit.contains(e.renderObject)) {
        final safe = AppDiagnosticLog.safeKey(key.value);
        if (safe != null) {
          found = safe;
          foundDepth = depth;
        }
      }
      e.visitChildren((c) => visit(c, depth + 1));
    }

    final root = WidgetsBinding.instance.rootElement;
    if (root != null) visit(root, 0);
    return found;
  }

  static void _timings(List<FrameTiming> timings) {
    DeviceFacts.count(timings);
    for (final t in timings) {
      // (Its own work, not the wait for the screen: a computer that slept
      // isn't an app that stood still.)
      final work = t.buildDuration + t.rasterDuration;
      if (work >= ErrorReporter.frozenAfter) ErrorReporter.frozen(work);
      final ms = t.totalSpan.inMilliseconds;
      if (ms < slowFrame.inMilliseconds) continue;
      if (_slow > 0 && _slowPage != AppDiagnosticLog.page) _flushSlow();
      _slowPage = AppDiagnosticLog.page;
      _slow++;
      if (ms > _worstMs) _worstMs = ms;
      _slowTimer ??= Timer(const Duration(seconds: 30), _flushSlow);
    }
  }

  static void _flushSlow() {
    _slowTimer?.cancel();
    _slowTimer = null;
    if (_slow == 0) return;
    AppDiagnosticLog.recordTrail(
      DiagnosticEvent.slowFrames,
      '$_slow over ${slowFrame.inMilliseconds} ms · worst $_worstMs ms'
      '${_slowPage.isEmpty ? '' : ' · on $_slowPage'}',
    );
    _slow = 0;
    _worstMs = 0;
  }
}

/// Logs dialogs, menus, sheets and pages opening and closing (their kind,
/// or their name when they have a safe one).
class DiagnosticRouteObserver extends NavigatorObserver {
  static String _name(Route<dynamic> route) {
    final named = route.settings.name;
    if (named != null && AppDiagnosticLog.safeKey(named) != null) {
      return named;
    }
    return route.runtimeType.toString().split('<').first;
  }

  /// What kind of thing it is, for [Usage].
  static String _kind(Route<dynamic> route) => switch (route) {
    PopupRoute(:final runtimeType) => switch ('$runtimeType') {
      final t when t.contains('Menu') => 'menu',
      final t when t.contains('Sheet') => 'sheet',
      _ => 'window',
    },
    _ => 'page',
  };

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) return; // the app's first page
    AppDiagnosticLog.recordTrail(DiagnosticEvent.routeOpened, _name(route));
    Usage.opened(_kind(route));
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppDiagnosticLog.recordTrail(DiagnosticEvent.routeClosed, _name(route));
    Usage.closed(_kind(route));
  }
}
