import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Enter (a newline typed) adds; a pasted list of lines adds one item per
/// line. The line never keeps a newline itself.
class LinesFormatter extends TextInputFormatter {
  LinesFormatter({required this.onEnter, required this.onLines});

  final VoidCallback onEnter;
  final ValueChanged<List<String>> onLines;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text.replaceAll('\r', '');
    if (!text.contains('\n')) return newValue;
    final lines = [
      for (final l in text.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    final typedNewline =
        text.length == oldValue.text.length + 1 &&
        text.replaceFirst('\n', '') == oldValue.text;
    if (typedNewline) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onEnter());
      return oldValue;
    }
    if (lines.length <= 1) {
      final one = lines.isEmpty ? '' : lines.single;
      return TextEditingValue(
        text: one,
        selection: TextSelection.collapsed(offset: one.length),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => onLines(lines));
    return TextEditingValue.empty;
  }
}
