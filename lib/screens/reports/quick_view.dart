part of 'reports_screen.dart';

/// A day's or a period's average, without a needless ".0".
String _avgText(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

/// The day "today" means for client numbers on the Overview: the day the
/// week picked in its header points to ([overviewDay]), the last weekday
/// at weekends.
DateTime _quickDay(WidgetRef ref) => _lastWeekday(overviewDay(ref));

/// Whether the Overview shows the current week (nothing else picked).
bool _onCurrentWeek(WidgetRef ref) => overviewDay(ref) == today();

/// A day's name; with its date when it's in a week other than this one.
String _dayName(DateTime day, {required bool current}) =>
    DateFormat(current ? 'EEEE' : 'EEE d MMM').format(day);

/// "What's going on right now", at the top of the Overview: the live line,
/// the day's note, then today, this week and this month against last week
/// (with the money for those who see it) and the application pipeline.
class QuickSummary extends ConsumerWidget {
  const QuickSummary({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final compact = MediaQuery.sizeOf(context).width < 760;
    final anchor = overviewDay(ref);
    final current = _onCurrentWeek(ref);
    final day = _lastWeekday(anchor);
    final isToday = current && _sameDay(day, anchor);
    final monday = day.subtract(Duration(days: day.weekday - 1));
    final lastWeekDay = day.subtract(const Duration(days: 7));
    final firstOfMonth = DateTime(day.year, day.month, 1);

    final today = ref.watch(reportProvider((day, day)));
    final sameDayLastWeek = ref.watch(
      reportProvider((lastWeekDay, lastWeekDay)),
    );
    final week = ref.watch(
      reportProvider((monday, monday.add(const Duration(days: 4)))),
    );
    final weekSoFar = ref.watch(reportProvider((monday, day)));
    final lastWeekSoFar = ref.watch(
      reportProvider((monday.subtract(const Duration(days: 7)), lastWeekDay)),
    );
    final monthSoFar = ref.watch(reportProvider((firstOfMonth, day)));

    final lastSameDay = 'last ${DateFormat('EEEE').format(day)}';
    final tracked = today.days.isNotEmpty;
    final holiday = tracked && today.days.first.isHoliday;

    // Revenue is by calendar day: today's money, even at the weekend (or
    // the picked week's Friday).
    final revenueDay = anchor;
    ref.watch(dataVersionProvider);
    final allowed = ref.watch(availableAppTabsProvider);
    final appRepo = ref.read(applicationRepositoryProvider);
    final apps = allowed.contains(AppTab.applications)
        ? appRepo.all()
        : const <Application>[];
    final latestImport = appRepo.latestImport;
    // The month the cards are about: [day]'s (a weekend's Friday can be in
    // the month before).
    bool thisMonth(DateTime? d) =>
        d != null && d.year == day.year && d.month == day.month;
    void openApplications() =>
        ref.read(navTabProvider.notifier).set(AppTab.applications);
    // Revenue only for the admin and the director.
    final seesRevenue = ref.watch(seesRevenueProvider);
    final revenue = ref.watch(revenueDaysProvider((revenueDay, revenueDay)));
    final currency = ref.watch(currencyProvider);
    final revenueToday = revenue.single;
    // This week (Monday on) and this month, by calendar day.
    final revenueMonday = revenueDay.subtract(
      Duration(days: revenueDay.weekday - 1),
    );
    int sum(List<RevenueDay> ds) => ds.fold(0, (s, d) => s + d.totalCents);
    int count(List<RevenueDay> ds) => ds.fold(0, (s, d) => s + d.count);
    final revenueWeek = ref.watch(
      revenueDaysProvider((revenueMonday, revenueDay)),
    );
    // The month card's money: [day]'s month, up to today (all of it when
    // today is already in the next month, on a weekend's 1st or 2nd).
    final monthEnd = DateTime(day.year, day.month + 1, 0);
    final revenueMonth = ref.watch(
      revenueDaysProvider((
        firstOfMonth,
        revenueDay.isAfter(monthEnd) ? monthEnd : revenueDay,
      )),
    );

    final target = ref.watch(dailyTargetProvider);
    final monthName = DateFormat('MMMM').format(day);
    void openRevenue() {
      ref.read(revenueDateProvider.notifier).set(revenueDay);
      ref.read(navTabProvider.notifier).set(AppTab.revenue);
    }

    // The money line under a card's clients: the total and how many
    // payments made it, opening the Revenue page.
    Widget money(List<RevenueDay> days, {Key? key, String? empty}) {
      final payments = count(days);
      return _MoneyLine(
        key: key,
        inline: compact,
        amount: formatMoney(sum(days), currency),
        caption: payments == 0
            ? (empty ?? 'No payments')
            : '$payments ${payments == 1 ? 'payment' : 'payments'}',
        onTap: openRevenue,
      );
    }

    (String?, DeltaTone) vsLast(int now, Report before, String against) =>
        before.days.isEmpty
        ? (null, DeltaTone.neutral)
        : deltaVsLast(now, before.total, vs: against);

    final (weekDelta, weekTone) = vsLast(
      weekSoFar.total,
      lastWeekSoFar,
      'last week',
    );
    final (todayDelta, todayTone) = vsLast(
      today.total,
      sameDayLastWeek,
      lastSameDay,
    );
    // Client numbers: anyone with the tracker or Reports.
    final tracker =
        allowed.contains(AppTab.week) || allowed.contains(AppTab.reports);
    final cards = <Widget>[
      if (tracker) ...[
        _SummaryCard(
          key: const ValueKey('quick-today'),
          label: isToday ? 'Today' : _dayName(day, current: current),
          value: '${today.total}',
          caption:
              todayDelta ??
              (holiday
                  ? 'Holiday'
                  : target != null
                  ? 'Target $target'
                  : isToday
                  ? 'Day in progress'
                  : 'Clients'),
          tone: todayDelta == null ? DeltaTone.neutral : todayTone,
          newClients: today.newClients,
          existingClients: today.existingClients,
          inline: compact,
          footer: seesRevenue
              ? money(
                  [revenueToday],
                  key: const ValueKey('quick-revenue'),
                  empty: 'No payments yet',
                )
              : null,
        ),
        _SummaryCard(
          key: const ValueKey('quick-week'),
          label: current
              ? 'This week'
              : 'Week of ${DateFormat('d MMM').format(monday)}',
          value: '${weekSoFar.total}',
          caption: weekDelta ?? '${_avgText(weekSoFar.dailyAverage)} per day',
          tone: weekTone,
          newClients: weekSoFar.newClients,
          existingClients: weekSoFar.existingClients,
          inline: compact,
          footer: seesRevenue ? money(revenueWeek) : null,
        ),
        _SummaryCard(
          key: const ValueKey('quick-month'),
          label: monthName,
          value: '${monthSoFar.total}',
          caption: '${_avgText(monthSoFar.dailyAverage)} per day',
          newClients: monthSoFar.newClients,
          existingClients: monthSoFar.existingClients,
          inline: compact,
          footer: seesRevenue ? money(revenueMonth) : null,
        ),
      ],
      // Applications (the Airtable tracker), when any were uploaded.
      if (apps.isNotEmpty)
        _PipelineCard(
          key: const ValueKey('quick-applications'),
          onTap: openApplications,
          rows: [
            (
              'Applications in progress',
              apps.where((a) => a.inProgress).length,
            ),
            (
              'COEs in $monthName',
              apps.where((a) => thisMonth(a.coeDate)).length,
            ),
            (
              current
                  ? 'Offer letters this month'
                  : 'Offer letters in $monthName',
              apps.where((a) => thisMonth(a.offerDate)).length,
            ),
          ],
          note: latestImport == null
              ? '${apps.length} in the tracker'
              : '${latestImport.changed + latestImport.added} updated in '
                    'the last update',
        ),
    ];
    if (cards.isEmpty) return const SizedBox.shrink();

    return Column(
      key: const ValueKey('quick-summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tracker)
          _LiveHeader(day: day, isToday: isToday, latest: week.activity),
        if (today.days.firstOrNull?.note case final note?) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                Icons.sticky_note_2_outlined,
                size: 14,
                color: Dt.textMuted(theme),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  note,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Dt.textMuted(theme),
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        // Today, the week, the month and the pipeline side by side: four
        // across on a wide screen, two on a tablet, one on a phone.
        LayoutBuilder(
          builder: (context, box) {
            final cols = ((box.maxWidth + Dt.gap) / (240 + Dt.gap))
                .floor()
                .clamp(1, cards.length);
            final perRow = cols == 3 ? 2 : cols;
            final rows = <List<Widget>>[
              for (var i = 0; i < cards.length; i += perRow)
                cards.sublist(i, (i + perRow).clamp(0, cards.length)),
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (r, row) in rows.indexed) ...[
                  if (r > 0) const SizedBox(height: Dt.gap),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < perRow; i++) ...[
                          if (i > 0) const SizedBox(width: Dt.gap),
                          Expanded(
                            child: i < row.length ? row[i] : const SizedBox(),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Who is seeing clients today, who hasn't yet, and who's off.
class WhoTodayPanel extends ConsumerWidget {
  const WhoTodayPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = _quickDay(ref);
    final current = _onCurrentWeek(ref);
    final isToday = current && _sameDay(day, overviewDay(ref));
    final today = ref.watch(reportProvider((day, day)));
    final tracked = today.days.isNotEmpty;
    final holiday = tracked && today.days.first.isHoliday;
    final dayName = isToday ? 'today' : _dayName(day, current: current);
    return _Panel(
      title: isToday ? 'Who’s seeing clients today' : 'Clients on $dayName',
      icon: Icons.person_search_outlined,
      trailing: tracked && !holiday
          ? '${today.staffWithClients} of '
                '${today.staff.where((s) => s.daysOff == 0).length} working'
          : null,
      child: !tracked
          ? const _Empty(period: ReportPeriod.day)
          : holiday
          ? const _Note('Holiday — the whole team is off.')
          : _WhoToday(
              key: const ValueKey('quick-client-activity'),
              report: today,
            ),
    );
  }
}

/// The latest client-count entries this week.
class LatestUpdatesPanel extends ConsumerWidget {
  const LatestUpdatesPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = _quickDay(ref);
    final monday = day.subtract(Duration(days: day.weekday - 1));
    final week = ref.watch(
      reportProvider((monday, monday.add(const Duration(days: 4)))),
    );
    return _Panel(
      title: 'Latest updates',
      icon: Icons.history_toggle_off,
      child: _Activity(entries: week.activity.take(8).toList()),
    );
  }
}

/// What moved in the latest applications upload.
class ApplicationUpdatesPanel extends ConsumerWidget {
  const ApplicationUpdatesPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final appRepo = ref.read(applicationRepositoryProvider);
    final latestImport = appRepo.latestImport;
    void openApplications() =>
        ref.read(navTabProvider.notifier).set(AppTab.applications);
    if (latestImport == null) return const SizedBox.shrink();
    final byStudent = <String, List<ApplicationChange>>{};
    for (final c in appRepo.changesFor(latestImport.id)) {
      byStudent.putIfAbsent(c.key, () => []).add(c);
    }
    return _Panel(
      title: 'Application updates',
      icon: Icons.school_outlined,
      trailing: DateFormat('d MMM, h:mm a').format(latestImport.at),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (byStudent.isEmpty)
              _Note(
                latestImport.added == latestImport.total
                    ? '${latestImport.total} applications loaded. The '
                          'next update will show what changed.'
                    : 'Nothing changed in the last update.',
              )
            else
              for (final e in byStudent.entries.take(6))
                ApplicationUpdateRow(
                  student: e.value.first.student,
                  changes: e.value,
                  dense: true,
                  onTap: () => openApplicationByKey(context, ref, e.key),
                ),
            if (byStudent.length > 6 || byStudent.isEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: openApplications,
                  child: Text(
                    byStudent.length > 6
                        ? 'See all ${byStudent.length} updates'
                        : 'Open applications',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One of the Quick view's summary cards: the period's clients as a big
/// number with a caption, the new/existing split as a bar, then (for
/// those who see it) the money that came in.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    super.key,
    required this.label,
    required this.value,
    required this.caption,
    required this.newClients,
    required this.existingClients,
    this.tone = DeltaTone.neutral,
    this.footer,
    this.inline = false,
  });

  final String label;
  final String value;
  final String caption;
  final DeltaTone tone;
  final int newClients;
  final int existingClients;
  final Widget? footer;

  /// Phones: the money joins the new/existing line instead of sitting
  /// under a divider.
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final total = newClients + existingClients;
    final splitLine = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$newClients new',
            style: TextStyle(color: c.seriesNew),
          ),
          TextSpan(
            text: ' · ',
            style: TextStyle(color: c.textMuted),
          ),
          TextSpan(
            text: '$existingClients existing',
            style: TextStyle(color: c.seriesExisting),
          ),
        ],
      ),
      style: Dt.tab(theme.textTheme.bodySmall!),
    );
    return _CardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                value,
                style: Dt.tab(theme.textTheme.displaySmall!)
                    .copyWith(height: 1.1),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: switch (tone) {
                        DeltaTone.up => c.positiveFg,
                        DeltaTone.down => c.negativeFg,
                        DeltaTone.neutral => c.textMuted,
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Dt.rMark),
              child: SizedBox(
                height: 6,
                width: double.infinity,
                child: total == 0
                    ? ColoredBox(color: c.track)
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (newClients > 0)
                            Expanded(
                              flex: newClients,
                              child: ColoredBox(color: c.seriesNew),
                            ),
                          if (existingClients > 0)
                            Expanded(
                              flex: existingClients,
                              child: ColoredBox(color: c.seriesExisting),
                            ),
                        ],
                      ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [splitLine, if (inline && footer != null) footer!],
          ),
          if (!inline && footer != null) ...[
            const SizedBox(height: 14),
            Divider(height: 1, color: c.borderSubtle),
            const SizedBox(height: 10),
            footer!,
          ],
        ],
      ),
    );
  }
}

