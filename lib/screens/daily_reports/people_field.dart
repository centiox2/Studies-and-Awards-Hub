import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';
import 'report_style.dart';

/// People chosen for something (helpers on a task): a chip for each, and
/// a field that suggests names as you type.
class PeopleField extends StatefulWidget {
  const PeopleField({
    super.key,
    required this.people,
    required this.chosen,
    required this.onChanged,
    this.enabled = true,
    this.keyPrefix = 'people',
    this.hint = 'Add someone',
    this.max = 10,
  });

  /// Who can be chosen.
  final List<MentionPerson> people;

  /// Who is chosen, in order.
  final List<MentionPerson> chosen;
  final ValueChanged<List<MentionPerson>> onChanged;
  final bool enabled;

  /// The field is `<keyPrefix>-field`, each suggestion
  /// `<keyPrefix>-option-<id>`, each chip `<keyPrefix>-chip-<id>`.
  final String keyPrefix;
  final String hint;
  final int max;

  @override
  State<PeopleField> createState() => _PeopleFieldState();
}

/// Makes a [RawAutocomplete] work out its options again, so tapping an
/// empty box lists everyone. It only does that when the text changes, so
/// the text is changed and put back (the last change is the one used).
void refreshAutocomplete(TextEditingController text) {
  final value = text.value;
  text.value = value.copyWith(text: '${value.text}\u200b');
  text.value = value;
}

class _PeopleFieldState extends State<PeopleField> {
  final _text = TextEditingController();
  late final _focus = FocusNode()..addListener(_focused);

  void _focused() {
    if (_focus.hasFocus) refreshAutocomplete(_text);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  List<MentionPerson> _matches(String query) {
    final q = query.trim().toLowerCase();
    final taken = {for (final p in widget.chosen) p.id};
    final starts = <MentionPerson>[];
    final inside = <MentionPerson>[];
    for (final p in widget.people) {
      if (taken.contains(p.id)) continue;
      final n = p.fullName.toLowerCase();
      if (q.isEmpty ||
          n.split(RegExp(r'\s+')).any((w) => w.startsWith(q)) ||
          p.username.startsWith(q)) {
        starts.add(p);
      } else if (n.contains(q)) {
        inside.add(p);
      }
    }
    return [...starts, ...inside].take(8).toList();
  }

  void _add(MentionPerson p) {
    widget.onChanged([...widget.chosen, p]);
    _text.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final full = widget.chosen.length >= widget.max;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.chosen.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final p in widget.chosen)
                InputChip(
                  key: ValueKey('${widget.keyPrefix}-chip-${p.id}'),
                  avatar: Initial(p.fullName, size: 22, dark: false),
                  label: Text(p.fullName),
                  labelStyle: theme.textTheme.bodyMedium?.copyWith(
                    color: c.text,
                    fontWeight: FontWeight.w500,
                  ),
                  backgroundColor: c.surface,
                  side: BorderSide(color: c.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Dt.rPill),
                  ),
                  visualDensity: VisualDensity.compact,
                  onDeleted: widget.enabled
                      ? () => widget.onChanged([
                          for (final x in widget.chosen)
                            if (x.id != p.id) x,
                        ])
                      : null,
                  deleteButtonTooltipMessage: 'Remove ${p.fullName}',
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (widget.enabled && !full)
          RawAutocomplete<MentionPerson>(
            textEditingController: _text,
            focusNode: _focus,
            optionsViewOpenDirection: OptionsViewOpenDirection.down,
            displayStringForOption: (p) => p.fullName,
            optionsBuilder: (value) =>
                _focus.hasFocus ? _matches(value.text) : const [],
            onSelected: _add,
            fieldViewBuilder: (context, controller, focus, onSubmit) =>
                TextField(
                  key: ValueKey('${widget.keyPrefix}-field'),
                  controller: controller,
                  focusNode: focus,
                  textCapitalization: TextCapitalization.words,
                  onTap: () => refreshAutocomplete(controller),
                  onSubmitted: (_) {
                    final m = _matches(controller.text);
                    if (controller.text.trim().isNotEmpty && m.isNotEmpty) {
                      _add(m.first);
                    }
                  },
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: widget.hint,
                    prefixIcon: const Icon(Icons.person_add_alt, size: 18),
                  ),
                ),
            optionsViewBuilder: (context, onSelected, options) {
              final list = options.toList();
              // Always under the field, so the names already chosen (shown
              // above it) stay in view.
              return Material(
                key: ValueKey('${widget.keyPrefix}-options'),
                color: c.surfaceRaised,
                elevation: 6,
                shadowColor: theme.colorScheme.shadow.withValues(alpha: .25),
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: c.border),
                  borderRadius: BorderRadius.circular(Dt.rMd),
                ),
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxHeight: 280,
                    maxWidth: 380,
                  ),
                  child: ListView.builder(
                    padding: const EdgeInsets.all(4),
                    shrinkWrap: true,
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final p = list[i];
                      final lit =
                          AutocompleteHighlightedOption.of(context) == i;
                      return InkWell(
                        key: ValueKey('${widget.keyPrefix}-option-${p.id}'),
                        borderRadius: BorderRadius.circular(Dt.rSm),
                        onTap: () => onSelected(p),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: lit ? c.selectedBg : null,
                            borderRadius: BorderRadius.circular(Dt.rSm),
                          ),
                          child: Row(
                            children: [
                              Initial(p.fullName, size: 24, dark: false),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  p.fullName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
