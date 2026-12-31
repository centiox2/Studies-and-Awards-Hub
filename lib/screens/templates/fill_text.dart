import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../design/tone.dart';
import '../../services/message_templates.dart';

/// A message made from a template: what the app filled in is tinted blue,
/// what's still to be filled in yellow.
class FillController extends TextEditingController {
  List<(int, int)> _filled = const [];

  List<RegExpMatch> get blanks => templateBlank.allMatches(text).toList();

  void fill(String body, Map<String, String> fills) {
    final made = fillTemplate(body, fills);
    value = TextEditingValue(
      text: made.text,
      selection: TextSelection.collapsed(offset: made.text.length),
    );
    _filled = made.filled;
    notifyListeners();
  }

  /// Chooses the next one to fill in after the cursor (or the first), so
  /// what's typed takes its place. False: none left.
  bool toNextBlank() {
    final all = blanks;
    if (all.isEmpty) return false;
    final at = selection.isValid ? selection.end : 0;
    final next = all.where((m) => m.start >= at).firstOrNull ?? all.first;
    selection = TextSelection(baseOffset: next.start, extentOffset: next.end);
    return true;
  }

  /// Pressed inside one: all of it is chosen.
  void chooseBlankHere() {
    if (!selection.isValid || !selection.isCollapsed) return;
    final at = selection.baseOffset;
    for (final m in blanks) {
      if (m.start < at && at < m.end) {
        selection = TextSelection(baseOffset: m.start, extentOffset: m.end);
        return;
      }
    }
  }

  /// The tints move along with what's typed before them; one that's typed
  /// into is no longer the app's.
  @override
  set value(TextEditingValue now) {
    final before = text;
    if (_filled.isNotEmpty && now.text != before) {
      final after = now.text;
      final least = before.length < after.length ? before.length : after.length;
      var head = 0;
      while (head < least &&
          before.codeUnitAt(head) == after.codeUnitAt(head)) {
        head++;
      }
      var tail = 0;
      while (tail < least - head &&
          before.codeUnitAt(before.length - 1 - tail) ==
              after.codeUnitAt(after.length - 1 - tail)) {
        tail++;
      }
      final by = after.length - before.length;
      _filled = [
        for (final (start, end) in _filled)
          if (end <= head)
            (start, end)
          else if (start >= before.length - tail)
            (start + by, end + by),
      ];
    }
    super.value = now;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    // (Drawn plainly for the moment a phone's keyboard makes a word.)
    if (withComposing && value.isComposingRangeValid) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final c = context.clarity;
    final parts = [
      for (final (start, end) in _filled) (start, end, c.tone(Tone.blue)),
      for (final m in blanks) (m.start, m.end, c.tone(Tone.amber)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final spans = <TextSpan>[];
    var at = 0;
    for (final (start, end, look) in parts) {
      if (start < at || end > text.length) continue;
      if (start > at) spans.add(TextSpan(text: text.substring(at, start)));
      spans.add(
        TextSpan(
          text: text.substring(start, end),
          style: TextStyle(color: look.fg, backgroundColor: look.bg),
        ),
      );
      at = end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }
}
