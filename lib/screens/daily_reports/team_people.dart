import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import 'report_editor.dart' show reportSnack;
import 'report_style.dart';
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

  /// The week and department [_days] is of.
  (DateTime, int?)? _shownFor;
  Object? _error;
  bool _loading = true;
  bool _all = false;
  bool _reminding = false;

  /// Who was reminded from here, and on which day: not offered again
  /// that day (the server wouldn't remind them twice anyway).
  final _reminded = <int>{};
  DateTime? _remindedDay;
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

  @override
  void didUpdateWidget(TeamPeople old) {
    super.didUpdateWidget(old);
    // Left open overnight: the new day (and its week).
    if (old.meta.today != widget.meta.today) _load();
  }

  Future<void> _load() async {
    final ask = ++_asked;
    setState(() {
      _loading = true;
      _error = null;
    });
    // From the working day before Monday, for "yesterday" on a Monday.
    final key = (_monday, _department);
    final from = previousWorkday(_monday);
    final to = _add(_monday, 4);
    try {
      final days = await ref
          .read(dailyReportsProvider)
          .days(from, to, departmentId: _department);
      if (!mounted || ask != _asked) return;
      setState(() {
        _days = days;
        _shownFor = key;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || ask != _asked) return;
      setState(() {
        _error = e;
        _loading = false;
        // Never another week's days under this one's.
        if (_shownFor != key) _days = null;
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
      if (mounted) {
        setState(() {
          if (_remindedDay != _today) _reminded.clear();
          _remindedDay = _today;
          _reminded.addAll([for (final p in people) p.id]);
        });
      }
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
    // Someone sent their report: "reported today" says so.
    ref.listen(reportsChangedProvider, (_, _) => _load());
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
          () {
            final sunday = _add(_monday, 6);
            return _monday.month == sunday.month
                ? '${_monday.day} – ${sunday.day} ${DateFormat('MMMM').format(_monday)}'
                : '${DateFormat('d MMM').format(_monday)} – ${DateFormat('d MMM').format(sunday)}';
          }(),
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
        if (departments.length > 1 && widget.meta.scope == ReportScope.all)
          // -1: all departments (a menu item whose value is null counts
          // as no choice, so it wouldn't apply).
          PopupMenuButton<int>(
            key: const ValueKey('people-department'),
            tooltip: 'Department',
            position: PopupMenuPosition.under,
            onSelected: (d) {
              setState(() => _department = d < 0 ? null : d);
              _load();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: -1, child: Text('All departments')),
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
    final toRemind = [
      for (final p in notYet)
        if (_remindedDay != today || !_reminded.contains(p.id)) p,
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
          corner: 'Reports due ${clockText(days.deadlineMinute)}',
          big: '${now.reported}',
          rest: ' of ${now.expected} reported',
          progress: now.expected == 0 ? null : now.reported / now.expected,
          action: notYet.isEmpty
              ? null
              : OutlinedButton.icon(
                  key: const ValueKey('people-remind'),
                  style: quietOutline(theme),
                  onPressed: _reminding || toRemind.isEmpty
                      ? null
                      : () => _remind(toRemind),
                  icon: Icon(
                    toRemind.isEmpty
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_none,
                    size: 17,
                  ),
                  label: Text(
                    toRemind.isEmpty
                        ? 'Reminded'
                        : 'Remind the ${toRemind.length} who haven’t',
                  ),
                ),
        ),
      if (_week == 0 && prevCount.expected > 0)
        _SummaryCard(
          key: const ValueKey('people-yesterday'),
          label: DateFormat('EEEE d MMMM').format(before),
          big: '${prevCount.reported}',
          rest: ' of ${prevCount.expected} reported',
          tags: [
            if (prevLate > 0) ToneTag('$prevLate late', tone: Tone.amber),
            if (prevMissed > 0) ToneTag('$prevMissed missed', tone: Tone.red),
          ],
        ),
      if (widget.toReview > 0)
        _SummaryCard(
          key: const ValueKey('people-review'),
          label: 'Waiting for your review',
          accent: StateColors.review(theme),
          big: '${widget.toReview}',
          rest: widget.toReview == 1 ? ' report' : ' reports',
          action: FilledButton(
            key: const ValueKey('people-review-open'),
            style: inkButton(theme),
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
          _Grid(
            people: shown,
            week: week,
            today: today,
            myId: widget.meta.myId,
            onRemind: _reminding ? null : (p) => _remind([p]),
          ),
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
    required this.rest,
    this.corner,
    this.progress,
    this.tags = const [],
    this.action,
    this.accent,
  });

  final String label;
  final String big;
  final String rest;
  final String? corner;
  final double? progress;
  final List<Widget> tags;
  final Widget? action;

  /// A coloured edge on the left (Waiting for your review).
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: c.textMuted);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Dt.rLg),
        border: Border.all(
          color: accent?.withValues(alpha: 0.35) ?? c.borderSubtle,
        ),
      ),
      foregroundDecoration: accent == null
          ? null
          : BoxDecoration(
              borderRadius: BorderRadius.circular(Dt.rLg),
              border: Border(left: BorderSide(color: accent!, width: 3)),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: muted)),
              if (corner != null)
                Text(
                  corner!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: big,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    fontSize: 28,
                  ),
                ),
                TextSpan(
                  text: rest,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: c.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          if (progress != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: progress!.clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: c.track,
                color: StateColors.approved(theme),
              ),
            ),
          ],
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: tags),
          ],
          if (action != null) ...[const SizedBox(height: 14), action!],
        ],
      ),
    );
  }
}

