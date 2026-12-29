import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/app_theme.dart';
import '../../widgets/app_select.dart';

/// Fields beside each other where there's room.
class OptionFields extends StatelessWidget {
  const OptionFields(this.children, {super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final n = (box.maxWidth / (215 * scale)).floor().clamp(
        1,
        math.max(1, children.length),
      );
      final width = (box.maxWidth - gap * (n - 1)) / n;
      return Wrap(
        spacing: gap,
        children: [
          for (final f in children) SizedBox(width: width - .01, child: f),
        ],
      );
    },
  );
}

class OptionField extends StatelessWidget {
  const OptionField(this.label, this.child, {super.key});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 4),
        child,
      ],
    ),
  );
}

class OptionTick extends StatelessWidget {
  const OptionTick({
    super.key,
    required this.title,
    this.detail,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? detail;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      checked: value,
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(Dt.rMd),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              ExcludeSemantics(
                child: Checkbox(
                  value: value,
                  onChanged: (v) => onChanged(v ?? false),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.bodyMedium),
                    if (detail != null)
                      Text(detail!, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A whole number; what's out of range isn't taken and says so.
class NumberField extends StatefulWidget {
  const NumberField({
    super.key,
    required this.value,
    required this.from,
    required this.to,
    required this.onChanged,
  });

  final int value;
  final int from;
  final int to;
  final ValueChanged<int> onChanged;

  @override
  State<NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<NumberField> {
  late final _text = TextEditingController(text: '${widget.value}');
  bool _wrong = false;

  @override
  void didUpdateWidget(NumberField old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value && int.tryParse(_text.text) != widget.value) {
      _text.text = '${widget.value}';
      _wrong = false;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CheckedField(
    wrong: () => _wrong,
    child: TextField(
      controller: _text,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(5),
      ],
      decoration: InputDecoration(
        isDense: true,
        errorText: _wrong ? '${widget.from} to ${widget.to}' : null,
      ),
      onChanged: (v) {
        final n = int.tryParse(v);
        final ok = n != null && n >= widget.from && n <= widget.to;
        setState(() => _wrong = !ok);
        if (ok) widget.onChanged(n);
      },
    ),
  );
}

/// A field the page's [Form] asks before anything is made, so a refused
/// number doesn't quietly run with the one before it.
class CheckedField extends StatelessWidget {
  const CheckedField({super.key, required this.wrong, required this.child});
  final bool Function() wrong;
  final Widget child;

  @override
  Widget build(BuildContext context) => FormField<void>(
    validator: (_) => wrong() ? '' : null,
    builder: (_) => child,
  );
}

/// Words typed as an option; [value] may be changed from outside too.
class OptionText extends StatefulWidget {
  const OptionText({
    super.key,
    required this.value,
    required this.onChanged,
    this.hint,
    this.most = 80,
    this.wrong,
    this.suffix,
    this.hidden = false,
    this.password = false,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final String? hint;
  final int most;

  /// Why it can't be used, or null.
  final String? Function(String text)? wrong;
  final Widget? suffix;
  final bool hidden;
  final bool password;

  @override
  State<OptionText> createState() => _OptionTextState();
}

class _OptionTextState extends State<OptionText> {
  late final _text = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(OptionText old) {
    super.didUpdateWidget(old);
    if (widget.value != _text.text) _text.text = widget.value;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CheckedField(
    wrong: () => widget.wrong?.call(_text.text) != null,
    child: TextField(
      controller: _text,
      obscureText: widget.hidden,
      autocorrect: !widget.password,
      enableSuggestions: !widget.password,
      textCapitalization: widget.password
          ? TextCapitalization.none
          : TextCapitalization.sentences,
      inputFormatters: [LengthLimitingTextInputFormatter(widget.most)],
      decoration: InputDecoration(
        isDense: true,
        hintText: widget.hint,
        errorText: _text.text.isEmpty ? null : widget.wrong?.call(_text.text),
        suffixIcon: widget.suffix,
      ),
      onChanged: widget.onChanged,
    ),
  );
}

/// One of a few named choices.
class OptionSelect<T> extends StatelessWidget {
  const OptionSelect({
    super.key,
    required this.value,
    required this.values,
    required this.onChanged,
  });
  final T value;
  final List<(T, String)> values;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) => AppSelect<T>(
    value: value,
    isExpanded: true,
    decoration: const InputDecoration(isDense: true),
    items: [
      for (final (v, label) in values)
        DropdownMenuItem(
          value: v,
          child: Text(label, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: onChanged,
  );
}

/// Something to know about the tool, in its card.
class OptionNote extends StatelessWidget {
  const OptionNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );
}
