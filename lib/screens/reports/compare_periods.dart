part of 'reports_screen.dart';

/// Two periods, any dates, side by side: clients, applications and (for
/// those who see it) money, overall and per person.
typedef DateSpan = (DateTime, DateTime);

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// The ways to pick a period quickly.
enum ComparePreset {
  thisWeek('This week'),
  lastWeek('Last week'),
  thisMonth('This month'),
  lastMonth('Last month'),
  thisQuarter('This quarter'),
  lastQuarter('Last quarter'),
  thisYear('This year'),
  lastYear('Last year'),
  justBefore('The period just before'),
  yearBefore('The same dates a year earlier');

  const ComparePreset(this.label);
  final String label;

  /// Only for the second period: worked out from the first.
  bool get relative => this == justBefore || this == yearBefore;
}

/// The dates of [p] on [today] ("this" periods run to today), or, for
/// the relative ones, from [other].
DateSpan comparePresetSpan(ComparePreset p, DateTime today, DateSpan other) {
  final t = _day(today);
  final monday = t.subtract(Duration(days: t.weekday - 1));
  final q = (t.month - 1) ~/ 3 * 3 + 1;
  return switch (p) {
    ComparePreset.thisWeek => (monday, t),
    ComparePreset.lastWeek => (
      monday.subtract(const Duration(days: 7)),
      monday.subtract(const Duration(days: 1)),
    ),
    ComparePreset.thisMonth => (DateTime(t.year, t.month), t),
    ComparePreset.lastMonth => (
      DateTime(t.year, t.month - 1),
      DateTime(t.year, t.month, 0),
    ),
    ComparePreset.thisQuarter => (DateTime(t.year, q), t),
    ComparePreset.lastQuarter => (
      DateTime(t.year, q - 3),
      DateTime(t.year, q, 0),
    ),
    ComparePreset.thisYear => (DateTime(t.year), t),
    ComparePreset.lastYear => (
      DateTime(t.year - 1),
      DateTime(t.year - 1, 12, 31),
    ),
    ComparePreset.justBefore => spanBefore(other),
    ComparePreset.yearBefore => (
      _yearEarlier(other.$1),
      _yearEarlier(other.$2),
    ),
  };
}

DateTime _yearEarlier(DateTime d) => DateTime(
  d.year - 1,
  d.month,
  d.day.clamp(1, DateTime(d.year - 1, d.month + 1, 0).day),
);

/// The period just before [s], like for like: a month (or part of one,
/// from the 1st) goes to the same days of the month before; a run of
/// whole months to as many months before; anything else to as many days
/// just before.
DateSpan spanBefore(DateSpan s) {
  final (from, to) = s;
  if (from.day == 1) {
    final months = (to.year - from.year) * 12 + to.month - from.month + 1;
    final wholeLast = to.day == DateTime(to.year, to.month + 1, 0).day;
    final start = DateTime(from.year, from.month - months);
    final endMonth = DateTime(to.year, to.month - months + 1, 0);
    return (
      start,
      wholeLast
          ? endMonth
          : DateTime(
              endMonth.year,
              endMonth.month,
              to.day.clamp(1, endMonth.day),
            ),
    );
  }
  final days = to.difference(from).inDays + 1;
  return (
    DateTime(from.year, from.month, from.day - days),
    DateTime(from.year, from.month, from.day - 1),
  );
}

/// "December 2026", "2026", "Q4 2026", "Week of 1 Dec", or "3 – 17 Nov 2026".
String spanLabel(DateSpan s) {
  final (from, to) = s;
  final lastOfMonth = DateTime(to.year, to.month + 1, 0).day;
  if (from.day == 1 &&
      from.month == 1 &&
      to.month == 12 &&
      to.day == 31 &&
      from.year == to.year) {
    return '${from.year}';
  }
  if (from.day == 1 &&
      from.year == to.year &&
      from.month == to.month &&
      to.day == lastOfMonth) {
    return DateFormat('MMMM y').format(from);
  }
  if (from.day == 1 &&
      (from.month - 1) % 3 == 0 &&
      to.year == from.year &&
      to.month == from.month + 2 &&
      to.day == lastOfMonth) {
    return 'Q${(from.month - 1) ~/ 3 + 1} ${from.year}';
  }
  if (from.weekday == DateTime.monday && to.difference(from).inDays == 6) {
    return 'Week of ${DateFormat('d MMM y').format(from)}';
  }
  if (_sameDay(from, to)) return DateFormat('EEE d MMM y').format(from);
  final head = from.year == to.year
      ? (from.month == to.month ? 'd' : 'd MMM')
      : 'd MMM y';
  return '${DateFormat(head).format(from)} – ${DateFormat('d MMM y').format(to)}';
}

