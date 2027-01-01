import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';
import '../../widgets/panels.dart';
import '../../services/spell_check.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/fields.dart';

/// Settings › Business: the daily target, the revenue currency and what
/// payments can be for, edited together and saved with one button.
class BusinessSection extends ConsumerStatefulWidget {
  const BusinessSection({super.key});

  @override
  ConsumerState<BusinessSection> createState() => _BusinessSectionState();
}

class _BusinessSectionState extends ConsumerState<BusinessSection> {
  final _target = TextEditingController();
  final _currency = TextEditingController();
  final _newPurpose = TextEditingController();
  final _newPurposeFocus = FocusNode();
  List<String> _purposes = const [];
  String? _purposeError;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void dispose() {
    _target.dispose();
    _currency.dispose();
    _newPurpose.dispose();
    _newPurposeFocus.dispose();
    super.dispose();
  }

  /// What was saved when the fields were filled: only what differs from
  /// this was changed here.
  ({int? target, String currency, List<String> purposes}) _base = (
    target: null,
    currency: '',
    purposes: const [],
  );

  /// Puts the fields back to what's saved.
  void _reset() {
    _base = (
      target: ref.read(dailyTargetProvider),
      currency: ref.read(currencyProvider),
      purposes: ref.read(revenuePurposesProvider),
    );
    _target.text = ref.read(dailyTargetProvider)?.toString() ?? '';
    _currency.text = ref.read(currencyProvider);
    _purposes = [...ref.read(revenuePurposesProvider)];
    _newPurpose.clear();
    _purposeError = null;
  }

  int? get _targetValue {
    final v = int.tryParse(_target.text.trim());
    return v == null || v <= 0 ? null : v;
  }

  String get _currencyValue =>
      _currency.text.trim().isEmpty ? 'KSh' : _currency.text.trim();

  bool get _dirty =>
      _targetValue != _base.target ||
      _currencyValue != _base.currency ||
      !listEquals(_purposes, _base.purposes) ||
      _newPurpose.text.trim().isNotEmpty;

  /// Adds the typed purpose; false (and says why) when it can't be added.
  bool _addPurpose() {
    final p = _newPurpose.text.trim();
    if (p.isEmpty) return true;
    String? error;
    if (p.length > 40) {
      error = 'Keep it to 40 characters.';
    } else if (_purposes.any((x) => x.toLowerCase() == p.toLowerCase())) {
      error = '“$p” is already in the list.';
    }
    setState(() {
      _purposeError = error;
      if (error == null) {
        _purposes = [..._purposes, p];
        _newPurpose.clear();
      }
    });
    _newPurposeFocus.requestFocus();
    return error == null;
  }

  void _save() {
    // A purpose still in the box counts: nobody expects to lose it.
    if (!_addPurpose()) return;
    final actions = ref.read(appActionsProvider);
    // Only what was changed here: another admin's change to the rest stays.
    final (:target, :currency, :purposes) = _base;
    final newTarget = _targetValue;
    final newCurrency = _currencyValue;
    final newPurposes = _purposes;
    if (newTarget != target) actions.setDailyTarget(newTarget);
    if (newCurrency != currency) actions.setCurrency(newCurrency);
    if (!listEquals(newPurposes, purposes)) {
      actions.setRevenuePurposes(newPurposes);
    }
    setState(_reset);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Business settings saved')));
  }

  @override
  Widget build(BuildContext context) {
    // Saved elsewhere (another device, a restore): show it, unless edited.
    void savedElsewhere() {
      final same =
          ref.read(dailyTargetProvider) == _base.target &&
          ref.read(currencyProvider) == _base.currency &&
          listEquals(ref.read(revenuePurposesProvider), _base.purposes);
      if (!same && !_dirty) setState(_reset);
    }

    ref.listen(dailyTargetProvider, (_, _) => savedElsewhere());
    ref.listen(currencyProvider, (_, _) => savedElsewhere());
    ref.listen(revenuePurposesProvider, (_, _) => savedElsewhere());
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      height: 1.45,
    );
    final dirty = _dirty;
    Widget field(String label, String help, Widget input) => Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.titleSmall),
          const SizedBox(height: 2),
          Text(help, style: muted),
          const SizedBox(height: 8),
          input,
        ],
      ),
    );
    return AppPanel(
      key: const ValueKey('business-section'),
      title: 'Targets and money',
      icon: Icons.storefront_outlined,
      trailing: dirty ? 'Not saved yet' : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            field(
              'Daily target',
              'How many clients a day the team aims for. Reports and Quick '
                  'view show progress toward it. Leave empty for no target.',
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 180,
                  child: AppField(
                    'Clients per day',
                    child: TextField(
                      key: const ValueKey('target-field'),
                      controller: _target,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(isDense: true),
                    ),
                  ),
                ),
              ),
            ),
            field(
              'Revenue currency',
              'Shown before every amount, e.g. KSh, USD or €. Empty means '
                  'KSh.',
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 180,
                  child: AppField(
                    'Currency',
                    child: TextField(
                      key: const ValueKey('currency-field'),
                      controller: _currency,
                      maxLength: 8,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        isDense: true,
                        counterText: '',
                      ),
                    ),
                  ),
                ),
              ),
            ),
            field(
              'Payment purposes',
              'What a payment can be for, chosen when adding revenue. '
                  'Insights shows the money by purpose.',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_purposes.isEmpty)
                    Text('None yet: add the first below.', style: muted)
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final p in _purposes)
                          InputChip(
                            key: ValueKey('purpose-$p'),
                            label: Text(p),
                            onDeleted: () => setState(
                              () => _purposes = [
                                for (final x in _purposes)
                                  if (x != p) x,
                              ],
                            ),
                            deleteButtonTooltipMessage: 'Remove $p',
                          ),
                      ],
                    ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 280),
                          child: TextField(
                            key: const ValueKey('purpose-new'),
                            controller: _newPurpose,
                            focusNode: _newPurposeFocus,
                            textCapitalization: TextCapitalization.sentences,
                            spellCheckConfiguration:
                                AppSpellCheck.configuration,
                            contextMenuBuilder: spellCheckMenu,
                            onChanged: (_) =>
                                setState(() => _purposeError = null),
                            onSubmitted: (_) => _addPurpose(),
                            decoration: InputDecoration(
                              hintText: 'Add a purpose',
                              isDense: true,
                              errorText: _purposeError,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        key: const ValueKey('purpose-add'),
                        onPressed: _newPurpose.text.trim().isEmpty
                            ? null
                            : _addPurpose,
                        child: const TrText('Add'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Wrap(
              spacing: Dt.s8,
              runSpacing: Dt.s8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton(
                  key: const ValueKey('business-save'),
                  onPressed: dirty ? _save : null,
                  child: const TrText('Save changes'),
                ),
                if (dirty)
                  TextButton(
                    key: const ValueKey('business-undo'),
                    onPressed: () => setState(_reset),
                    child: const TrText('Undo changes'),
                  )
                else
                  Text('All saved', style: muted),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
