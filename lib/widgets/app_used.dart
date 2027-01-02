import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Whether someone used the app a moment ago: moved the mouse over it,
/// touched it or typed. False after [after] without any of it, also while
/// the window is in front: what moves by itself (Home's clocks, the news'
/// slideshow) then stands still, so a computer left alone with the app open
/// has nothing to draw. The first movement sets it off again.
///
/// Each widget that moves has its own, and lets it go with itself.
class AppUsed extends ValueNotifier<bool> {
  AppUsed() : super(true) {
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    HardwareKeyboard.instance.addHandler(_key);
    _wait();
  }

  static const after = Duration(minutes: 1);

  Timer? _timer;

  /// Used since [_timer] was set. (The timer isn't set anew at each
  /// movement of the mouse: there are hundreds a second.)
  bool _since = false;

  void _wait() {
    _since = false;
    _timer = Timer(after, () => _since ? _wait() : value = false);
  }

  void _pointer(PointerEvent e) {
    // (The window coming and going under a mouse that lies still.)
    if (e is! PointerAddedEvent && e is! PointerRemovedEvent) _used();
  }

  bool _key(KeyEvent _) {
    _used();
    return false;
  }

  void _used() {
    _since = true;
    if (value) return;
    _wait();
    value = true;
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    HardwareKeyboard.instance.removeHandler(_key);
    _timer?.cancel();
    super.dispose();
  }
}
