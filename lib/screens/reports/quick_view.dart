part of 'reports_screen.dart';

/// "What's going on right now": today's numbers against the same day last
/// week, who is seeing clients, who hasn't yet and who's off, the week so
/// far, and the latest updates. Today means the last weekday at weekends.
class _QuickView extends ConsumerWidget {
  const _QuickView({super.key, required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final day = _lastWeekday(DateTime.now());
    final isToday = _sameDay(day, DateTime.now());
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

    final dayName = isToday ? 'today' : DateFormat('EEEE').format(day);
    final lastSameDay = 'last ${DateFormat('EEEE').format(day)}';
    final tracked = today.days.isNotEmpty;
    final holiday = tracked && today.days.first.isHoliday;

    // Revenue is by calendar day: today's money, even at the weekend.
    final now = DateTime.now();
    final revenueDay = DateTime(now.year, now.month, now.day);
    final appRepo = ref.read(applicationRepositoryProvider);
    final apps = appRepo.all();
    final latestImport = appRepo.latestImport;
    bool thisMonth(DateTime? d) =>
        d != null && d.year == now.year && d.month == now.month;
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
    final revenueMonth = ref.watch(
      revenueDaysProvider((
        DateTime(revenueDay.year, revenueDay.month, 1),
        revenueDay,
      )),
    );
    // Daily reports (online accounts only), so Reports covers every page.
    final user = ref.watch(currentUserProvider);
    final Widget? reportsPanel =
        ref.watch(accountsEnabledProvider) &&
            (user?.mayOpen(AppTab.dailyReports.name) ?? false)
        ? const TodayReportsPanel()
        : null;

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
    final cards = <Widget>[
      _SummaryCard(
        key: const ValueKey('quick-today'),
        label: isToday ? 'Today' : DateFormat('EEEE').format(day),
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
        label: 'This week',
        value: '${weekSoFar.total}',
        caption: weekDelta ?? '${_avg(weekSoFar.dailyAverage)} per day',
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
        caption: '${_avg(monthSoFar.dailyAverage)} per day',
        newClients: monthSoFar.newClients,
        existingClients: monthSoFar.existingClients,
        inline: compact,
        footer: seesRevenue ? money(revenueMonth) : null,
      ),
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
              'Offer letters this month',
              apps.where((a) => thisMonth(a.offerDate)).length,
            ),
          ],
          note: latestImport == null
              ? '${apps.length} in the tracker'
              : '${latestImport.changed + latestImport.added} updated in '
                    'the last upload',
        ),
    ];

    final whoPanel = _Panel(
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

    final weekPanel = _Panel(
      title: 'This week',
      icon: Icons.bar_chart,
      trailingWidget: const _Legend(),
      child: week.days.isEmpty
          ? const _Empty(period: ReportPeriod.week)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DayBars(days: week.days, height: 170),
                _WeekFacts(week: week),
              ],
            ),
    );

    final activityPanel = _Panel(
      title: 'Latest updates',
      icon: Icons.history_toggle_off,
      child: _Activity(entries: week.activity.take(8).toList()),
    );

    // What moved in the latest applications upload.
    final appChanges = latestImport == null
        ? const <ApplicationChange>[]
        : appRepo.changesFor(latestImport.id);
    final byStudent = <String, List<ApplicationChange>>{};
    for (final c in appChanges) {
      byStudent.putIfAbsent(c.key, () => []).add(c);
    }
    final applicationsPanel = latestImport == null
        ? null
        : _Panel(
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
                                'next upload will show what changed.'
                          : 'Nothing changed in the last upload.',
                    )
                  else
                    for (final e in byStudent.entries.take(6))
                      ApplicationUpdateRow(
                        student: e.value.first.student,
                        changes: e.value,
                        dense: true,
                        onTap: openApplications,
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        const SizedBox(height: 20),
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
        const SizedBox(height: 24),
        // Press and hold any card to move it, like Overview.
        CardBoard(
          boardKey: 'reports.quick',
          maxColumns: 2,
          cards: [
            BoardCard('who', whoPanel),
            if (applicationsPanel != null)
              BoardCard('applications', applicationsPanel),
            BoardCard('week', weekPanel, column: 1),
            if (reportsPanel != null)
              BoardCard('reports', reportsPanel, column: 1),
            BoardCard('activity', activityPanel, column: 1),
          ],
        ),
      ],
    );
  }

  static String _avg(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
}

/// "● Live · Tuesday 13 October · last update 15:49 by Ellis".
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
              borderRadius: BorderRadius.circular(3),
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

  /// On the new/existing line: " · KSh 12,500", muted.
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
          ' · $amount',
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
        borderRadius: BorderRadius.circular(3),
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

/// Busiest day and top person of the week, under the chart.
class _WeekFacts extends StatelessWidget {
  const _WeekFacts({required this.week});
  final Report week;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busiest = week.days.fold<ReportDay?>(
      null,
      (b, d) => d.total > (b?.total ?? 0) ? d : b,
    );
    final topStaff = week.staff.firstOrNull;
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final strong = style?.copyWith(
      color: theme.colorScheme.onSurface,
      fontWeight: FontWeight.w600,
    );
    if (busiest == null) return const SizedBox(height: 4);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Wrap(
        spacing: 16,
        runSpacing: 4,
        children: [
          Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'Busiest day  '),
                TextSpan(
                  text:
                      '${DateFormat('EEEE').format(busiest.date)} '
                      '(${busiest.total})',
                  style: strong,
                ),
              ],
            ),
            style: style,
          ),
          if (topStaff != null && topStaff.total > 0)
            Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'Most clients  '),
                  TextSpan(
                    text: '${topStaff.name} (${topStaff.total})',
                    style: strong,
                  ),
                ],
              ),
              style: style,
            ),
        ],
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
