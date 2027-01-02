import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// A phone's keyboard comes up in some twenty steps, and the page used to be
/// laid out again at each of them, with the text box jumping along. Under
/// this, the page hears of it once: when the keyboard is there (then the box
/// being typed in scrolls into view), and when it starts to go.
///
/// What has to go with the keyboard all the way is in a [RidesKeyboard] (a
/// page's buttons) or a [KeyboardRoom] (a small sheet). A conversation has its own (keyboard_lift.dart),
/// which asks the window itself.
class SteadyKeyboard extends StatefulWidget {
  const SteadyKeyboard({super.key, required this.child});

  final Widget child;

  /// No step for this long: it's there.
  static const settled = Duration(milliseconds: 60);

  /// It has come down this much of the way: it's going, not only a little
  /// lower without its row of suggestions.
  static const _going = .7;

  @override
  State<SteadyKeyboard> createState() => _SteadyKeyboardState();
}

class _SteadyKeyboardState extends State<SteadyKeyboard>
    with WidgetsBindingObserver {
  /// The keyboard's height as the page knows it, and as it is.
  double? _told;
  double _now = 0;
  Timer? _still;

  /// How much higher the keyboard is than the page knows.
  final _ahead = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _told ??= _now = _height;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _still?.cancel();
    _ahead.dispose();
    super.dispose();
  }

  double get _height {
    final view = View.of(context);
    return view.viewInsets.bottom / view.devicePixelRatio;
  }

  @override
  void didChangeMetrics() {
    if (!mounted || _height == _now) return;
    final told = _told ?? 0;
    _now = _height;
    _still?.cancel();
    if (_now == 0 || _now < told * SteadyKeyboard._going) {
      _tell(0);
    } else {
      _ahead.value = _now - told;
    }
    if (_now > 0) _still = Timer(SteadyKeyboard.settled, _settle);
  }

  void _settle() {
    if (!mounted) return;
    final more = _now > (_told ?? 0);
    _tell(_now);
    if (more) WidgetsBinding.instance.addPostFrameCallback((_) => _show());
  }

  void _tell(double height) {
    if (height != _told) setState(() => _told = height);
    _ahead.value = _now - height;
  }

  /// The text box being typed in, over the keyboard.
  void _show() {
    final field = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    if (field == null || !field.mounted) return;
    final box = field.renderEditable;
    final at = field.textEditingValue.selection;
    if (!box.attached || !box.hasSize) return;
    final rect = at.isValid
        ? box.getLocalRectForCaret(at.extent)
        : Offset.zero & box.size;
    box.showOnScreen(
      rect: field.widget.scrollPadding.inflateRect(rect),
      duration: MediaQuery.maybeDisableAnimationsOf(context) ?? false
          ? Duration.zero
          : const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final told = _told ?? 0;
    return _Ahead(
      by: _ahead,
      child: MediaQuery(
        data: mq.copyWith(
          viewInsets: mq.viewInsets.copyWith(bottom: told),
          padding: mq.padding.copyWith(
            bottom: max(0, mq.viewPadding.bottom - told),
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

class _Ahead extends InheritedWidget {
  const _Ahead({required this.by, required super.child});
  final ValueListenable<double> by;

  @override
  bool updateShouldNotify(_Ahead old) => by != old.by;
}

/// Room for the keyboard under a small sheet, which grows with it at every
/// step: only for a few things, which are quickly laid out.
class KeyboardRoom extends StatelessWidget {
  const KeyboardRoom({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final told = MediaQuery.viewInsetsOf(context).bottom;
    final by = context.dependOnInheritedWidgetOfExactType<_Ahead>()?.by;
    return ValueListenableBuilder(
      valueListenable: by ?? const AlwaysStoppedAnimation<double>(0),
      builder: (_, by, child) => Padding(
        padding: EdgeInsets.only(bottom: max(0, told + by)),
        child: child,
      ),
      child: child,
    );
  }
}

/// Something at the bottom that is over the keyboard (it makes room for
/// `MediaQuery.viewInsetsOf`): it's moved with the keyboard at every step,
/// as a picture, and laid out once.
class RidesKeyboard extends StatelessWidget {
  const RidesKeyboard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final by = context.dependOnInheritedWidgetOfExactType<_Ahead>()?.by;
    if (by == null) return child;
    return ValueListenableBuilder(
      valueListenable: by,
      builder: (_, by, child) =>
          Transform.translate(offset: Offset(0, -by), child: child),
      child: RepaintBoundary(child: child),
    );
  }
}
