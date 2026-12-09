import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import 'report_editor.dart' show reportSnack;
import 'week_view.dart' show clockText, mondayOf;

DateTime _add(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

/// The working day before [d] (Friday before a Monday).
DateTime previousWorkday(DateTime d) {
  var p = _add(d, -1);
  while (p.weekday > DateTime.friday) {
    p = _add(p, -1);
  }
  return p;
}

/// Team › People: who has reported today, how yesterday went, what's
/// waiting for you, and each person's week.
class TeamPeople extends ConsumerStatefulWidget {
  const TeamPeople({
    super.key,
    required this.meta,
    required this.toReview,
    required this.onReview,
  });

  final ReportsMeta meta;

  /// Reports waiting for this person's review.
  final int toReview;
  final VoidCallback onReview;

  @override
  ConsumerState<TeamPeople> createState() => _TeamPeopleState();
}

class _TeamPeopleState extends ConsumerState<TeamPeople> {
  int _week = 0;
  int? _department;
  ReportDays? _days;
  Object? _error;
  bool _loading = true;
  bool _all = false;
  bool _reminding = false;
  int _asked = 0;

  static const _shown = 12;

  DateTime get _today => widget.meta.today;
  DateTime get _monday => _add(
    mondayOf(_today.weekday >= DateTime.saturday ? _add(_today, 2) : _today),
    7 * _week,
  );

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ask = ++_asked;
    setState(() {
      _loading = true;
      _error = null;
    });
    // From the working day before Monday, for "yesterday" on a Monday.
    final from = previousWorkday(_monday);
    final to = _add(_monday, 4);
    try {
      final days = await ref
          .read(dailyReportsProvider)
          .days(from, to, departmentId: _department);
      if (!mounted || ask != _asked) return;
      setState(() {
        _days = days;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || ask != _asked) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _remind(List<PersonDays> people) async {
    if (people.isEmpty || _reminding) return;
    setState(() => _reminding = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final n = await ref.read(dailyReportsProvider).remind([
        for (final p in people) p.id,
      ]);
      reportSnack(
        messenger,
        n == 0
            ? 'Nobody to remind: they’ve reported, are off or were reminded '
                  'already.'
            : 'Reminded $n ${n == 1 ? 'person' : 'people'}',
      );
    } catch (e) {
      reportSnack(messenger, describeReportError(e));
    } finally {
      if (mounted) setState(() => _reminding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final days = _days;
    final week = [for (var i = 0; i < 5; i++) _add(_monday, i)];
    final departments = [
      for (final d in widget.meta.departments)
        if (d.active) d,
    ];

    final header = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton.outlined(
          key: const ValueKey('people-prev'),
          tooltip: 'Week before',
          visualDensity: VisualDensity.compact,
          onPressed: () {
            setState(() => _week--);
            _load();
          },
          icon: const Icon(Icons.chevron_left, size: 18),
        ),
        IconButton.outlined(
          key: const ValueKey('people-next'),
          tooltip: 'Week after',
          visualDensity: VisualDensity.compact,
          onPressed: _week >= 0
              ? null
              : () {
                  setState(() => _week++);
                  _load();
                },
          icon: const Icon(Icons.chevron_right, size: 18),
        ),
        Text(
          _week == 0
              ? 'This week'
              : 'Week of ${DateFormat('d MMM').format(_monday)}',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (departments.length > 1 && widget.meta.scope == ReportScope.all)
          PopupMenuButton<int?>(
            key: const ValueKey('people-department'),
            tooltip: 'Department',
            position: PopupMenuPosition.under,
            onSelected: (d) {
              setState(() => _department = d);
              _load();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: null, child: Text('All departments')),
              for (final d in departments)
                PopupMenuItem(value: d.id, child: Text(d.name)),
            ],
            child: Chip(
              avatar: const Icon(Icons.apartment_outlined, size: 16),
              label: Text(
                _department == null
                    ? 'All departments'
                    : widget.meta.department(_department)?.name ?? '',
              ),
            ),
          ),
        if (_loading)
          const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
      ],
    );

    if (days == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 24),
          if (_error != null)
            Text(
              describeReportError(_error!),
              key: const ValueKey('people-error'),
              style: theme.textTheme.bodyMedium?.copyWith(color: c.negativeFg),
            ),
        ],
      );
    }

    final today = _today;
    final now = days.countOn(today);
    final notYet = [
      for (final p in days.people)
        if (p.on(today)?.state == DayState.notYet && p.id != widget.meta.myId)
          p,
    ];
    final before = previousWorkday(today);
    final prev = days.statesOn(before).toList();
    final prevCount = days.countOn(before);
    final prevLate = prev.where((s) => s == DayState.late).length;
    final prevMissed = prev.where((s) => s == DayState.missed).length;

    final cards = <Widget>[
      if (_week == 0 && today.weekday <= DateTime.friday)
        _SummaryCard(
          key: const ValueKey('people-today'),
          label: 'Today so far',
          big: '${now.reported} of ${now.expected}',
          caption: 'reported · due ${clockText(days.deadlineMinute)}',
          action: notYet.isEmpty
              ? null
              : TextButton.icon(
                  key: const ValueKey('people-remind'),
                  onPressed: _reminding ? null : () => _remind(notYet),
                  icon: const Icon(
                    Icons.notifications_active_outlined,
                    size: 16,
                  ),
                  label: Text('Remind the ${notYet.length} who haven’t'),
                ),
        ),
      if (_week == 0 && prevCount.expected > 0)
        _SummaryCard(
          key: const ValueKey('people-yesterday'),
          label: before == _add(today, -1)
              ? 'Yesterday'
              : DateFormat('EEEE').format(before),
          big: '${prevCount.reported} of ${prevCount.expected}',
          caption: [
            'reported',
            if (prevLate > 0) '$prevLate late',
            if (prevMissed > 0) '$prevMissed missed',
          ].join(' · '),
        ),
      if (widget.toReview > 0)
        _SummaryCard(
          key: const ValueKey('people-review'),
          label: 'Waiting for your review',
          big: '${widget.toReview}',
          caption: widget.toReview == 1 ? 'report' : 'reports',
          action: FilledButton(
            key: const ValueKey('people-review-open'),
            onPressed: widget.onReview,
            child: Text(
              'Review ${widget.toReview} report${widget.toReview == 1 ? '' : 's'}',
            ),
          ),
        ),
    ];

    final people = [...days.people]
      ..sort((a, b) {
        // Who hasn't reported today first, then by name.
        int rank(PersonDays p) => p.on(today)?.state == DayState.notYet ? 0 : 1;
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : a.name.compareTo(b.name);
      });
    final shown = _all ? people : people.take(_shown).toList();

    return Column(
      key: const ValueKey('team-people'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        const SizedBox(height: 14),
        if (cards.isNotEmpty) ...[
          LayoutBuilder(
            builder: (context, box) => box.maxWidth < 640
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final card in cards) ...[
                        card,
                        const SizedBox(height: 10),
                      ],
                    ],
                  )
                : IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < cards.length; i++) ...[
                          if (i > 0) const SizedBox(width: 12),
                          Expanded(child: cards[i]),
                        ],
                      ],
                    ),
                  ),
          ),
          const SizedBox(height: 16),
        ],
        if (people.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              'Nobody here is expected to report.',
              style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
            ),
          )
        else
          _Grid(people: shown, week: week, today: today),
        if (people.length > _shown)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('people-more'),
              onPressed: () => setState(() => _all = !_all),
              child: Text(
                _all
                    ? 'Show fewer'
                    : 'Show ${people.length - _shown} more '
                          '${people.length - _shown == 1 ? 'person' : 'people'}',
              ),
            ),
          ),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    super.key,
    required this.label,
    required this.big,
    required this.caption,
    this.action,
  });

  final String label;
  final String big;
  final String caption;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rMd),
        border: Border.all(color: c.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: microLabel(theme)),
          const SizedBox(height: 8),
          Text(
            big,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            caption,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
          if (action != null) ...[const SizedBox(height: 10), action!],
        ],
      ),
    );
  }
}

