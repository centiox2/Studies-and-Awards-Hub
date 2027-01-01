import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/cost_sheets.dart';
import '../../services/exchange_rates.dart' show Money;
import '../../widgets/amount_field.dart';
import '../../widgets/app_select.dart';
import '../../widgets/parts/parts.dart';
import '../../services/usage/usage.dart';

/// Writes a new cost, or changes [now]. [money]: what the course is paid in.
Future<CostLine?> showCostLine(
  BuildContext context, {
  CostLine? now,
  required Money money,
}) => showAppWindow<CostLine>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _CostLineWindow(now: now, money: money),
);

class _CostLineWindow extends StatefulWidget {
  const _CostLineWindow({this.now, required this.money});

  final CostLine? now;
  final Money money;

  @override
  State<_CostLineWindow> createState() => _CostLineWindowState();
}

class _CostLineWindowState extends State<_CostLineWindow> {
  late final _name = TextEditingController(text: widget.now?.name);
  late final _to = TextEditingController(text: widget.now?.to);
  late double _amount = widget.now?.amount ?? 0;
  late Money _money = widget.now?.money ?? Money.kes;
  late CostGroup _group = widget.now?.group ?? CostGroup.other;
  late bool _tuition = widget.now?.tuition ?? false;
  String? _wrongName;
  String? _wrongTo;

