import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../models/holidays.dart';
import '../../services/leave_service.dart';
import '../../design/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/choices.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/fields.dart';
import '../../services/usage/usage.dart';
import '../../models/dates.dart';

/// "Ask for leave": the kind, the days, a note. Shows the working days and
/// what's left after. Returns the request sent, or null.
Future<LeaveRequest?> showLeaveRequestDialog(
  BuildContext context, {
  LeaveBalances? balances,
  List<LeaveRequest> mine = const [],
  DateTimeRange? days,
}) => Usage.form(
  'leave',
  () => showAppDialog<LeaveRequest>(
    page: true,
    context: context,
    builder: (_) =>
        LeaveRequestDialog(balances: balances, mine: mine, initialDays: days),
  ),
);

class LeaveRequestDialog extends ConsumerStatefulWidget {
  const LeaveRequestDialog({
    super.key,
    this.balances,
    this.mine = const [],
    this.initialDays,
  });

  final LeaveBalances? balances;

  /// The days to start with (the day picked on the calendar).
  final DateTimeRange? initialDays;

  /// One's own requests, to say before sending when the days overlap.
  final List<LeaveRequest> mine;

  @override
  ConsumerState<LeaveRequestDialog> createState() => _LeaveRequestDialogState();
}

class _LeaveRequestDialogState extends ConsumerState<LeaveRequestDialog> {
  var _type = LeaveType.annual;
  late DateTimeRange? _range = widget.initialDays;

