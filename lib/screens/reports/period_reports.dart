part of 'reports_screen.dart';

// Applications, revenue and active staff for the period picked in the
// Reports toolbar.

bool _within(DateTime? d, DateTime from, DateTime to) {
  if (d == null) return false;
  final day = DateTime(d.year, d.month, d.day);
  return !day.isBefore(from) && !day.isAfter(to);
}

/// One bar of a [_ValueBars] chart.
class _ValueBar {
  const _ValueBar(
    this.label,
    this.value, {
    required this.text,
    required this.tooltip,
    this.projected = false,
  });
  final String label;
  final double value;

  /// Shown above the bar.
  final String text;
  final String tooltip;

  /// An estimate rather than a count: drawn as an outline.
  final bool projected;
}

/// A simple one-colour bar chart (applications or money per day or month).
class _ValueBars extends StatelessWidget {
  const _ValueBars({
    super.key,
    required this.bars,
    required this.color,
    this.height = 170,
    this.axisFormat,
  });

  final List<_ValueBar> bars;
  final Color color;
  final double height;

  /// How the axis shows a value (counts by default).
  final String Function(double)? axisFormat;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final max = bars.fold<double>(0, (m, b) => b.value > m ? b.value : m);
    final dense = bars.length > 14;
    const valueH = 16.0;
    const labelH = 28.0;
    final plotH = height - valueH - labelH - 8;
    final scale = _niceScale(max);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 20, 10),
      child: _ChartGrid(
        height: height,
        plotH: plotH,
        baseFromBottom: labelH + 6,
        scale: scale,
        format: axisFormat ?? _axisCount,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final b in bars)
              Expanded(
                child: ChartTip(
                  message: b.tooltip,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: dense ? 1 : 4),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        SizedBox(
                          height: valueH,
                          child: dense || b.value == 0
                              ? null
                              : FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    b.text,
                                    style: Dt.tab(theme.textTheme.labelSmall!)
                                        .copyWith(color: c.textSecondary),
                                  ),
                                ),
                        ),
                        Container(
                          // Wide enough to read, never a slab.
                          constraints: const BoxConstraints(maxWidth: 64),
                          width: double.infinity,
                          height: max <= 0
                              ? 0
                              : (plotH * (b.value / scale.top)).clamp(
                                  b.value > 0 ? 2.0 : 0.0,
                                  plotH,
                                ),
                          decoration: BoxDecoration(
                            color: b.projected
                                ? color.withValues(alpha: 0.18)
                                : color,
                            border: b.projected
                                ? Border.all(color: color, width: 1.2)
                                : null,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(Dt.rMark),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        SizedBox(
                          height: labelH,
                          child: Text(
                            b.label,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.clip,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: c.textMuted,
                              fontSize: dense ? 9 : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Days for a short period, months for a year.
List<(DateTime, DateTime)> _buckets(DateTime from, DateTime to) {
  final out = <(DateTime, DateTime)>[];
  if (to.difference(from).inDays > 62) {
    var m = DateTime(from.year, from.month);
    while (!m.isAfter(to)) {
      final end = DateTime(m.year, m.month + 1, 0);
      out.add((m.isBefore(from) ? from : m, end.isAfter(to) ? to : end));
      m = DateTime(m.year, m.month + 1);
    }
  } else {
    for (
      var d = from;
      !d.isAfter(to);
      d = DateTime(d.year, d.month, d.day + 1)
    ) {
      // Weekends only when something happened on them (added later).
      out.add((d, d));
    }
  }
  return out;
}

String _bucketLabel((DateTime, DateTime) b) => _sameDay(b.$1, b.$2)
    ? DateFormat('E d').format(b.$1)
    : DateFormat('MMM').format(b.$1);

String _bucketTooltip((DateTime, DateTime) b) => _sameDay(b.$1, b.$2)
    ? DateFormat('EEEE d MMMM').format(b.$1)
    : DateFormat('MMMM y').format(b.$1);

// ------------------------------------------------------- applications ----

/// What happened to applications in the period: documents, submissions,
/// offers and COEs (against the period before), status moves, where the
/// pipeline stands now, who handles it and who is waiting on an offer.
class _ApplicationsReport extends ConsumerWidget {
  const _ApplicationsReport({
    super.key,
    required this.from,
    required this.to,
    required this.previousFrom,
    required this.previousTo,
    required this.against,
    required this.compact,
  });

  final DateTime from;
  final DateTime to;
  final DateTime previousFrom;
  final DateTime previousTo;
  final String against;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    ref.watch(dataVersionProvider);
    final repo = ref.read(applicationRepositoryProvider);
    final apps = repo.all();
    if (apps.isEmpty) {
      return const _Note(
        'No applications yet. They show here once they’re on the '
        'Applications page.',
      );
    }
    int count(DateTime? Function(Application) date, DateTime f, DateTime t) =>
        apps.where((a) => _within(date(a), f, t)).length;
    final changes = repo.changesBetween(from, to);
    final previousChanges = repo.changesBetween(previousFrom, previousTo);
    final moves = changes.where((ch) => ch.field == 'status').toList();
    final previousMoves = previousChanges
        .where((ch) => ch.field == 'status')
        .length;

    final measures = <(String, DateTime? Function(Application), String)>[
      ('Documents in', (a) => a.docDate, 'documents submitted'),
      ('Applications sent', (a) => a.appDate, 'applications submitted'),
      ('Offer letters', (a) => a.offerDate, 'offer letters received'),
      ('COEs', (a) => a.coeDate, 'COEs issued'),
    ];
    final tiles = <Widget>[
      for (final (label, date, caption) in measures)
        _Tile(
          label: label,
          value: '${count(date, from, to)}',
          caption: caption,
          footer: _Delta(
            current: count(date, from, to),
            previous: count(date, previousFrom, previousTo),
            against: against,
          ),
        ),
      _Tile(
        label: 'Status changes',
        value: '${moves.length}',
        caption:
            '${changes.map((ch) => ch.key).toSet().length} '
            'applications updated',
        footer: _Delta(
          current: moves.length,
          previous: previousMoves,
          against: against,
        ),
      ),
    ];

    // Offers and COEs per day (or month for a year).
    final buckets = _buckets(from, to);
    final offersChart = _Panel(
      title: 'Offer letters and COEs',
      icon: Icons.bar_chart,
      trailingWidget: _SeriesLegend([
        ('Offer letters', c.seriesExisting),
        ('COEs', c.seriesNew),
      ]),
      child:
          count((a) => a.offerDate, from, to) +
                  count((a) => a.coeDate, from, to) ==
              0
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: _Note('No offer letters or COEs in this period.'),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (name, date, color) in [
                  (
                    'Offer letters',
                    (Application a) => a.offerDate,
                    c.seriesExisting,
                  ),
                  ('COEs', (Application a) => a.coeDate, c.seriesNew),
                ])
                  _ValueBars(
                    key: ValueKey('applications-chart-$name'),
                    height: 120,
                    color: color,
                    bars: [
                      for (final b in buckets)
                        if (count(date, b.$1, b.$2) > 0 ||
                            b.$1.weekday <= DateTime.friday ||
                            !_sameDay(b.$1, b.$2))
                          _ValueBar(
                            _bucketLabel(b),
                            count(date, b.$1, b.$2).toDouble(),
                            text: '${count(date, b.$1, b.$2)}',
                            tooltip:
                                '${_bucketTooltip(b)}: ${count(date, b.$1, b.$2)} '
                                '${name.toLowerCase()}',
                          ),
                    ],
                  ),
              ],
            ),
    );

    // Where every application stands now.
    final open = apps.where((a) => a.inProgress).toList();
    final byStatus = <String, int>{};
    for (final a in open) {
      final s = a.status.trim();
      byStatus[s] = (byStatus[s] ?? 0) + 1;
    }
    final statuses = byStatus.entries.toList()
      ..sort((x, y) {
        final r = ApplicationRepository.statusRank(x.key)
            .compareTo(ApplicationRepository.statusRank(y.key));
        return r != 0 ? r : y.value.compareTo(x.value);
      });
    final maxStatus = statuses.fold(0, (m, e) => e.value > m ? e.value : m);
    int closed(String s) =>
        apps.where((a) => a.status.trim().toLowerCase() == s).length;
    final done = closed('coe issued/done');
    final onHold = closed('on hold');
    final stopped =
        closed('withdrawn') + closed('drop out') + closed('refunded');
    final pipeline = _Panel(
      title: 'Where applications stand now',
      icon: Icons.account_tree_outlined,
      trailing: '${apps.length} in the tracker',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 18,
              runSpacing: 8,
              children: [
                for (final (label, value, color) in [
                  ('In progress', open.length, c.accent),
                  ('COE issued / done', done, c.positiveFg),
                  ('On hold', onHold, c.warningFg),
                  ('Withdrawn or dropped', stopped, c.textMuted),
                ])
                  FigureStat(label: label, value: '$value', valueColor: color),
              ],
            ),
            const SizedBox(height: 12),
            Text('In progress, by stage', style: microLabel(theme)),
            for (final e in statuses)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Meter(
                  label: e.key,
                  value: e.value,
                  max: maxStatus,
                  color: c.seriesExisting,
                ),
              ),
          ],
        ),
      ),
    );

    // Who handles the open ones, and how many of theirs moved.
    String who(String name) => name.trim().isEmpty ? 'Unassigned' : name.trim();
    final people = rankCounts(open.map((a) => who(a.assignee)));
    final moved = <String, int>{};
    final assigneeOf = {for (final a in apps) a.key: who(a.assignee)};
    for (final ch in moves) {
      final name = assigneeOf[ch.key] ?? 'Unassigned';
      moved[name] = (moved[name] ?? 0) + 1;
    }
    final maxPeople = people.isEmpty ? 0 : people.first.$2;
    final peoplePanel = _Panel(
      title: 'Who handles them',
      icon: Icons.groups_outlined,
      trailing: 'open · moved this period',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (people.isEmpty) const _Note('No applications in progress.'),
            for (final (name, n) in people)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Meter(
                  label: name,
                  value: n,
                  max: maxPeople,
                  valueLabel: name == 'Others'
                      ? '$n'
                      : '$n · ${moved[name] ?? 0} moved',
                  color: c.seriesNew,
                ),
              ),
          ],
        ),
      ),
    );

    // Destinations of the open ones.
    final places = rankCounts(
      open.map((a) => a.country.trim().isEmpty ? 'Not set' : a.country.trim()),
    );
    final maxPlace = places.isEmpty ? 0 : places.first.$2;
    final placesPanel = _Panel(
      title: 'Destinations in progress',
      icon: Icons.public,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (places.isEmpty) const _Note('No applications in progress.'),
            for (final (name, n) in places)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 26,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: switch (destinationCountry(name)) {
                          final country? => Align(
                            alignment: Alignment.centerLeft,
                            child: CountryFlag(country, height: 12),
                          ),
                          null => const SizedBox.shrink(),
                        },
                      ),
                    ),
                    Expanded(
                      child: Meter(
                        label: name,
                        value: n,
                        max: maxPlace,
                        color: c.seriesExisting,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );

    // Status moves in the period, newest first.
    final movesPanel = _Panel(
      title: 'Status changes',
      icon: Icons.swap_horiz,
      trailing: moves.isEmpty ? null : '${moves.length} in this period',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        child: moves.isEmpty
            ? const _Note('No status changes in this period.')
            : FirstFew(
                showAllKey: const ValueKey('reports-moves-all'),
                title: 'Status changes',
                searchTexts: [
                  for (final ch in moves)
                    '${ch.student} ${ch.oldValue} ${ch.newValue}',
                ],
                children: [
                  for (final ch in moves)
                    _Opens(
                      key: ValueKey('reports-move-${ch.id}'),
                      onTap: () => openApplicationByKey(context, ref, ch.key),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 64,
                            child: Text(
                              DateFormat('d MMM').format(ch.at.toLocal()),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: c.textMuted,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ch.student,
                                  style: theme.textTheme.bodyMedium,
                                ),
                                Text(
                                  '${ch.oldValue.isEmpty ? 'New' : ch.oldValue}'
                                  ' → ${ch.newValue.isEmpty ? 'Removed' : ch.newValue}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: c.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );

    // Waiting too long for an offer letter (today, whatever the period).
    final today = DateUtils.dateOnly(DateTime.now());
    final waiting = [
      for (final a in apps)
        if (a.offerOverdue(today)) (a, a.offerWaitDays(today)!),
    ]..sort((x, y) => y.$2.compareTo(x.$2));
    final waitingPanel = _Panel(
      title: 'Waiting for an offer letter',
      icon: Icons.hourglass_bottom,
      trailing: waiting.isEmpty
          ? null
          : '${waiting.length} over '
                '${ApplicationRepository.offerReminderDays} days',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        child: waiting.isEmpty
            ? const _Note('Nobody has waited too long for an offer letter.')
            : FirstFew(
                showAllKey: const ValueKey('reports-waiting-all'),
                title: 'Waiting for an offer letter',
                searchTexts: [
                  for (final (a, _) in waiting) '${a.student} ${a.assignee}',
                ],
                children: [
                  for (final (a, days) in waiting)
                    _Opens(
                      key: ValueKey('reports-waiting-${a.key}'),
                      onTap: () => showApplicationDetails(context, ref, a),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              a.student,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            who(a.assignee),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.textMuted,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            '$days d',
                            style: Dt.tab(theme.textTheme.bodyMedium!)
                                .copyWith(color: c.negativeFg),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );

    final cards = [
      BoardCard('offers', offersChart, label: 'Offer letters and COEs'),
      BoardCard('pipeline', pipeline, label: 'Where applications stand now'),
      BoardCard('people', peoplePanel, label: 'Who handles them'),
      BoardCard('moves', movesPanel, column: 1, label: 'Status changes'),
      BoardCard(
        'waiting',
        waitingPanel,
        column: 1,
        label: 'Waiting for an offer letter',
      ),
      BoardCard(
        'places',
        placesPanel,
        column: 1,
        label: 'Destinations in progress',
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KpiGrid(
          grouped: true,
          orderKey: 'reports.applications',
          columns: compact ? 2 : tiles.length,
          children: tiles,
        ),
        const SizedBox(height: 12),
        CardBoard(
          boardKey: 'reports.applications',
          maxColumns: 2,
          cards: cards,
        ),
        BoardFoot(boardKey: 'reports.applications', cards: cards),
      ],
    );
  }
}

/// A line of a list that opens what it is about.
class _Opens extends StatelessWidget {
  const _Opens({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(Dt.rSm),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: MediaQuery.sizeOf(context).width < 600 ? 48 : 32,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(widthFactor: 1, heightFactor: 1, child: child),
      ),
    ),
  );
}

/// A legend of named colours.
class _SeriesLegend extends StatelessWidget {
  const _SeriesLegend(this.items);
  final List<(String, Color)> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 12,
      children: [
        for (final (label, color) in items)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(Dt.rMark),
                ),
              ),
              const SizedBox(width: 5),
              Text(label, style: theme.textTheme.labelSmall),
            ],
          ),
      ],
    );
  }
}