/// Person × Monday–Friday: when each sent their report.
class _Grid extends StatelessWidget {
  const _Grid({required this.people, required this.week, required this.today});

  final List<PersonDays> people;
  final List<DateTime> week;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final head = theme.textTheme.labelMedium?.copyWith(
      color: c.textMuted,
      fontWeight: FontWeight.w600,
    );
    Widget cell(PersonDays p, DateTime d) {
      final day = p.on(d);
      final (text, fg, bg, icon) = switch (day?.state) {
        DayState.sent => (
          day!.at == null ? 'Sent' : DateFormat('HH:mm').format(day.at!),
          c.positiveFg,
          c.positiveBg,
          Icons.check,
        ),
        DayState.late => (
          'Late ${day!.at == null ? '' : DateFormat('HH:mm').format(day.at!)}'
              .trim(),
          c.warningFg,
          c.warningBg,
          null,
        ),
        DayState.missed => ('Missed', c.negativeFg, c.chrome, null),
        DayState.off => ('Off', c.textMuted, c.chrome, null),
        DayState.notYet => (
          'Not yet',
          c.textSecondary,
          c.surface,
          Icons.notifications_none,
        ),
        null => (d.isAfter(today) ? '' : '–', c.textMuted, c.surface, null),
      };
      return Container(
        key: ValueKey('people-cell-${p.id}-${dateKey(d)}'),
        height: 34,
        margin: const EdgeInsets.all(3),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(Dt.rSm),
          border: d == today ? Border.all(color: c.borderStrong) : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(color: fg),
              ),
            ),
          ],
        ),
      );
    }

    final table = Table(
      columnWidths: {
        0: const FixedColumnWidth(200),
        for (var i = 1; i <= week.length; i++) i: const FlexColumnWidth(),
        week.length + 1: const FixedColumnWidth(110),
      },
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.borderSubtle)),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Text('Person', style: head),
            ),
            for (final d in week)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  d == today ? 'Today' : DateFormat('EEE d').format(d),
                  textAlign: TextAlign.center,
                  style: head?.copyWith(
                    color: d == today ? c.text : c.textMuted,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 12, 10),
              child: Text('This week', textAlign: TextAlign.end, style: head),
            ),
          ],
        ),
        for (final p in people)
          TableRow(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.borderSubtle)),
            ),
            children: [
              Padding(
                key: ValueKey('people-row-${p.id}'),
                padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (p.departmentName.isNotEmpty)
                      Text(
                        p.departmentName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              for (final d in week) cell(p, d),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
                child: Text(
                  () {
                    final inWeek = [for (final d in week) ?p.on(d)];
                    final expected = inWeek
                        .where((x) => x.state != DayState.off)
                        .length;
                    final sent = inWeek.where((x) => x.state.reported).length;
                    return '$sent of $expected days';
                  }(),
                  textAlign: TextAlign.end,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textSecondary,
                  ),
                ),
              ),
            ],
          ),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rMd),
        border: Border.all(color: c.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 760
            ? table
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(width: 760, child: table),
              ),
      ),
    );
  }
}
