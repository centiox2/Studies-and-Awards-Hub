import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';

/// Keeps [child] over the phone's keyboard, without laying it out at every
/// step of the keyboard's way (long conversations were behind it, and it
/// showed). While the keyboard moves the child is only moved with it, as a
/// picture; once it's there the child gets the room that's left.
///
/// For something that starts from the bottom (a conversation, with its
/// newest message and the box under it), so that both look the same. With
/// [moves] off it only gets the new room, once the keyboard is there: for a
/// list that starts from the top.
///
/// What's around it mustn't make room for the keyboard too
/// (`PhonePageRoute(steady: true)`, `resizeToAvoidBottomInset: false`).
class KeyboardLift extends StatefulWidget {
  const KeyboardLift({super.key, this.moves = true, required this.child});

  final bool moves;
  final Widget child;

  /// Still for this long: it's there.
  static const settled = Duration(milliseconds: 110);

  @override
  State<KeyboardLift> createState() => _KeyboardLiftState();
}

class _KeyboardLiftState extends State<KeyboardLift>
    with WidgetsBindingObserver {
  /// How far it's moved up now, and the room it leaves when it's not.
  final _shift = ValueNotifier<double>(0);
  double _room = 0;
  Timer? _still;
  double? _keyboard;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_keyboard != null) return;
    // Made while there's a keyboard: its place is known after this frame.
    _keyboard = _now;
    if (_now > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _settle());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _still?.cancel();
    _shift.dispose();
    super.dispose();
  }

  double get _now {
    final view = View.of(context);
    return view.viewInsets.bottom / view.devicePixelRatio;
  }

  /// How much of this the keyboard covers.
  double get _covered {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return _now;
    final view = View.of(context);
    final below =
        view.physicalSize.height / view.devicePixelRatio -
        box.localToGlobal(Offset(0, box.size.height)).dy;
    return max(0, _now - max(0, below)).clamp(0, box.size.height).toDouble();
  }

  @override
  void didChangeMetrics() {
    if (!mounted || _now == _keyboard) return;
    _keyboard = _now;
    _still?.cancel();
    _still = Timer(KeyboardLift.settled, _settle);
    if (!widget.moves) return;
    // All of its height again, moved up by as much: the same to look at.
    if (_room != 0) setState(() => _room = 0);
    _shift.value = _covered;
  }

  void _settle() {
    if (!mounted) return;
    final covered = _covered;
    _shift.value = 0;
    if (covered != _room) setState(() => _room = covered);
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: ValueListenableBuilder(
      valueListenable: _shift,
      builder: (_, by, child) =>
          Transform.translate(offset: Offset(0, -by), child: child),
      child: RepaintBoundary(
        child: Padding(
          padding: EdgeInsets.only(bottom: _room),
          child: widget.child,
        ),
      ),
    ),
  );
}