// ------------------------------------------------------------ revenue ----

/// The money for the period: net total against the period before, the
/// payments, refunds and average, a chart, and what it was for and how it
/// was paid.
class _RevenueReport extends ConsumerWidget {
  const _RevenueReport({
    super.key,
    required this.from,
    required this.to,
    required this.previousFrom,
    required this.previousTo,
    required this.against,
    required this.period,
    required this.compact,
  });

  final DateTime from;
  final DateTime to;
  final DateTime previousFrom;
  final DateTime previousTo;
  final String against;
  final ReportPeriod period;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    ref.watch(dataVersionProvider);
    final currency = ref.watch(currencyProvider);
    final repo = ref.read(revenueRepositoryProvider);
    final entries = repo.entriesBetween(from, to);
    final previous = repo.entriesBetween(previousFrom, previousTo);
    int net(List<RevenueEntry> es) => es.fold(0, (s, e) => s + e.amountCents);
    final payments = entries.where((e) => !e.isRefund).toList();
    final refunds = entries.where((e) => e.isRefund).toList();
    final previousPayments = previous.where((e) => !e.isRefund).length;
    final gross = payments.fold(0, (s, e) => s + e.amountCents);
    final refunded = -refunds.fold(0, (s, e) => s + e.amountCents);
    String money(int cents) => formatMoney(cents, currency);