/// Person × Monday–Friday: when each sent their report.
class _Grid extends StatelessWidget {
  const _Grid({
    required this.people,
    required this.week,
    required this.today,
    required this.myId,
    this.onRemind,
  });

  final List<PersonDays> people;
  final List<DateTime> week;
  final DateTime today;
  final int myId;

  /// Reminds one person who hasn't reported today (null: busy).
  final void Function(PersonDays p)? onRemind;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final dark = theme.brightness == Brightness.dark;
    final todayBg = dark ? const Color(0xFF2A2414) : const Color(0xFFFFF8E8);
    final head = theme.textTheme.labelLarge?.copyWith(
      color: c.textMuted,
      fontWeight: FontWeight.w500,
    );
    final green = StateColors.approved(theme);
    final red = StateColors.blocked(theme);
    final amber = toneColors(Tone.amber, theme).fg;
    Widget cell(PersonDays p, DateTime d) {
      final day = p.on(d);
      final isToday = d == today;
      final body = switch (day?.state) {
        DayState.sent => (
          Icons.check_rounded,
          green,
          day!.at == null ? 'Sent' : DateFormat('HH:mm').format(day.at!),
          c.text,
        ),
        DayState.late => (
          Icons.schedule_rounded,
          amber,
          'Late ${day!.at == null ? '' : DateFormat('HH:mm').format(day.at!)}'
              .trim(),
          amber,
        ),
        DayState.missed => (Icons.close_rounded, red, 'Missed', red),
        DayState.off => (null, c.textMuted, 'Off', c.textMuted),
        DayState.notYet => (null, c.textMuted, 'Not yet', c.textMuted),
        DayState.none => (null, c.textMuted, 'No task', c.textMuted),
        null => (null, c.textMuted, d.isAfter(today) ? '–' : '–', c.textMuted),
      };
      final (icon, iconColor, text, fg) = body;
      final remind =
          isToday &&
          day?.state == DayState.notYet &&
          p.id != myId &&
          onRemind != null;
      return Container(
        key: ValueKey('people-cell-${p.id}-${dateKey(d)}'),
        height: 58,
        color: isToday ? todayBg : null,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 17, color: iconColor),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(color: fg),
              ),
            ),
            if (remind) ...[
              const Spacer(),
              SizedBox.square(
                dimension: 32,
                child: IconButton.outlined(
                  key: ValueKey('people-nudge-${p.id}'),
                  tooltip: 'Remind ${p.name.split(' ').first}',
                  padding: EdgeInsets.zero,
                  style: IconButton.styleFrom(
                    backgroundColor: c.surface,
                    side: BorderSide(color: c.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Dt.rSm),
                    ),
                  ),
                  onPressed: () => onRemind!(p),
                  icon: Icon(
                    Icons.notifications_none,
                    size: 16,
                    color: c.textSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    final table = Table(
      columnWidths: {
        0: const FixedColumnWidth(240),
        // Today holds "Not yet" and the Remind button: a little wider.
        for (var i = 1; i <= week.length; i++)
          i: FlexColumnWidth(week[i - 1] == today ? 1.45 : 1),
        week.length + 1: const FixedColumnWidth(120),
      },
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.borderSubtle)),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 8, 14),
              child: Text('Person', style: head),
            ),
            for (final d in week)
              Container(
                color: d == today ? todayBg : null,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                child: Text(
                  d == today
                      ? '${DateFormat('EEE d').format(d)} · today'
                      : DateFormat('EEE d').format(d),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: head?.copyWith(
                    color: d == today ? c.text : c.textMuted,
                    fontWeight: d == today ? FontWeight.w700 : null,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 14, 20, 14),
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
                padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
                child: Row(
                  children: [
                    Initial(p.name, size: 32),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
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
                  ],
                ),
              ),
              for (final d in week) cell(p, d),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 20, 6),
                child: Text(
                  () {
                    final inWeek = [for (final d in week) ?p.on(d)];
                    final expected = inWeek
                        .where((x) => x.state.expected)
                        .length;
                    final sent = inWeek.where((x) => x.state.reported).length;
                    return '$sent of $expected days';
                  }(),
                  textAlign: TextAlign.end,
                  style: theme.textTheme.bodyMedium?.copyWith(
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
        borderRadius: BorderRadius.circular(Dt.rLg),
        border: Border.all(color: c.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 860
            ? table
            // Too narrow for the week (a tablet held upright): it scrolls
            // sideways at a width where every time reads whole, scaled with
            // the text size, rather than squeezing each to "15:…".
            : _Sideways(
                child: SizedBox(
                  width: MediaQuery.textScalerOf(context).scale(1000),
                  child: table,
                ),
              ),
      ),
    );
  }
}

/// Scrolls sideways, with the bar showing so it's plain there's more.
class _Sideways extends StatefulWidget {
  const _Sideways({required this.child});

  final Widget child;

  @override
  State<_Sideways> createState() => _SidewaysState();
}

class _SidewaysState extends State<_Sideways> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scrollbar(
    controller: _controller,
    thumbVisibility: true,
    child: SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.only(bottom: 10),
      child: widget.child,
    ),
  );
}
