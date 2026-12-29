import 'package:flutter/material.dart';

import 'numeric_field.dart';

/// Words typed into a field of a page and still there: perhaps not saved.
/// Restarting to update asks before closing over them.
///
/// Fields remember what they held when first used. Searches don't count,
/// nor the weekly numbers, which save with every key.
abstract final class TypedText {
  static final _before = <EditableTextState, String>{};
  static bool _watching = false;

  /// Set going by main() on Windows and Android, where updating closes the
  /// app.
  static void watch() {
    if (_watching) return;
    _watching = true;
    FocusManager.instance.addListener(_focused);
  }

  @visibleForTesting
  static void stop() {
    _watching = false;
    FocusManager.instance.removeListener(_focused);
    _before.clear();
  }

  static void _focused() {
    _before.removeWhere((field, _) => !field.mounted);
    final field = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    if (field == null || field.widget.readOnly) return;
    _before.putIfAbsent(field, () => field.textEditingValue.text);
  }

  static bool get waiting => _before.entries.any((e) {
    final field = e.key;
    return field.mounted &&
        field.textEditingValue.text != e.value &&
        !_saves(field.context);
  });

  static bool _saves(BuildContext context) =>
      context.findAncestorWidgetOfExactType<NumericField>() != null ||
      (context
              .findAncestorWidgetOfExactType<InputDecorator>()
              ?.decoration
              .hintText
              ?.startsWith(RegExp('Search|Find')) ??
          false);
}