    Widget delta(int now, int before) {
      final style = theme.textTheme.labelSmall?.copyWith(color: c.textMuted);
      if (before == 0 && now == 0) {
        return Text('Same as $against', style: style, maxLines: 1);
      }
      final diff = now - before;
      if (diff == 0) return Text('Same as $against', style: style);
      final pct = before == 0
          ? ''
          : ' (${(diff.abs() * 100 / before.abs()).round()}%)';
      return Text(
        '${diff > 0 ? '↑' : '↓'} ${money(diff.abs())}$pct vs $against',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: style?.copyWith(color: diff > 0 ? c.positiveFg : c.negativeFg),
      );
    }

    final tiles = <Widget>[
      _Tile(
        label: 'Net revenue',
        value: money(net(entries)),
        caption: 'payments less refunds',
        footer: delta(net(entries), net(previous)),
      ),
      _Tile(
        label: 'Payments',
        value: '${payments.length}',
        caption: money(gross),
        footer: _Delta(
          current: payments.length,
          previous: previousPayments,
          against: against,
        ),
      ),
      _Tile(
        label: 'Average payment',
        value: payments.isEmpty ? '–' : money(gross ~/ payments.length),
        caption: payments.isEmpty
            ? 'no payments'
            : 'largest ${money(payments.map((e) => e.amountCents).reduce((a, b) => a > b ? a : b))}',
      ),
      _Tile(
        label: 'Refunds',
        value: '${refunds.length}',
        caption: refunds.isEmpty ? 'none' : money(refunded),
      ),
    ];

