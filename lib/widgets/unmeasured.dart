import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Lets a shrink-wrapped list sit inside a dialog that measures its content
/// before laying it out: asked for a size it hasn't got, it says nothing
/// (zero) rather than failing, and its parent's real constraints decide.
class Unmeasured extends SingleChildRenderObjectWidget {
  const Unmeasured({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => RenderUnmeasured();
}

class RenderUnmeasured extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => 0;

  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  double computeMaxIntrinsicHeight(double width) => 0;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.smallest;
}
