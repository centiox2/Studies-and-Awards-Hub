import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// A drag that wins at once, over any scrolling around it.
class TakeDrag extends OneSequenceGestureRecognizer {
  void Function(Offset at)? onStart;
  void Function(Offset by, Offset at)? onMove;
  VoidCallback? onEnd;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
    onStart?.call(event.localPosition);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      onMove?.call(event.localDelta, event.localPosition);
    }
    if (event is PointerUpEvent || event is PointerCancelEvent) onEnd?.call();
    stopTrackingIfPointerNoLongerDown(event);
  }

  @override
  String get debugDescription => 'take drag';

  @override
  void didStopTrackingLastPointer(int pointer) {}
}

/// Hands every drag that starts on [child] over, whatever scrolls round it.
class DragBox extends StatelessWidget {
  const DragBox({
    super.key,
    required this.child,
    this.onStart,
    this.onMove,
    this.onEnd,
    this.behavior = HitTestBehavior.opaque,
  });

  final Widget child;
  final void Function(Offset at)? onStart;
  final void Function(Offset by, Offset at)? onMove;
  final VoidCallback? onEnd;
  final HitTestBehavior behavior;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: behavior,
    gestures: {
      TakeDrag: GestureRecognizerFactoryWithHandlers<TakeDrag>(
        TakeDrag.new,
        (r) => r
          ..onStart = onStart
          ..onMove = onMove
          ..onEnd = onEnd,
      ),
    },
    child: child,
  );
}