    final buckets = _buckets(from, to);
    final chart = _Panel(
      // By month over a year, or custom dates over two months.
      title: buckets.any((b) => !_sameDay(b.$1, b.$2))
          ? 'Money by month'
          : 'Money by day',
      icon: Icons.bar_chart,
      child: _ValueBars(
        key: const ValueKey('revenue-chart'),
        color: Dt.money(theme.brightness),
        axisFormat: (v) => formatMoneyShort(v.round(), currency),
        bars: [
          for (final b in buckets)
            if (b.$1.weekday <= DateTime.friday ||
                !_sameDay(b.$1, b.$2) ||
                entries.any((e) => _within(e.date, b.$1, b.$2)))
              () {
                final cents = net([
                  for (final e in entries)
                    if (_within(e.date, b.$1, b.$2)) e,
                ]);
                return _ValueBar(
                  _bucketLabel(b),
                  cents < 0 ? 0 : cents.toDouble(),
                  text: formatMoneyShort(cents, currency),
                  tooltip: '${_bucketTooltip(b)}: ${money(cents)}',
                );
              }(),
        ],
      ),
    );

    List<(String, int, int)> groupBy(String Function(RevenueEntry) key) {
      final totals = <String, (int, int)>{};
      for (final e in entries) {
        final k = key(e);
        final (n, cents) = totals[k] ?? (0, 0);
        totals[k] = (n + (e.isRefund ? 0 : 1), cents + e.amountCents);
      }
      return [for (final e in totals.entries) (e.key, e.value.$1, e.value.$2)]
        ..sort((a, b) => b.$3.compareTo(a.$3));
    }