/// One period's figures.
class CompareFigures {
  const CompareFigures({
    required this.newClients,
    required this.existingClients,
    required this.perDay,
    required this.staffWithClients,
    required this.applied,
    required this.offers,
    required this.coes,
    this.revenueCents,
    this.payments,
  });

  final int newClients;
  final int existingClients;
  final double perDay;
  final int staffWithClients;
  final int? applied;
  final int? offers;
  final int? coes;

  /// Null for those who don't see money.
  final int? revenueCents;
  final int? payments;

  int get clients => newClients + existingClients;
}

/// [report]'s clients, [apps] dated in the period (null: not shown), and
/// [money] (null: not shown).
CompareFigures compareFigures(
  Report report, {
  List<Application>? apps,
  List<RevenueEntry>? money,
}) {
  bool inside(DateTime? d) =>
      d != null &&
      !_day(d).isBefore(_day(report.from)) &&
      !_day(d).isAfter(_day(report.to));
  return CompareFigures(
    newClients: report.newClients,
    existingClients: report.existingClients,
    perDay: report.dailyAverage,
    staffWithClients: report.staffWithClients,
    applied: apps?.where((a) => inside(a.appDate)).length,
    offers: apps?.where((a) => inside(a.offerDate)).length,
    coes: apps?.where((a) => inside(a.coeDate)).length,
    revenueCents: money?.fold<int>(0, (s, e) => s + e.amountCents),
    // Payments only: a refund isn't a payment (as on the Revenue page).
    payments: money?.where((e) => e.amountCents > 0).length,
  );
}

/// "+12 (+25%)", "−3 (−10%)", "No change", "+4 (new)".
String compareChange(num a, num b, {String Function(num)? format}) {
  final f = format ?? (num v) => v is double ? v.toStringAsFixed(1) : '$v';
  final diff = a - b;
  if (diff == 0) return 'No change';
  final sign = diff > 0 ? '+' : '−';
  final amount = '$sign${f(diff.abs())}';
  if (b == 0) return '$amount (new)';
  final pct = (diff / b.abs() * 100).round();
  return '$amount ($sign${pct.abs()}%)';
}

class _CompareView extends ConsumerStatefulWidget {
  const _CompareView({super.key, required this.compact});
  final bool compact;

  @override
  ConsumerState<_CompareView> createState() => _CompareViewState();
}

class _CompareViewState extends ConsumerState<_CompareView> {
  static const _pref = 'reports.compare';
  late DateSpan _a;
  late DateSpan _b;

