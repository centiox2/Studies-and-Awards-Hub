import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../services/follow_ups.dart';
import '../../state/app_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';
import '../../l10n/words.dart';
import '../../services/usage/usage.dart';

/// "Tuesday 12 January", with the year when it isn't this one.
String followUpDay(DateTime day, DateTime today) =>
    DateFormat(day.year == today.year ? 'EEEE d MMMM' : 'EEEE d MMMM y')
        .format(day);

/// "Call again" on a client's record: the day this person means to call,
/// which shows on their Home that day, and anyone else's.
class ClientFollowUpSection extends ConsumerStatefulWidget {
  const ClientFollowUpSection({
    super.key,
    required this.rec,
    required this.name,
  });

  final String rec;
  final String name;

  @override
  ConsumerState<ClientFollowUpSection> createState() =>
      _ClientFollowUpSectionState();
}

class _ClientFollowUpSectionState extends ConsumerState<ClientFollowUpSection> {
  List<FollowUp>? _all;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final all = await ref.read(followUpsProvider).forClient(widget.rec);
      if (mounted) setState(() => _all = all);
    } catch (e) {
      if (mounted) setState(() => _error = describeFollowUpError(e));
    }
  }

  Future<void> _set(DateTime? day, String note) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final all = await ref
          .read(myFollowUpsProvider.notifier)
          .set(widget.rec, day, note: note);
      if (mounted) _all = all;
    } catch (e) {
      if (mounted) _error = describeFollowUpError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([FollowUp? now]) async {
    final given = await showFollowUpWindow(
      context,
      name: widget.name,
      now: now,
    );
    if (given != null && mounted) await _set(given.day, given.note);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    final today = midnightOf(DateTime.now());
    final all = _all;
    final mine = all?.where((f) => f.userId == me).firstOrNull;
    return Column(
      key: const ValueKey('client-follow-up'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: Dt.s16, bottom: 6),
          child: Row(
            children: [
              Expanded(
                child: TrText('Call again', style: theme.textTheme.titleSmall),
              ),
              if (all != null && mine == null)
                AppButton(
                  'Set a day',
                  key: const ValueKey('follow-up-set'),
                  kind: ButtonKind.quiet,
                  size: ButtonSize.small,
                  icon: AppIcons.date,
                  working: _busy,
                  onPressed: _busy ? null : _edit,
                ),
            ],
          ),
        ),
        if (_error != null)
          AppNote(
            key: const ValueKey('follow-up-error'),
            title: _error!,
            tone: Tone.red,
            action: all == null
                ? AppButton(
                    'Try again',
                    size: ButtonSize.small,
                    onPressed: _load,
                  )
                : null,
          ),
        if (all == null)
          _error == null ? const Skeleton(lines: 1) : const SizedBox.shrink()
        else if (all.isEmpty)
          Text(
            'No day set. Set one and ${widget.name} shows on your Home page '
            'that day.',
            key: const ValueKey('follow-up-none'),
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          )
        else
          AppRows(
            children: [
              for (final f in [?mine, ...all.where((f) => f.userId != me)])
                AppListRow(
                  key: ValueKey('follow-up-${f.userId}'),
                  title: followUpDay(f.day, today),
                  second: [
                    if (f.userId != me) f.userName,
                    if (f.note.isNotEmpty) f.note,
                  ].join(' · '),
                  leading: Icon(
                    AppIcons.date,
                    size: context.sizes.icon,
                    color: f.day.isAfter(today)
                        ? c.textMuted
                        : f.day == today
                        ? c.warningFg
                        : c.red.fg,
                  ),
                  onTap: f.userId != me || _busy ? null : () => _edit(f),
                  trailing: [
                    if (!f.day.isAfter(today))
                      AppTag(
                        f.day == today ? 'Today' : 'Overdue',
                        tone: f.day == today ? Tone.amber : Tone.red,
                      ),
                  ],
                  button: f.userId != me
                      ? null
                      : AppButton(
                          'Done',
                          key: const ValueKey('follow-up-done'),
                          size: ButtonSize.small,
                          working: _busy,
                          onPressed: _busy ? null : () => _set(null, ''),
                        ),
                ),
            ],
          ),
      ],
    );
  }
}