/// The money line at the foot of a summary card.
class _MoneyLine extends StatelessWidget {
  const _MoneyLine({
    super.key,
    required this.amount,
    required this.caption,
    required this.onTap,
    this.inline = false,
  });

  /// After the new/existing line (or under it, without the room), muted.
  final bool inline;
  final String amount;
  final String caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    if (inline) {
      return InkWell(
        onTap: onTap,
        child: Text(
          amount,
          style: Dt.tab(theme.textTheme.bodySmall!)
              .copyWith(color: c.textMuted),
        ),
      );
    }
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: amount,
                style: TextStyle(color: c.text, fontWeight: FontWeight.w600),
              ),
              TextSpan(
                text: '  $caption',
                style: TextStyle(color: c.textMuted),
              ),
            ],
          ),
          style: Dt.tab(theme.textTheme.bodyMedium!),
        ),
      ),
    );
  }
}

/// Applications in a few figures, label on the left, count on the right.
class _PipelineCard extends StatelessWidget {
  const _PipelineCard({
    super.key,
    required this.rows,
    required this.note,
    required this.onTap,
  });

  final List<(String, int)> rows;
  final String note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Dt.rMd),
      child: _CardShell(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Pipeline',
              style: theme.textTheme.labelMedium?.copyWith(color: c.textMuted),
            ),
            for (final (i, (label, value)) in rows.indexed)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  border: i == rows.length - 1
                      ? null
                      : Border(bottom: BorderSide(color: c.borderSubtle)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text('$value', style: Dt.tab(theme.textTheme.titleLarge!)),
                  ],
                ),
              ),
            Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// The surface every summary card sits on.