    Widget breakdown(
      String title,
      IconData icon,
      List<(String, int, int)> rows,
    ) {
      final max = rows.fold(0, (m, r) => r.$3 > m ? r.$3 : m);
      // The biggest eight; what's left is said, so they add up.
      final rest = rows.skip(8);
      return _Panel(
        title: title,
        icon: icon,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (rows.isEmpty) const _Note('No payments in this period.'),
              for (final (label, n, cents) in rows.take(8))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Meter(
                    label: '$label · $n',
                    value: cents < 0 ? 0 : cents,
                    max: max,
                    valueLabel: money(cents),
                    color: Dt.money(theme.brightness),
                  ),
                ),
              if (rest.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    '${rest.length} more: '
                    '${money(rest.fold(0, (s, r) => s + r.$3))}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final purposes = breakdown(
      'What it was for',
      Icons.label_outline,
      groupBy((e) => e.purpose.trim().isEmpty ? 'Not recorded' : e.purpose),
    );
    final methods = breakdown(
      'How it was paid',
      Icons.payments_outlined,
      groupBy((e) => paymentMethodOf(e.note)),
    );

    final day = period == ReportPeriod.day;
    final cards = [
      if (!day) BoardCard('money', chart, label: 'Money over time'),
      BoardCard(
        'purposes',
        purposes,
        column: day ? 0 : 1,
        label: 'What it was for',
      ),
      BoardCard(
        'methods',
        methods,
        column: day ? 1 : 0,
        label: 'How it was paid',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KpiGrid(
          grouped: true,
          orderKey: 'reports.revenue',
          columns: compact ? 2 : tiles.length,
          children: tiles,
        ),
        const SizedBox(height: 12),
        CardBoard(boardKey: 'reports.revenue', maxColumns: 2, cards: cards),
        BoardFoot(boardKey: 'reports.revenue', cards: cards),
      ],
    );
  }
}