  /// Only a part of the day, when it's one day.
  HalfDay? _half;
  final _note = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final now = midnightOf(DateTime.now());
    // What the online database accepts: from 60 days back (sick days
    // put in afterwards) to a year ahead.
    final first = now.subtract(const Duration(days: 60));
    final last = now.add(const Duration(days: 366 + 59));
    final range = _range;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      // A day tapped far off on the calendar is outside what it shows.
      initialDateRange:
          range == null ||
              range.start.isBefore(first) ||
              range.end.isAfter(last)
          ? null
          : range,
      currentDate: now,
      helpText: 'First and last day away',
      saveText: 'Done',
    );
    if (picked != null && mounted) {
      setState(() {
        _range = DateTimeRange(
          start: midnightOf(picked.start),
          end: midnightOf(picked.end),
        );
        if (_range!.start != _range!.end) _half = null;
        _error = null;
      });
    }
  }

  /// The public holidays among the weekdays of [r].
  static List<String> _holidaysIn(DateTimeRange r) => [
    for (
      var d = r.start;
      !d.isAfter(r.end);
      d = DateTime(d.year, d.month, d.day + 1)
    )
      if (d.weekday <= DateTime.friday) ?HolidayBook.nameOf(d),
  ];

  /// Why it can't be sent yet, as the online database would say it.
  String? _problem(DateTimeRange r) {
    final today = midnightOf(DateTime.now());
    if (r.start.isAfter(today.add(const Duration(days: 366)))) {
      return describeLeaveError('too_far');
    }
    if (r.end.difference(r.start).inDays >= 60) {
      return describeLeaveError('too_long');
    }
    if (leaveWorkingDays(r.start, r.end) == 0) {
      return describeLeaveError('no_working_days');
    }
    final clash = widget.mine.any(
      (m) =>
          (m.status == LeaveStatus.pending ||
              m.status == LeaveStatus.approved) &&
          m.overlaps(r.start, r.end) &&
          // A morning and an afternoon of one day go together.
          !(m.half != null && _half != null && m.half != _half),
    );
    if (clash) return describeLeaveError('overlaps');
    return null;
  }

  Future<void> _send() async {
    final r = _range;
    if (r == null) {
      setState(() => _error = 'Choose the first and last day.');
      return;
    }
    final problem = _problem(r);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final sent = await ref
          .read(leaveServiceProvider)
          .request(
            type: _type,
            start: r.start,
            end: r.end,
            half: _half,
            note: _note.text,
          );
      if (mounted) Navigator.pop(context, sent);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeLeaveError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final phone = MediaQuery.sizeOf(context).width < 600;
    final r = _range;
    final part = _half == null ? 1 : .5;
    final days = r == null ? 0 : leaveWorkingDays(r.start, r.end) * part;
    final holidays = r == null ? const <String>[] : _holidaysIn(r);
    // The balance shown is one year's: leave that starts in another year
    // (next January, asked for in December) is checked by the approver
    // against that year's, so no "left after" here.
    final balance = r != null && r.start.year != widget.balances?.year
        ? null
        : widget.balances?.of(_type);
    // Only the days in the balance's year come off it.
    final counted = r == null || balance == null
        ? days
        : leaveWorkingDaysIn(widget.balances!.year, r.start, r.end) * part;
    final after = balance?.leftAfter(counted);

    Widget summary() {
      final lines = <(String, bool)>[
        (workingDaysText(days), false),
        if (holidays.isNotEmpty) ('Not counted: ${holidays.join(', ')}', false),
        if (balance != null)
          (leaveAfterText(_type, balance.left, after!), after < 0),
      ];
      return Container(
        key: const ValueKey('leave-request-summary'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: after != null && after < 0 ? c.warningBg : c.chrome,
          borderRadius: BorderRadius.circular(Dt.rSm),
          border: Border.all(color: c.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, (text, warn)) in lines.indexed)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : 3),
                child: Text(
                  text,
                  style:
                      (i == 0
                              ? theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                )
                              : theme.textTheme.bodySmall)
                          ?.copyWith(
                            color: warn
                                ? c.warningFg
                                : (i == 0 ? c.text : c.textSecondary),
                          ),
                ),
              ),
            if (after != null && after < 0)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: TrText(
                  'More than you have left. It can still be approved.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.warningFg,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return AppDialog(
      key: const ValueKey('leave-request-dialog'),
      insetPadding: phone
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
          : null,
      title: const TrText('Ask for leave'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TrText(
                'Your department head answers it; an admin when your '
                'department has none.',
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in LeaveType.values)
                    ChoiceChip(
                      key: ValueKey('leave-type-${t.code}'),
                      avatar: Icon(t.icon, size: 16),
                      label: Text(t.label),
                      selected: _type == t,
                      showCheckmark: false,
                      selectedColor: c.accentSoft,
                      side: BorderSide(color: _type == t ? c.accent : c.border),
                      onSelected: _busy
                          ? null
                          : (_) => setState(() => _type = t),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                key: const ValueKey('leave-request-days'),
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  foregroundColor: r == null ? c.textMuted : c.text,
                  side: BorderSide(color: c.border),
                ),
                onPressed: _busy ? null : _pick,
                icon: const Icon(Icons.date_range_outlined, size: 18),
                label: Text(
                  r == null
                      ? 'Choose the days…'
                      : r.start == r.end
                      ? Dates.longDayYear.format(r.start)
                      : '${Dates.weekdayDayMonth.format(r.start)} – '
                            '${Dates.weekdayDayMonthYear.format(r.end)}',
                ),
              ),
              if (r != null && r.start == r.end) ...[
                const SizedBox(height: 12),
                AppSegments<HalfDay?>(
                  key: const ValueKey('leave-half'),
                  expand: true,
                  options: [
                    (null, 'All day', const ValueKey('leave-all-day')),
                    for (final h in HalfDay.values)
                      (h, h.label, ValueKey('leave-${h.code}')),
                  ],
                  selected: _half,
                  onChanged: (h) => setState(() {
                    if (_busy) return;
                    _half = h;
                    _error = null;
                  }),
                ),
              ],
              SmoothSize(
                duration: Motion.fast,
                alignment: Alignment.topCenter,
                child: r == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: summary(),
                      ),
              ),
              const SizedBox(height: 14),
              AppField(
                'Note',
                optional: true,
                child: TextField(
                  key: const ValueKey('leave-request-note'),
                  controller: _note,
                  enabled: !_busy,
                  maxLength: 500,
                  minLines: 1,
                  maxLines: 3,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Family wedding, doctor’s note to follow…',
                    isDense: true,
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 6),
                Text(
                  _error!,
                  key: const ValueKey('leave-request-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.negativeFg,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        DismissButton(
          'Cancel',
          onPressed: _busy ? null : () => Navigator.pop(context),
        ),
        FilledButton(
          key: const ValueKey('leave-request-send'),
          onPressed: _busy ? null : _send,
          child: WorkingWords(_busy, const TrText('Send request')),
        ),
      ],
    );
  }
}