  /// How each was chosen (null: by its dates). "This month" is this month
  /// again when the page opens next month, and "the period just before"
  /// follows the first one.
  ComparePreset? _byA;
  ComparePreset? _byB;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final saved = (ref.read(uiPrefProvider).get(_pref) ?? '').split('|');
    final dates = [for (final s in saved.take(4)) DateTime.tryParse(s)];
    if (dates.length == 4 && dates.every((d) => d != null)) {
      _a = (dates[0]!, dates[1]!);
      _b = (dates[2]!, dates[3]!);
      ComparePreset? preset(int i) => ComparePreset.values
          .where((p) => p.name == saved.elementAtOrNull(i))
          .firstOrNull;
      _byA = preset(4);
      _byB = preset(5);
    } else {
      _byA = ComparePreset.thisMonth;
      _byB = ComparePreset.justBefore;
      _a = _b = (now, now);
    }
    _follow(now);
  }

  /// The dates of those chosen by name, as of [now].
  void _follow(DateTime now) {
    if (_byA case final p? when !p.relative) _a = comparePresetSpan(p, now, _a);
    if (_byB case final p?) _b = comparePresetSpan(p, now, _a);
  }

  void _set(VoidCallback change) {
    setState(() {
      change();
      _follow(DateTime.now());
    });
    final f = DateFormat('yyyy-MM-dd');
    ref
        .read(uiPrefProvider)
        .set(
          _pref,
          [
            ...[_a.$1, _a.$2, _b.$1, _b.$2].map(f.format),
            _byA?.name ?? '',
            _byB?.name ?? '',
          ].join('|'),
        );
  }

  Future<void> _pick(bool first) async {
    final now = DateTime.now();
    final current = first ? _a : _b;
    final choice = await showMenu<String>(
      context: context,
      position: _menuPosition(first),
      items: [
        for (final p in ComparePreset.values)
          if (!p.relative || !first)
            PopupMenuItem(
              key: ValueKey('compare-preset-${p.name}'),
              height: Dt.menuRow,
              value: p.name,
              child: Text(p.label),
            ),
        const PopupMenuDivider(),
        PopupMenuItem(
          key: const ValueKey('compare-preset-custom'),
          height: Dt.menuRow,
          value: 'custom',
          child: const Text('Choose dates…'),
        ),
      ],
    );
    if (!mounted || choice == null) return;
    final preset = ComparePreset.values
        .where((p) => p.name == choice)
        .firstOrNull;
    var span = current;
    if (preset == null) {
      final today = _day(now);
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: today,
        initialDateRange: DateTimeRange(
          start: current.$1.isAfter(today) ? today : current.$1,
          end: current.$2.isAfter(today) ? today : current.$2,
        ),
        helpText: first ? 'First period' : 'Second period',
        saveText: 'Compare',
      );
      if (picked == null || !mounted) return;
      span = (_day(picked.start), _day(picked.end));
    }
    _set(() {
      if (first) {
        _a = span;
        _byA = preset;
      } else {
        _b = span;
        _byB = preset;
      }
    });
  }

  final _keyA = GlobalKey();
  final _keyB = GlobalKey();

  RelativeRect _menuPosition(bool first) {
    final box =
        (first ? _keyA : _keyB).currentContext?.findRenderObject()
            as RenderBox?;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    if (box == null) return RelativeRect.fill;
    final topLeft = box.localToGlobal(
      Offset(0, box.size.height + 4),
      ancestor: overlay,
    );
    return RelativeRect.fromRect(
      topLeft & const Size(240, 0),
      Offset.zero & overlay.size,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final allowed = ref.watch(availableAppTabsProvider);
    final seesApps = allowed.contains(AppTab.applications);
    final seesMoney = ref.watch(seesRevenueProvider);
    ref.watch(dataVersionProvider);
    final apps = seesApps
        ? ref.read(applicationRepositoryProvider).all()
        : null;
    final revenue = ref.read(revenueRepositoryProvider);
    final currency = ref.watch(currencyProvider);
    final ra = ref.watch(reportProvider(_a));
    final rb = ref.watch(reportProvider(_b));
    final a = compareFigures(
      ra,
      apps: apps,
      money: seesMoney ? revenue.entriesBetween(_a.$1, _a.$2) : null,
    );
    final b = compareFigures(
      rb,
      apps: apps,
      money: seesMoney ? revenue.entriesBetween(_b.$1, _b.$2) : null,
    );
    final labelA = spanLabel(_a), labelB = spanLabel(_b);
    final colorA = c.accent, colorB = c.seriesExisting;

    String money(num cents) => formatMoney(cents.round(), currency);
    final rows = <_CompareRow>[
      _CompareRow('Clients', a.clients, b.clients, strong: true),
      _CompareRow('New clients', a.newClients, b.newClients),
      _CompareRow('Existing clients', a.existingClients, b.existingClients),
      _CompareRow(
        'Clients per day',
        a.perDay,
        b.perDay,
        format: (v) => v.toStringAsFixed(1),
      ),
      _CompareRow(
        'Staff who saw clients',
        a.staffWithClients,
        b.staffWithClients,
      ),
      if (a.applied != null) ...[
        _CompareRow('Applications made', a.applied!, b.applied!),
        _CompareRow('Offers', a.offers!, b.offers!),
        _CompareRow('COEs', a.coes!, b.coes!),
      ],
      if (a.revenueCents != null) ...[
        _CompareRow(
          'Money in',
          a.revenueCents!,
          b.revenueCents!,
          format: money,
          strong: true,
        ),
        _CompareRow('Payments', a.payments!, b.payments!),
      ],
    ];

    // Everyone with clients in either period, most in the first first.
    final byId = <int, (String, ReportStaff?, ReportStaff?)>{};
    for (final s in ra.staff) {
      byId[s.staffId] = (s.name, s, null);
    }
    for (final s in rb.staff) {
      final had = byId[s.staffId];
      byId[s.staffId] = (s.name, had?.$2, s);
    }
    final staff =
        [
          for (final e in byId.values)
            if ((e.$2?.total ?? 0) + (e.$3?.total ?? 0) > 0) e,
        ]..sort((x, y) {
          final r = (y.$2?.total ?? 0).compareTo(x.$2?.total ?? 0);
          return r != 0 ? r : (y.$3?.total ?? 0).compareTo(x.$3?.total ?? 0);
        });

    Future<void> download() => saveTableAsExcel(
      context,
      ExportTable(
        title: 'Compare: $labelA with $labelB',
        filters: [
          'First: ${DateFormat('d MMM y').format(_a.$1)} – '
              '${DateFormat('d MMM y').format(_a.$2)}',
          'Second: ${DateFormat('d MMM y').format(_b.$1)} – '
              '${DateFormat('d MMM y').format(_b.$2)}',
        ],
        sheet: 'Compare',
        headers: ['', labelA, labelB, 'Change'],
        rows: [
          for (final r in rows)
            [
              r.label,
              r.format == null ? r.a : r.format!(r.a),
              r.format == null ? r.b : r.format!(r.b),
              compareChange(r.a, r.b, format: r.format),
            ],
          const [],
          const ['Clients by person'],
          for (final s in staff)
            [
              s.$1,
              s.$2?.total ?? 0,
              s.$3?.total ?? 0,
              compareChange(s.$2?.total ?? 0, s.$3?.total ?? 0),
            ],
        ],
        widths: const {0: 26, 1: 18, 2: 18, 3: 18},
      ),
      fileBase: 'compare',
    );

    final row = Flex(
      direction: widget.compact ? Axis.vertical : Axis.horizontal,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Flexed(
          compact: widget.compact,
          child: _SpanCard(
            key: _keyA,
            id: 'a',
            caption: 'First period',
            label: labelA,
            span: _a,
            color: colorA,
            onTap: () => _pick(true),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(6),
          child: Center(
            child: IconButton(
              key: const ValueKey('compare-swap'),
              tooltip: 'Swap the periods',
              // (One that followed the first keeps its dates now.)
              onPressed: () => _set(() {
<<<<<<< HEAD
                final (a, b, byA, byB) = (_a, _b, _byA, _byB);
                _a = b;
                _b = a;
                _byA = byB?.relative ?? false ? null : byB;
=======
                final (a, byA) = (_a, _byA);
                _a = _b;
                _byA = (_byB?.relative ?? false) ? null : _byB;
                _b = a;
>>>>>>> launch-data
                _byB = byA;
              }),
              icon: Icon(
                widget.compact ? Icons.swap_vert : Icons.swap_horiz,
                color: c.textMuted,
              ),
            ),
          ),
        ),
        _Flexed(
          compact: widget.compact,
          child: _SpanCard(
            key: _keyB,
            id: 'b',
            caption: 'Compared with',
            label: labelB,
            span: _b,
            color: colorB,
            onTap: () => _pick(false),
          ),
        ),
      ],
    );

    // Side by side, both cards as tall as the taller one.
    final pickers = widget.compact ? row : IntrinsicHeight(child: row);

    return Column(
      key: const ValueKey('compare-view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        pickers,
        const SizedBox(height: 12),
        _Panel(
          title: 'Side by side',
          icon: Icons.compare_arrows,
          trailingWidget: TextButton.icon(
            key: const ValueKey('compare-excel'),
            onPressed: download,
            icon: const Icon(Icons.download_outlined, size: 16),
            label: Text(widget.compact ? 'Excel' : 'Download Excel'),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
            child: Column(
              children: [
                _CompareHeader(
                  labelA: labelA,
                  labelB: labelB,
                  colorA: colorA,
                  colorB: colorB,
                  compact: widget.compact,
                ),
                for (final r in rows)
                  _CompareLine(
                    row: r,
                    colorA: colorA,
                    colorB: colorB,
                    compact: widget.compact,
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _Panel(
          title: 'Clients by person',
          icon: Icons.groups_outlined,
          trailing: staff.isEmpty ? null : '${staff.length} people',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
            child: staff.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'No clients were entered in either period.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  )
                : Column(
                    children: [
                      _CompareHeader(
                        labelA: labelA,
                        labelB: labelB,
                        colorA: colorA,
                        colorB: colorB,
                        compact: widget.compact,
                      ),
                      for (final s in staff)
                        _CompareLine(
                          row: _CompareRow(
                            s.$1,
                            s.$2?.total ?? 0,
                            s.$3?.total ?? 0,
                            tipA: s.$2 == null
                                ? null
                                : '${s.$2!.newClients} new · '
                                      '${s.$2!.existingClients} existing',
                            tipB: s.$3 == null
                                ? null
                                : '${s.$3!.newClients} new · '
                                      '${s.$3!.existingClients} existing',
                          ),
                          colorA: colorA,
                          colorB: colorB,
                          compact: widget.compact,
                          scale: [
                            for (final x in staff) ...[
                              x.$2?.total ?? 0,
                              x.$3?.total ?? 0,
                            ],
                          ].fold<int>(0, math.max),
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _Flexed extends StatelessWidget {
  const _Flexed({required this.compact, required this.child});
  final bool compact;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      compact ? child : Expanded(child: child);
}

/// One period: its name, its dates, and a tap to change it.
class _SpanCard extends StatelessWidget {
  const _SpanCard({
    super.key,
    required this.id,
    required this.caption,
    required this.label,
    required this.span,
    required this.color,
    required this.onTap,
  });

  final String id;
  final String caption;
  final String label;
  final DateSpan span;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final days = span.$2.difference(span.$1).inDays + 1;
    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(Dt.rMd),
      child: InkWell(
        key: ValueKey('compare-pick-$id'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(Dt.rMd),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Dt.rMd),
            border: Border.all(color: c.border),
          ),
          child: Row(
            children: [
              Container(
                width: 4,
                height: 40,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      caption,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      key: ValueKey('compare-label-$id'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      '${DateFormat('d MMM y').format(span.$1)} – '
                      '${DateFormat('d MMM y').format(span.$2)} · '
                      '$days ${days == 1 ? 'day' : 'days'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.edit_calendar_outlined, size: 18, color: c.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompareRow {
  const _CompareRow(
    this.label,
    this.a,
    this.b, {
    this.format,
    this.strong = false,
    this.tipA,
    this.tipB,
  });

  final String label;
  final num a;
  final num b;
  final String Function(num)? format;
  final bool strong;
  final String? tipA;
  final String? tipB;

  String show(num v) => format == null ? '$v' : format!(v);
}

class _CompareHeader extends StatelessWidget {
  const _CompareHeader({
    required this.labelA,
    required this.labelB,
    required this.colorA,
    required this.colorB,
    required this.compact,
  });

  final String labelA;
  final String labelB;
  final Color colorA;
  final Color colorB;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final head = theme.textTheme.labelSmall?.copyWith(color: c.textMuted);
    Widget dot(Color color, String text) => Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: head,
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Row(
        children: [
          const Spacer(flex: 5),
          Expanded(flex: 4, child: dot(colorA, labelA)),
          Expanded(flex: 4, child: dot(colorB, labelB)),
          if (!compact)
            Expanded(
              flex: 4,
              child: Text('Change', textAlign: TextAlign.end, style: head),
            ),
        ],
      ),
    );
  }
}

/// One figure for both periods, two thin bars under it, and the change.
class _CompareLine extends StatelessWidget {
  const _CompareLine({
    required this.row,
    required this.colorA,
    required this.colorB,
    required this.compact,
    this.scale,
  });

  final _CompareRow row;
  final Color colorA;
  final Color colorB;
  final bool compact;

  /// The largest value the bars are drawn against (null: this row's).
  final num? scale;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final top = math.max(scale ?? 0, math.max(row.a.abs(), row.b.abs()));
    final diff = row.a - row.b;
    final change = compareChange(row.a, row.b, format: row.format);
    final changeColor = diff > 0
        ? c.positiveFg
        : diff < 0
        ? c.negativeFg
        : c.textMuted;
    final value =
        (row.strong ? theme.textTheme.titleSmall : theme.textTheme.bodyMedium)
            ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    Widget bar(num v, Color color) => ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: LinearProgressIndicator(
        value: top == 0 ? 0 : (v.abs() / top).clamp(0, 1).toDouble(),
        minHeight: 3,
        color: color,
        backgroundColor: c.track,
      ),
    );
    Widget cell(num v, Color color, String? tip) => ChartTip(
      message: tip == null ? '' : '${row.show(v)}: $tip',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(row.show(v), style: value, textAlign: TextAlign.end),
          const SizedBox(height: 4),
          bar(v, color),
        ],
      ),
    );
    return Container(
      key: ValueKey('compare-row-${row.label}'),
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.borderSubtle)),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: row.strong
                      ? theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        )
                      : theme.textTheme.bodyMedium,
                ),
                if (compact)
                  Text(
                    change,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: changeColor,
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: cell(row.a, colorA, row.tipA),
            ),
          ),
          Expanded(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: cell(row.b, colorB, row.tipB),
            ),
          ),
          if (!compact)
            Expanded(
              flex: 4,
              child: Text(
                change,
                key: ValueKey('compare-change-${row.label}'),
                textAlign: TextAlign.end,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: changeColor,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