// ------------------------------------------------------ active staff ----

/// How many staff saw clients each day, out of those working.
class _ActiveStaffPanel extends StatelessWidget {
  const _ActiveStaffPanel({required this.report});
  final Report report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final days = report.days.where((d) => !d.isHoliday).toList();
    int active(ReportDay d) => report.staff.where((s) {
      final cell = report.cellFor(s.staffId, d.dayId);
      return cell != null && !cell.off && cell.total > 0;
    }).length;
    final counts = [
      for (final d in days) (d, active(d), d.staffCount - d.offCount),
    ];
    final worked = counts.where((x) => x.$2 > 0).toList();
    final average = worked.isEmpty
        ? 0.0
        : worked.fold(0, (s, x) => s + x.$2) / worked.length;
    return _Panel(
      title: 'Staff active by day',
      icon: Icons.how_to_reg_outlined,
      trailing: worked.isEmpty
          ? null
          : '${_avgText(double.parse(average.toStringAsFixed(1)))} a day on average',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: counts.isEmpty
            ? const _Note('No working days in this period.')
            : Column(
                key: const ValueKey('reports-active-staff'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (d, n, working) in counts)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Meter(
                        label: DateFormat('EEE d MMM').format(d.date),
                        value: n,
                        max: working <= 0 ? 1 : working,
                        valueLabel: '$n of $working',
                        color: c.accent,
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    'Active means they recorded at least one client. Staff '
                    'marked off that day are not counted as working.',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
