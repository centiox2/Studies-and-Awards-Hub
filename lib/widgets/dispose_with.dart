import 'package:flutter/widgets.dart';

/// Disposes [notifier] (e.g. a dialog's text controller) when [child]
/// leaves the screen: after a dialog has finished closing, not when its
/// answer arrives (the closing dialog still shows the text field then).
class DisposeWith extends StatefulWidget {
  const DisposeWith({super.key, required this.notifier, required this.child});

  final ChangeNotifier notifier;
  final Widget child;

  @override
  State<DisposeWith> createState() => _DisposeWithState();
}

class _DisposeWithState extends State<DisposeWith> {
  @override
  void dispose() {
    widget.notifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
