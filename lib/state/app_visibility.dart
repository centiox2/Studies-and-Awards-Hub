import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the app's window can be seen: false while it is minimised or
/// hidden (or the phone app is in the background). Checks that only keep
/// what's on screen fresh pause while it's false, and catch up when it
/// turns true again.
///
/// A window that is showing but not focused counts as visible: someone
/// may be reading it beside another app.
final appVisibleProvider = NotifierProvider<AppVisibility, bool>(
  AppVisibility.new,
);

class AppVisibility extends Notifier<bool> {
  @override
  bool build() {
    final listener = AppLifecycleListener(
      onStateChange: (s) => state = visibleIn(s),
    );
    ref.onDispose(listener.dispose);
    final now = WidgetsBinding.instance.lifecycleState;
    return now == null || visibleIn(now);
  }

  static bool visibleIn(AppLifecycleState s) =>
      s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
}