class _CardShell extends StatelessWidget {
  const _CardShell({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return FadeSlideIn(
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        child: child,
      ),
    );
  }
}

/// "● Live · Tuesday 13 October · last update 15:49 by Ellis".
class _LiveHeader extends StatelessWidget {
  const _LiveHeader({
    required this.day,
    required this.isToday,
    required this.latest,
  });

  final DateTime day;
  final bool isToday;
  final List<ReportActivity> latest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final last = latest.firstOrNull;
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (isToday)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              LiveDot(
                color: Dt.statusGreen(theme.brightness),
                // A ring each time a new number comes in.
                pingKey: last?.updatedAt,
              ),
              const SizedBox(width: 6),
              Text(
                'Live',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        Text(
          DateFormat('EEEE d MMMM').format(day),
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        if (last != null)
          Text(
            'Last update ${_Toolbar._relative(last.updatedAt)} · '
            '${last.staffName}',
            style: theme.textTheme.labelSmall?.copyWith(color: muted),
          ),
      ],
    );
  }
}

/// Everyone working today, most clients first, then who hasn't logged a
/// client yet and who's off.
class _WhoToday extends StatelessWidget {
  const _WhoToday({super.key, required this.report});

  final Report report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seen = report.staff.where((s) => s.total > 0).toList();
    final notYet = report.staff
        .where((s) => s.total == 0 && s.daysOff == 0)
        .toList();
    final off = report.staff.where((s) => s.daysOff > 0).toList();
    final top = seen.isEmpty ? 0 : seen.first.total;
    final head = _headStyle(theme);
    final scaler = MediaQuery.textScalerOf(context);
    final existingWidth = scaler.scale(44).clamp(60.0, double.infinity);
    final widths = [44.0, existingWidth, 44.0];
    const countLabels = ['New', 'Existing', 'Total'];

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= scaler.scale(460);
        final showColumns = box.maxWidth >= scaler.scale(240);
        final inset = wide ? 20.0 : 16.0;

