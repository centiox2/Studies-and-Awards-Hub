import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Spelling in the app's writing fields (task titles and details,
/// comments, notes): misspelled words get a red wavy underline, and a
/// right-click (or long press) on one offers corrections.
///
/// Windows: its own spell checker (as in Word and Edge), over the
/// "sahub/spell" channel (windows/runner/spell_check.cpp). Android: the
/// phone's spell checker. Elsewhere, and in tests: off.
class AppSpellCheck {
  AppSpellCheck._();

  /// Set in main() on Windows and Android.
  static bool enabled = false;

  static const _channel = MethodChannel('sahub/spell');

  static final _windows = WindowsSpellCheckService(_channel);

  /// For a text field's spellCheckConfiguration (null: off).
  static SpellCheckConfiguration? get configuration {
    if (!enabled || kIsWeb) return null;
    return switch (defaultTargetPlatform) {
      TargetPlatform.windows => SpellCheckConfiguration(
        spellCheckService: _windows,
        misspelledTextStyle: TextField.materialMisspelledTextStyle,
      ),
      TargetPlatform.android => const SpellCheckConfiguration(
        misspelledTextStyle: TextField.materialMisspelledTextStyle,
      ),
      _ => null,
    };
  }
}

/// Words the checker shouldn't flag: @mentions, links, e-mail addresses,
/// #123 task numbers.
final _skip = RegExp(r'(@[\w.\-]+|https?://\S+|www\.\S+|\S+@\S+\.\S+|#\d+)');

/// Asks Windows' spell checker about [text].
class WindowsSpellCheckService implements SpellCheckService {
  WindowsSpellCheckService(this._channel);

  final MethodChannel _channel;

  /// Off for good after the checker isn't there (an older Windows).
  bool _missing = false;

  @override
  Future<List<SuggestionSpan>?> fetchSpellCheckSuggestions(
    Locale locale,
    String text,
  ) async {
    if (_missing || text.trim().isEmpty) return const [];
    final List<Object?>? found;
    try {
      found = await _channel.invokeListMethod<Object?>('check', {
        'text': text,
        'language': ui.PlatformDispatcher.instance.locale.toLanguageTag(),
      });
    } on MissingPluginException {
      _missing = true;
      return const [];
    } on PlatformException {
      return const [];
    }
    final skipped = [for (final m in _skip.allMatches(text)) (m.start, m.end)];
    bool inSkipped(int start, int end) =>
        skipped.any((r) => start < r.$2 && end > r.$1);
    return [
      for (final f in found ?? const <Object?>[])
        if (f is Map &&
            f['start'] is int &&
            f['end'] is int &&
            (f['end'] as int) <= text.length &&
            !inSkipped(f['start'] as int, f['end'] as int))
          SuggestionSpan(
            TextRange(start: f['start'] as int, end: f['end'] as int),
            [
              for (final s in (f['suggestions'] as List?) ?? const [])
                if (s is String && s.isNotEmpty) s,
            ],
          ),
    ];
  }
}

/// A writing field's right-click menu: the corrections for the misspelled
/// word under the cursor first, then Cut, Copy, Paste and Select all.
Widget spellCheckMenu(BuildContext context, EditableTextState field) {
  final value = field.currentTextEditingValue;
  final span = AppSpellCheck.enabled && value.selection.isValid
      ? field.findSuggestionSpanAtCursorIndex(value.selection.baseOffset)
      : null;
  final fixes = <ContextMenuButtonItem>[
    for (final s in span?.suggestions.take(5) ?? const <String>[])
      ContextMenuButtonItem(
        label: s,
        onPressed: () {
          final range = span!.range;
          field.userUpdateTextEditingValue(
            value.copyWith(
              text: value.text.replaceRange(range.start, range.end, s),
              selection: TextSelection.collapsed(
                offset: range.start + s.length,
              ),
              composing: TextRange.empty,
            ),
            SelectionChangedCause.toolbar,
          );
          field.hideToolbar();
        },
      ),
  ];
  return AdaptiveTextSelectionToolbar.buttonItems(
    anchors: field.contextMenuAnchors,
    buttonItems: [...fixes, ...field.contextMenuButtonItems],
  );
}