  @override
  void dispose() {
    _name.dispose();
    _to.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim(), to = _to.text.trim();
    setState(() {
      _wrongName = name.isEmpty
          ? 'Write what it’s for.'
          : name.length > 80
          ? 'Keep it under 80 characters.'
          : null;
      _wrongTo = to.length > 80 ? 'Keep it under 80 characters.' : null;
    });
    if ((_wrongName ?? _wrongTo) != null) return;
    Navigator.of(context).pop(
      CostLine(
        name: name,
        to: to,
        group: _group,
        amount: _amount,
        money: _money,
        on: widget.now?.on ?? true,
        tuition: _tuition,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now;
    return AppWindow(
      key: const ValueKey('cost-line-window'),
      title: now == null ? 'Add a cost' : 'Change the cost',
      main: AppButton(
        now == null ? 'Add' : 'Done',
        key: const ValueKey('cost-line-done'),
        kind: ButtonKind.main,
        onPressed: _done,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            'What it’s for',
            key: const ValueKey('cost-line-name'),
            controller: _name,
            example: 'Air ticket',
            error: _wrongName,
            autofocus: now == null && !context.sizes.isTouch,
          ),
          const SizedBox(height: Dt.s16),
          AppField(
            'Amount',
            child: Row(
              children: [
                AppSegments<Money>(
                  selected: _money,
                  onChanged: (m) => setState(() => _money = m),
                  options: [
                    (Money.kes, 'KSh', const ValueKey('cost-line-kes')),
                    (
                      widget.money,
                      widget.money.short,
                      const ValueKey('cost-line-abroad'),
                    ),
                  ],
                ),
                const SizedBox(width: Dt.s8),
                Expanded(
                  child: AmountField(
                    key: const ValueKey('cost-line-amount'),
                    name: 'Amount',
                    value: _amount,
                    width: double.infinity,
                    onChanged: (n) => _amount = n,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Dt.s16),
          AppTextField(
            'Paid to',
            key: const ValueKey('cost-line-to'),
            controller: _to,
            action: TextInputAction.done,
            onSubmitted: (_) => _done(),
            optional: true,
            example: 'Airline',
            error: _wrongTo,
          ),
          const SizedBox(height: Dt.s16),
          AppField(
            'Under',
            child: AppSelect<CostGroup>(
              key: const ValueKey('cost-line-group'),
              isExpanded: true,
              value: _group,
              onChanged: (g) => setState(() => _group = g ?? _group),
              items: [
                for (final g in CostGroup.values)
                  DropdownMenuItem(value: g, child: TrText(g.label)),
              ],
            ),
          ),
          const SizedBox(height: Dt.s12),
          TickLine(
            'It’s the tuition of one semester',
            key: const ValueKey('cost-line-tuition'),
            on: _tuition,
            onChanged: (on) => setState(() => _tuition = on),
          ),
        ],
      ),
    );
  }
}

/// Keeps [sheet] online: as a course for everyone (who [mayShare]), or for
/// a client, only for whoever does it. What it's kept as, or null.
Future<CostSheet?> showCostSave(
  BuildContext context,
  CostSheet sheet, {
  required bool mayShare,
}) => Usage.form(
  'cost',
  () => showAppWindow<CostSheet>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _CostSave(sheet: sheet, mayShare: mayShare),
  ),
);

class _CostSave extends ConsumerStatefulWidget {
  const _CostSave({required this.sheet, required this.mayShare});

  final CostSheet sheet;
  final bool mayShare;

  @override
  ConsumerState<_CostSave> createState() => _CostSaveState();
}

class _CostSaveState extends ConsumerState<_CostSave> {
  late final _name = TextEditingController(text: widget.sheet.name);
  late final _place = TextEditingController(text: widget.sheet.place);
  late final _client = TextEditingController(text: widget.sheet.client);

  /// For a client they're working for; else, for those who may, the course.
  late bool _office = widget.mayShare && widget.sheet.client.trim().isEmpty;
  bool _busy = false;
  String? _wrongName;
  String? _error;

  /// It takes the place of the one that was opened: a course stays a
  /// course, a client's stays theirs.
  bool get _same =>
      widget.sheet.id != null &&
      widget.sheet.mayEdit &&
      widget.sheet.office == _office;

  @override
  void dispose() {
    _name.dispose();
    _place.dispose();
    _client.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    setState(() {
      _error = null;
      _wrongName = name.isEmpty ? 'Write the course.' : null;
      _busy = _wrongName == null;
    });
    if (_wrongName != null) return;
    final s = widget.sheet;
    try {
      final kept = await ref
          .read(costSheetsProvider.notifier)
          .save(
            CostSheet(
              id: _same ? s.id : null,
              name: name,
              place: _place.text.trim(),
              client: _office ? '' : _client.text.trim(),
              money: s.money,
              lines: s.lines,
              extra: s.extra,
            ),
            office: _office,
          );
      if (mounted) Navigator.of(context).pop(kept);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeCostError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(costSheetsProvider);
    return AppWindow(
      key: const ValueKey('cost-save'),
      title: 'Save these costs',
      main: AppButton(
        'Save',
        key: const ValueKey('cost-save-it'),
        kind: ButtonKind.main,
        working: _busy,
        onPressed: _save,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error case final error?) ...[
            AppNote(
              key: const ValueKey('cost-save-error'),
              title: error,
              tone: Tone.red,
            ),
            const SizedBox(height: Dt.s16),
          ],
          if (widget.mayShare) ...[
            AppSegments<bool>(
              expand: true,
              selected: _office,
              onChanged: (on) => setState(() => _office = on),
              options: const [
                (true, 'A course', ValueKey('cost-save-course')),
                (false, 'For a client', ValueKey('cost-save-client')),
              ],
            ),
            const SizedBox(height: Dt.s8),
            TrText(
              _office
                  ? 'Everyone in the office can use it for their clients.'
                  : 'Only you can see it, under your saved costs.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: Dt.s16),
          ],
          AppTextField(
            'Course',
            key: const ValueKey('cost-save-name'),
            controller: _name,
            action: TextInputAction.next,
            example: 'Diploma of community services',
            error: _wrongName,
          ),
          const SizedBox(height: Dt.s16),
          AppTextField(
            'College and city',
            key: const ValueKey('cost-save-place'),
            controller: _place,
            optional: true,
          ),
          if (!_office) ...[
            const SizedBox(height: Dt.s16),
            AppTextField(
              'Client',
              key: const ValueKey('cost-save-who'),
              controller: _client,
              optional: true,
            ),
          ],
          if (_same) ...[
            const SizedBox(height: Dt.s12),
            TrText(
              'This takes the place of the one you opened.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

/// The office's own figures, for those who may change them.
Future<void> showCostFigures(BuildContext context) => showAppWindow<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => const _CostFigures(),
);

class _CostFigures extends ConsumerStatefulWidget {
  const _CostFigures();

  @override
  ConsumerState<_CostFigures> createState() => _CostFiguresState();
}

class _CostFiguresState extends ConsumerState<_CostFigures> {
  late final CostFigures _was =
      ref.read(costSheetsProvider).value?.figures ?? const CostFigures();
  late final _rates = {..._was.rates};
  late double _living = _was.living;
  late double _travel = _was.travel;
  late double _cover = _was.cover;
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(costSheetsProvider.notifier)
          .figures(
            CostFigures(
              rates: {
                for (final e in _rates.entries)
                  if (e.value > 0) e.key: e.value,
              },
              living: _living,
              travel: _travel,
              cover: _cover,
            ),
          );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeCostError(e);
        });
      }
    }
  }

  Widget _line(
    String label,
    String id,
    double value,
    String before,
    ValueChanged<double> onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: Dt.s8),
    child: Row(
      children: [
        Expanded(child: TrText(label)),
        const SizedBox(width: Dt.s12),
        AmountField(
          key: ValueKey('figure-$id'),
          name: label,
          before: before,
          value: value,
          onChanged: onChanged,
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    ref.watch(costSheetsProvider);
    return AppWindow(
      key: const ValueKey('cost-figures'),
      title: 'The office’s figures',
      main: AppButton(
        'Save',
        key: const ValueKey('figures-save'),
        kind: ButtonKind.main,
        working: _busy,
        onPressed: _save,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error case final error?) ...[
            AppNote(
              key: const ValueKey('figures-error'),
              title: error,
              tone: Tone.red,
            ),
            const SizedBox(height: Dt.s16),
          ],
          TrText('Exchange rates', style: theme.textTheme.titleSmall),
          const SizedBox(height: Dt.s4),
          TrText(
            'Shillings to one of each. Leave one empty to use the day’s rate.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: Dt.s8),
          for (final m in Money.values)
            if (m != Money.kes)
              _line(
                m.label,
                m.name,
                _rates[m] ?? 0,
                'KSh',
                (n) => _rates[m] = n,
              ),
          const SizedBox(height: Dt.s12),
          TrText(
            'Bank statement for Australia',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: Dt.s8),
          _line(
            'Living costs, one year',
            'living',
            _living,
            'AUD',
            (n) => _living = n,
          ),
          _line('Return travel', 'travel', _travel, 'AUD', (n) => _travel = n),
          _line(
            'Health cover, one year',
            'cover',
            _cover,
            'AUD',
            (n) => _cover = n,
          ),
        ],
      ),
    );
  }
}