        List<Widget> staffCells(ReportStaff staff) {
          final activity = _StaffClientActivity(
            staff: staff,
            fraction: staff.total / top,
            inline: wide,
          );
          final counts = [
            _count(
              theme,
              staff.newClients,
              color: Dt.newGreen(theme.brightness),
            ),
            _count(
              theme,
              staff.existingClients,
              color: Dt.existingBlue(theme.brightness),
            ),
            _count(theme, staff.total, bold: true),
          ];
          if (showColumns) return [activity, ...counts];

          return [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                activity,
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    for (var i = 0; i < counts.length; i++)
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(countLabels[i], style: head),
                            counts[i],
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ];
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (seen.isEmpty)
              const _Note('No clients logged yet.')
            else ...[
              if (showColumns)
                _Row(
                  header: true,
                  widths: widths,
                  horizontalPadding: inset,
                  cells: [
                    Text('Staff', style: head),
                    for (final label in countLabels) Text(label, style: head),
                  ],
                ),
              for (final (i, staff) in seen.indexed)
                _Row(
                  last: i == seen.length - 1,
                  widths: widths,
                  horizontalPadding: inset,
                  onTap: () => showStaffProfile(context, staff.staffId),
                  cells: staffCells(staff),
                ),
            ],
            if (notYet.isNotEmpty)
              _NameGroup(
                label: 'No clients yet',
                staff: notYet,
                inset: inset,
                inline: wide,
              ),
            if (off.isNotEmpty)
              _NameGroup(label: 'Off', staff: off, inset: inset, inline: wide),
          ],
        );
      },
    );
  }
}

