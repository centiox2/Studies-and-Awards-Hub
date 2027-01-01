import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';

/// A box to find something in what's on the page. The same everywhere: a
/// cross (or Escape) empties it, and the phone's keyboard has a search key.
/// Escape in an empty one does what it does elsewhere (closes the window).
class SearchField extends StatelessWidget {
  const SearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.clearKey,
    this.autofocus = false,
    this.enabled,
    this.dense = true,
    this.iconBox,
    this.searching,
    this.style,
  });

  final TextEditingController controller;
  final String hint;

  /// Told as it's typed, and (with nothing) when it's emptied.
  final ValueChanged<String> onChanged;

  /// Enter, or the keyboard's search key.
  final ValueChanged<String>? onSubmitted;

  /// In place of [onChanged] when it's emptied.
  final VoidCallback? onClear;
  final Key? clearKey;
  final bool autofocus;
  final bool? enabled;
  final bool dense;

  /// Room for its icons where it's as high as the buttons beside it.
  final BoxConstraints? iconBox;

  /// Shown in place of the cross while it's looked for online.
  final Widget? searching;
  final TextStyle? style;

  bool _clear() {
    if (controller.text.isEmpty) return false;
    controller.clear();
    final clear = onClear;
    clear == null ? onChanged('') : clear();
    return true;
  }

  @override
  Widget build(BuildContext context) => OnEscape(
    _clear,
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) => TextField(
        controller: controller,
        autofocus: autofocus,
        enabled: enabled,
        style: style,
        // Names and codes: the keyboard mustn't put them "right".
        autocorrect: false,
        textInputAction: TextInputAction.search,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        decoration: InputDecoration(
          isDense: dense,
          hintText: tr(hint),
          prefixIcon: const Icon(AppIcons.search, size: 18),
          prefixIconConstraints: iconBox,
          suffixIconConstraints: iconBox,
          suffixIcon:
              searching ??
              (controller.text.isEmpty || enabled == false
                  ? null
                  : IconButton(
                      key: clearKey,
                      tooltip: tr('Clear'),
                      visualDensity: iconBox == null
                          ? null
                          : VisualDensity.compact,
                      icon: const Icon(AppIcons.close, size: 16),
                      onPressed: _clear,
                    )),
        ),
      ),
    ),
  );
}

/// Escape while something in [child] is being typed in. [does] says whether
/// it did anything; if not, Escape goes on (to the window, which closes).
class OnEscape extends StatelessWidget {
  const OnEscape(this.does, {super.key, required this.child});

  final bool Function() does;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onKeyEvent: (_, event) =>
        event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape &&
            does()
        ? KeyEventResult.handled
        : KeyEventResult.ignored,
    child: child,
  );
}
