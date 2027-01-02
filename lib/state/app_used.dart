import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether someone used the app a moment ago: moved the mouse over it,
/// touched it or typed. False after [AppUsed.after] without any of it, also
/// while the window is in front: what moves by itself (Home's clocks, the
/// news' slideshow) then stands still, so a computer left alone with the app
/// open has nothing to draw. The first movement sets it off again.
///
/// It only listens while something on screen asks.
final appUsedProvider = NotifierProvider.autoDispose<AppUsed, bool>(
  AppUsed.new,
);

class AppUsed extends Notifier<bool> {
  static const after = Duration(minutes: 1);

  Timer? _timer;

  /// Used since [_timer] was set. (The timer isn't set anew at each
  /// movement of the mouse: there are hundreds a second.)
  bool _since = false;

  @override
  bool build() {
    final pointers = GestureBinding.instance.pointerRouter;
    pointers.addGlobalRoute(_pointer);
    HardwareKeyboard.instance.addHandler(_key);
    ref.onDispose(() {
      pointers.removeGlobalRoute(_pointer);
      HardwareKeyboard.instance.removeHandler(_key);
      _timer?.cancel();
    });
    _wait();
    return true;
  }

  void _wait() {
    _since = false;
    _timer = Timer(after, () => _since ? _wait() : state = false);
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
    if (state) return;
    state = true;
    _wait();
  }
}