class _StaffClientActivity extends StatelessWidget {
  const _StaffClientActivity({
    required this.staff,
    required this.fraction,
    required this.inline,
  });

  final ReportStaff staff;
  final double fraction;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final name = Text(
      staff.name,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(fontWeight: FontWeight.w500),
    );
    final bar = _Bar(fraction: fraction);
    if (inline) {
      return Row(
        children: [
          Expanded(flex: 3, child: name),
          const SizedBox(width: 16),
          Expanded(flex: 2, child: bar),
          const SizedBox(width: 12),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [name, const SizedBox(height: 6), bar],
      ),
    );
  }
}

class _NameGroup extends StatelessWidget {
  const _NameGroup({
    required this.label,
    required this.staff,
    required this.inset,
    required this.inline,
  });

  final String label;
  final List<ReportStaff> staff;
  final double inset;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Text(label, style: _headStyle(theme));
    final names = Text(
      staff.map((person) => person.name).join(', '),
      style: theme.textTheme.bodySmall?.copyWith(color: Dt.textMuted(theme)),
    );
    return Container(
      padding: EdgeInsets.symmetric(horizontal: inset, vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outline.withValues(alpha: 0.6),
          ),
        ),
      ),
      child: inline
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: MediaQuery.textScalerOf(context).scale(110),
                  child: heading,
                ),
                Expanded(child: names),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [heading, const SizedBox(height: 4), names],
            ),
    );
  }
}

/// Plain horizontal bar scaled to the day's top performer.
class _Bar extends StatelessWidget {
  const _Bar({required this.fraction});
  final double fraction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 6,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Dt.rMark),
        child: Stack(
          children: [
            Container(color: scheme.onSurface.withValues(alpha: 0.08)),
            AnimatedFraction(
              fraction: fraction,
              color: scheme.onSurface.withValues(alpha: 0.55),
            ),
          ],
        ),
      ),
    );
  }
}

/// The most recently changed tallies this week.
class _Activity extends StatelessWidget {
  const _Activity({required this.entries});
  final List<ReportActivity> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (entries.isEmpty) return const _Note('No numbers entered this week.');
    final now = DateTime.now();
    return Column(
      children: [
        for (var i = 0; i < entries.length; i++)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            decoration: BoxDecoration(
              border: i == entries.length - 1
                  ? null
                  : Border(
                      bottom: BorderSide(
                        color: theme.colorScheme.outline.withValues(alpha: 0.6),
                      ),
                    ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 56,
                  child: Text(
                    _sameDay(entries[i].updatedAt, now)
                        ? DateFormat('HH:mm').format(entries[i].updatedAt)
                        : DateFormat('EEE HH:mm').format(entries[i].updatedAt),
                    style: _num(theme, color: Dt.textMuted(theme)),
                  ),
                ),
                Expanded(
                  child: Text(
                    entries[i].staffName,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Flexible(
                  flex: 2,
                  child: Text(
                    '${entries[i].newClients} new · '
                    '${entries[i].existingClients} existing'
                    '${_sameDay(entries[i].date, now) ? '' : ' · ${DateFormat('EEE').format(entries[i].date)}'}',
                    textAlign: TextAlign.right,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