/// Asks for the day to call [name] again, and why. A null day takes it off;
/// null: cancelled.
Future<({DateTime? day, String note})?> showFollowUpWindow(
  BuildContext context, {
  required String name,
  FollowUp? now,
}) => Usage.form(
  'follow-up',
  () => showAppWindow<({DateTime? day, String note})>(
    context: context,
    width: WindowWidth.small,
    builder: (_) => _FollowUpWindow(name: name, now: now),
  ),
);

class _FollowUpWindow extends StatefulWidget {
  const _FollowUpWindow({required this.name, this.now});

  final String name;
  final FollowUp? now;

  @override
  State<_FollowUpWindow> createState() => _FollowUpWindowState();
}

class _FollowUpWindowState extends State<_FollowUpWindow> {
  final _today = midnightOf(DateTime.now());
  late DateTime? _day = widget.now?.day;
  late final _note = TextEditingController(text: widget.now?.note ?? '');
  String? _wrongDay;
  String? _wrongNote;

  /// Ones that fall on a weekend move to the Monday.
  DateTime _in(int days) {
    var d = DateUtils.addDaysToDate(_today, days);
    while (d.weekday > DateTime.friday) {
      d = DateUtils.addDaysToDate(d, 1);
    }
    return d;
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _choose(DateTime day) => setState(() {
    _day = day;
    _wrongDay = null;
  });

  Future<void> _pick() async {
    final day = _day;
    final picked = await showDatePicker(
      context: context,
      firstDate: _today,
      lastDate: DateUtils.addDaysToDate(_today, 730),
      initialDate: day == null || day.isBefore(_today) ? _in(1) : day,
      helpText: 'Call again on',
    );
    if (picked != null && mounted) _choose(picked);
  }

  void _save() {
    final day = _day;
    setState(() {
      _wrongDay = day == null
          ? 'Choose the day'
          : day.isBefore(_today)
          ? 'That day has gone by'
          : null;
      _wrongNote = _note.text.trim().length > followUpNoteMost
          ? 'Keep it under $followUpNoteMost characters'
          : null;
    });
    if (_wrongDay == null && _wrongNote == null) {
      Navigator.pop(context, (day: day, note: _note.text.trim()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final day = _day;
    final quick = [
      ('Tomorrow', _in(1)),
      ('In 3 days', _in(3)),
      ('In a week', _in(7)),
      ('In 2 weeks', _in(14)),
      ('In a month', _in(30)),
    ];
    // (Over a weekend two may be the same day: one is shown as chosen.)
    final chosen = quick.indexWhere((q) => q.$2 == day);
    return AppWindow(
      key: const ValueKey('follow-up-window'),
      title: 'Call ${widget.name} again',
      width: WindowWidth.small,
      extra: widget.now == null
          ? null
          : AppButton(
              'Take off',
              key: const ValueKey('follow-up-remove'),
              kind: ButtonKind.quiet,
              onPressed: () => Navigator.pop(context, (day: null, note: '')),
            ),
      main: AppButton(
        'Save',
        key: const ValueKey('follow-up-save'),
        kind: ButtonKind.main,
        onPressed: _save,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: Dt.s8,
            runSpacing: Dt.s8,
            children: [
              for (final (i, (label, d)) in quick.indexed)
                AppChip(
                  label,
                  key: ValueKey('follow-up-quick-$i'),
                  selected: i == chosen,
                  onTap: () => _choose(d),
                ),
            ],
          ),
          const SizedBox(height: Dt.s16),
          AppPickField(
            'Day',
            key: const ValueKey('follow-up-day'),
            value: day == null ? null : followUpDay(day, _today),
            example: 'Choose the day',
            icon: AppIcons.date,
            error: _wrongDay,
            onPressed: _pick,
          ),
          const SizedBox(height: Dt.s16),
          AppTextField(
            'What about',
            key: const ValueKey('follow-up-note'),
            controller: _note,
            optional: true,
            example: 'Ask about the bank statement',
            hint: 'Whoever can open this client sees it too.',
            error: _wrongNote,
            lines: 2,
          ),
        ],
      ),
    );
  }
}
