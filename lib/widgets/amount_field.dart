import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../design/app_theme.dart';

final _whole = NumberFormat('#,##0.##', 'en');

/// "1,482,840", "38.5"; nothing for 0 with [blank].
String amountText(double n, {bool blank = false}) =>
    blank && n == 0 ? '' : _whole.format(n);

/// What's typed in an amount's box; null when it's empty.
double? amountOf(String text) =>
    double.tryParse(text.replaceAll(RegExp('[^0-9.]'), ''));

/// Puts the commas in as an amount is typed; only figures, and one point
/// with two after it. The cursor stays after the figure it was after.
class AmountFormatter extends TextInputFormatter {
  const AmountFormatter({this.most = 9});

  /// Figures before the point.
  final int most;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue old,
    TextEditingValue now,
  ) {
    final kept = now.text.replaceAll(RegExp('[^0-9.]'), '');
    final point = kept.indexOf('.');
    var whole = point < 0 ? kept : kept.substring(0, point);
    var part = point < 0
        ? ''
        : '.${kept.substring(point + 1).replaceAll('.', '')}';
    whole = whole.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    if (whole.length > most) return old;
    if (part.length > 3) part = part.substring(0, 3);
    if (point >= 0 && whole.isEmpty) whole = '0';
    final out = StringBuffer();
    for (var i = 0; i < whole.length; i++) {
      if (i > 0 && (whole.length - i) % 3 == 0) out.write(',');
      out.write(whole[i]);
    }
    out.write(part);
    final text = '$out';
    // As many figures after the cursor as there were.
    final at = now.selection.isValid ? now.selection.end : now.text.length;
    final after = now.text
        .substring(at)
        .replaceAll(RegExp('[^0-9.]'), '')
        .length;
    var place = text.length, left = after;
    while (place > 0 && left > 0) {
      place--;
      if (text[place] != ',') left--;
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: place),
    );
  }
}

/// An amount in a row of figures: its currency in front, all of it chosen
/// when it's pressed, so typing takes its place.
class AmountField extends StatefulWidget {
  const AmountField({
    super.key,
    required this.value,
    required this.onChanged,
    required this.name,
    this.before,
    this.width = 148,
    this.enabled = true,
  });

  final double value;
  final ValueChanged<double> onChanged;

  /// What it's the amount of, for a screen reader.
  final String name;

  /// "KSh", "AUD".
  final String? before;

  /// Infinite: all the room there is.
  final double width;
  final bool enabled;

  @override
  State<AmountField> createState() => _AmountFieldState();
}

class _AmountFieldState extends State<AmountField> {
  late final _text = TextEditingController(
    text: amountText(widget.value, blank: true),
  );
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focused);
  }

  void _focused() {
    if (_focus.hasFocus) {
      _text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _text.text.length,
      );
    } else {
      // What's typed, not [AmountField.value]: that's still the old one
      // where whoever holds it doesn't build again for each figure.
      _text.text = amountText(amountOf(_text.text) ?? 0, blank: true);
    }
  }

  @override
  void didUpdateWidget(AmountField old) {
    super.didUpdateWidget(old);
    // Changed from elsewhere (not by what's typed here).
    if (widget.value != (amountOf(_text.text) ?? 0)) {
      _text.text = amountText(widget.value, blank: true);
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final sizes = context.sizes;
    final style = Dt.tab(sizes.isTouch ? AppText.fieldTouch : AppText.field)
        .copyWith(color: widget.enabled ? c.text : c.textMuted);
    return SizedBox(
      width: widget.width.isFinite
          ? MediaQuery.textScalerOf(context)
                .clamp(maxScaleFactor: 1.5)
                .scale(widget.width)
          : widget.width,
      child: Semantics(
        label: widget.name,
        child: TextField(
          controller: _text,
          focusNode: _focus,
          enabled: widget.enabled,
          style: style,
          textAlign: TextAlign.end,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: const [AmountFormatter()],
          textInputAction: TextInputAction.next,
          onChanged: (t) => widget.onChanged(amountOf(t) ?? 0),
          decoration: InputDecoration(
            hintText: '0',
            prefixIcon: widget.before == null
                ? null
                : Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: Dt.s12,
                      end: Dt.s4,
                    ),
                    child: Center(
                      widthFactor: 1,
                      child: Text(
                        widget.before!,
                        style: style.copyWith(color: c.textMuted),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
