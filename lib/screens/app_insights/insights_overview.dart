part of 'app_insights_screen.dart';

int _sum(Iterable<UsageDay> days, int Function(UsageDay d) of) =>
    days.fold(0, (s, d) => s + of(d));

class _Overview extends ConsumerWidget {
  const _Overview(this.u);

  final UsageOverview u;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final problems = ref.watch(appProblemsProvider).value ?? const [];
    final week = ref.watch(weekSummariesProvider).value?.firstOrNull;
    final more = ref.watch(usageMoreProvider).value;
    return LayoutBuilder(
      builder: (context, box) {
        final two = box.maxWidth >= 860;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Trends(u),
            const SizedBox(height: Dt.s16),
            _SideBySide(
              two: two,
              children: [
                _WorthALook(worthALook(u, problems)),
                _MostUsed(u),
                AppPanel(
                  title: 'When it’s used',
                  subtitle: 'Darker is longer',
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      Dt.s20,
                      Dt.s16,
                      Dt.s20,
                      Dt.s16,
                    ),
                    child: HoursChart(hours: u.hours),
                  ),
                ),
                if (more != null) _WhoUsesIt(more),
                if (week != null) _LastWeek(week),
                if (more != null && more.regular.isNotEmpty)
                  _HowOften(more, days: math.min(30, u.days)),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// Cards in two columns, each as tall as it needs to be (every second one
/// on the right); one column where there's no room.
class _SideBySide extends StatelessWidget {
  const _SideBySide({required this.two, required this.children});

  final bool two;
  final List<Widget> children;

  Widget _column(Iterable<Widget> cards) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, card) in cards.indexed) ...[
        if (i > 0) const SizedBox(height: Dt.s16),
        card,
      ],
    ],
  );

  @override
  Widget build(BuildContext context) => !two
      ? _column(children)
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final side in [0, 1]) ...[
              if (side > 0) const SizedBox(width: Dt.s16),
              Expanded(
                child: _column([
                  for (final (i, card) in children.indexed)
                    if (i % 2 == side) card,
                ]),
              ),
            ],
          ],
        );
}

enum _Measure {
  people('People'),
  opens('Times opened'),
  time('Time in the app'),
  forms('Forms saved');

  const _Measure(this.label);
  final String label;
}

/// The main figures, each with what changed; the chosen one is drawn over
/// the days under them, with the days before as a grey line.
class _Trends extends StatefulWidget {
  const _Trends(this.u);

  final UsageOverview u;

  @override
  State<_Trends> createState() => _TrendsState();
}

class _TrendsState extends State<_Trends> {
  _Measure _of = _Measure.people;

  static num _share(Iterable<UsageDay> g) {
    final opened = _sum(g, (d) => d.forms);
    return opened == 0
        ? 0
        : 100 * math.min(opened, _sum(g, (d) => d.finished)) / opened;
  }

  num _value(List<UsageDay> g) => switch (_of) {
    // People a week: the most on a day, as the same ones come back.
    _Measure.people => g.fold(0, (m, d) => math.max(m, d.people)),
    _Measure.opens => _sum(g, (d) => d.opens),
    _Measure.time => _sum(g, (d) => d.seconds),
    _Measure.forms => _share(g),
  };

  @override
  Widget build(BuildContext context) {
    final u = widget.u;
    final c = context.clarity;
    final theme = Theme.of(context);
    final days = u.shown;
    final weeks = days.length > 31;
    List<List<UsageDay>> grouped(List<UsageDay> days) => [
      if (!weeks)
        for (final d in days) [d]
      else
        // Whole weeks back from today; what's left over is the first.
        for (var end = days.length % 7; end <= days.length; end += 7)
          if (end > 0) days.sublist(math.max(0, end - 7), end),
    ];
    final now = grouped(days);
    final before = u.comparable ? grouped(u.earlier) : null;
    String says(num v) => switch (_of) {
      _Measure.people =>
        '${many(v.round(), 'person', 'people')}'
            '${weeks ? ' on the busiest day' : ''}',
      _Measure.opens => many(v.round(), 'time'),
      _Measure.time => spell(v.round()),
      _Measure.forms => '${v.round()}% saved',
    };
    (String, int?) figure(_Measure m) => switch (m) {
      // (People of the days before aren't known: the same one may have come
      // on several. The busiest day is.)
      _Measure.people => (count(u.people), null),
      _Measure.opens => (
        count(_sum(u.shown, (d) => d.opens)),
        changeOf(
          _sum(u.shown, (d) => d.opens),
          _sum(u.earlier, (d) => d.opens),
        ),
      ),
      _Measure.time => (
        spell(_sum(u.shown, (d) => d.seconds)),
        changeOf(
          _sum(u.shown, (d) => d.seconds),
          _sum(u.earlier, (d) => d.seconds),
        ),
      ),
      _Measure.forms =>
        _sum(u.shown, (d) => d.forms) == 0
            ? ('–', null)
            : (
                '${_share(u.shown).round()}%',
                changeOf(_share(u.shown), _share(u.earlier)),
              ),
    };
    Widget tile(_Measure m) {
      final (value, change) = figure(m);
      final chosen = m == _of;
      return Semantics(
        button: true,
        selected: chosen,
        child: InkWell(
          key: ValueKey('insights-by-${m.name}'),
          onTap: () => setState(() => _of = m),
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                // (Under the chosen one the chart begins.)
                bottom: BorderSide(
                  color: chosen ? c.seriesExisting : c.border,
                  width: chosen ? 2 : 1,
                ),
              ),
            ),
            padding: EdgeInsets.fromLTRB(
              Dt.s20,
              Dt.s16,
              Dt.s16,
              chosen ? Dt.s12 - 1 : Dt.s12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  m.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: chosen ? c.text : c.textMuted,
                  ),
                ),
                const SizedBox(height: Dt.s4),
                Wrap(
                  spacing: Dt.s8,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  children: [
                    Text(
                      value,
                      maxLines: 1,
                      style: Dt.tab(theme.textTheme.headlineSmall!),
                    ),
                    if (u.comparable && change != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Dt.s4),
                        child: ChangeWord(change),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    final unit = weeks ? 'Each week' : 'Each day';
    String day(DateTime d, [String form = 'd MMM']) =>
        DateFormat(form).format(d);
    return ClarityCard(
      padding: EdgeInsets.zero,
      // (For the press on a figure to show on the card.)
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, box) {
                final row = box.maxWidth >= 640 ? 4 : 2;
                return Column(
                  children: [
                    for (var i = 0; i < _Measure.values.length; i += row)
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var j = i; j < i + row; j++) ...[
                              if (j > i)
                                ColoredBox(
                                  color: c.border,
                                  child: const SizedBox(width: 1),
                                ),
                              Expanded(child: tile(_Measure.values[j])),
                            ],
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Dt.s20,
                Dt.s24,
                Dt.s20,
                Dt.s16,
              ),
              child: TrendChart(
                key: ValueKey('insights-days-${_of.name}'),
                now: 'These ${u.days} days',
                earlier: 'The ${u.days} days before',
                said:
                    '$unit: ${[for (final g in now)
                      if (_value(g) > 0) '${day(g.first.day)} ${says(_value(g))}'].join(', ')}',
                says: says,
                axis: switch (_of) {
                  _Measure.time => (v) => v == 0 ? '0' : spell(v.round()),
                  _Measure.forms => (v) => '${v.round()}%',
                  _ => (v) => count(v.round()),
                },
                points: [
                  for (final (i, g) in now.indexed)
                    (
                      label: day(g.first.day),
                      day:
                          '${weeks ? 'Week from ' : ''}'
                          '${day(g.first.day, 'EEE d MMM')}',
                      value: _value(g),
                      before: before == null ? null : _value(before[i]),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

IconData _pageIcon(String code) =>
    AppTab.values.asNameMap()[code]?.icon ?? Icons.web_asset_outlined;

/// The lines for [pages], the longest first.
List<ShareRow> _pageRows(Iterable<UsageItem> pages, {VoidCallback? onTap}) {
  final most = pages.fold(1, (m, p) => math.max(m, p.seconds));
  return [
    for (final p in pages)
      (
        name: pageName(p.code),
        icon: _pageIcon(p.code),
        share: p.seconds / most,
        figures: [spell(p.seconds), count(p.uses), count(p.people)],
        change: changeOf(p.uses, p.before),
        more:
            '${many(p.uses, 'time')}'
            '${p.people > 0 ? ' · ${many(p.people, 'person', 'people')}' : ''}',
        onTap: onTap,
      ),
  ];
}

const _pageHeads = ['Time', 'Opened', 'People'];

List<ShareRow> _featureRows(Iterable<UsageItem> features) {
  final most = features.fold(1, (m, f) => math.max(m, f.uses));
  return [
    for (final f in features)
      (
        name: featureName(f.feature),
        icon: _pageIcon(f.page),
        share: f.uses / most,
        figures: [count(f.uses), if (f.people > 0) count(f.people) else '–'],
        change: changeOf(f.uses, f.before),
        more: [
          'On ${pageName(f.page)}',
          if (f.people > 0) 'by ${many(f.people, 'person', 'people')}',
        ].join(' '),
        onTap: null,
      ),
  ];
}

const _featureHeads = ['Pressed', 'People'];

const _inPanel = EdgeInsets.fromLTRB(Dt.s20, Dt.s12, Dt.s20, Dt.s16);

/// Pages and features, the most used first.
class _MostUsed extends ConsumerStatefulWidget {
  const _MostUsed(this.u);

  final UsageOverview u;

  @override
  ConsumerState<_MostUsed> createState() => _MostUsedState();
}

class _MostUsedState extends ConsumerState<_MostUsed> {
  bool _features = false;

  @override
  Widget build(BuildContext context) {
    final u = widget.u;
    final rows = _features
        ? _featureRows(u.features.where((f) => f.uses > 0).take(7))
        : _pageRows(u.pages.where((p) => p.seconds > 0).take(7));
    return AppPanel(
      title: 'Most used',
      trailingWidget: AppSegments<bool>(
        options: const [
          (false, 'Pages', ValueKey('insights-most-pages')),
          (true, 'Features', ValueKey('insights-most-features')),
        ],
        selected: _features,
        onChanged: (v) => setState(() => _features = v),
      ),
      child: Padding(
        padding: _inPanel,
        child: rows.isEmpty
            ? const PanelEmpty(
                icon: Icons.hourglass_empty,
                title: 'Nothing in these days',
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ShareTable(
                    name: _features ? 'Feature' : 'Page',
                    heads: _features ? _featureHeads : _pageHeads,
                    changes: u.comparable,
                    rows: rows,
                  ),
                  const SizedBox(height: Dt.s4),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: AppButton(
                      'See all',
                      key: const ValueKey('insights-see-all'),
                      kind: ButtonKind.quiet,
                      size: ButtonSize.small,
                      onPressed: () => ref
                          .read(insightsViewProvider.notifier)
                          .open(InsightsView.use),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

enum _By { role, device, version }

/// The same use by role, kind of device and version.
class _WhoUsesIt extends StatefulWidget {
  const _WhoUsesIt(this.more);

  final UsageMore more;

  @override
  State<_WhoUsesIt> createState() => _WhoUsesItState();
}

class _WhoUsesItState extends State<_WhoUsesIt> {
  _By _by = _By.role;

  @override
  Widget build(BuildContext context) {
    final more = widget.more;
    List<ShareRow> shares(
      List<UsageShare> all,
      String Function(String) name,
      IconData Function(String) icon,
    ) {
      final most = all.fold(1, (m, s) => math.max(m, s.seconds));
      return [
        for (final s in all)
          (
            name: name(s.name),
            icon: icon(s.name),
            share: s.seconds / most,
            figures: [spell(s.seconds), count(s.opens), count(s.people)],
            change: null,
            more:
                '${many(s.opens, 'time')} · '
                '${many(s.people, 'person', 'people')}',
            onTap: null,
          ),
      ];
    }

    final most = more.versions.fold(1, (m, v) => math.max(m, v.$2));
    final rows = switch (_by) {
      _By.role => shares(more.roles, (r) => r, (_) => Icons.group_outlined),
      _By.device => shares(more.platforms, _platformName, _platformIcon),
      _By.version => <ShareRow>[
        for (final (version, visits) in more.versions)
          (
            name: version,
            icon: Icons.sell_outlined,
            share: visits / most,
            figures: [count(visits)],
            change: null,
            more: '',
            onTap: null,
          ),
      ],
    };
    return AppPanel(
      title: 'Who uses it',
      trailingWidget: AppSegments<_By>(
        options: const [
          (_By.role, 'Role', ValueKey('insights-by-role')),
          (_By.device, 'Device', ValueKey('insights-by-device')),
          (_By.version, 'Version', ValueKey('insights-by-version')),
        ],
        selected: _by,
        onChanged: (v) => setState(() => _by = v),
      ),
      child: Padding(
        padding: _inPanel,
        child: rows.isEmpty
            ? const PanelEmpty(
                icon: Icons.group_outlined,
                title: 'Nothing in these days',
              )
            : ShareTable(
                key: ValueKey('insights-who-${_by.name}'),
                name: switch (_by) {
                  _By.role => 'Role',
                  _By.device => 'Device',
                  _By.version => 'Version',
                },
                heads: _by == _By.version
                    ? const ['Visits']
                    : const ['Time', 'Opened', 'People'],
                rows: rows,
              ),
      ),
    );
  }
}

IconData _platformIcon(String p) => switch (p.toLowerCase()) {
  'android' || 'ios' => Icons.smartphone_outlined,
  'web' => Icons.public,
  _ => Icons.computer_outlined,
};

/// How many people come on how many days: whether it's part of their day.
class _HowOften extends StatelessWidget {
  const _HowOften(this.more, {required this.days});

  final UsageMore more;
  final int days;

  @override
  Widget build(BuildContext context) {
    final steps = days <= 7
        ? [for (var d = 1; d <= days; d++) (d, d)]
        : const [(1, 2), (3, 5), (6, 10), (11, 15), (16, 20), (21, 30)];
    final bars = [
      for (final (from, to) in steps)
        (
          label: from == to ? '$from' : '$from–$to',
          people: more.regular.fold(
            0,
            (s, r) => r.$1 >= from && r.$1 <= to ? s + r.$2 : s,
          ),
        ),
    ];
    return AppPanel(
      title: 'How often people come',
      subtitle: 'People by the number of days they came, of the last $days',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Dt.s20, Dt.s24, Dt.s20, Dt.s16),
        child: BarsChart(
          key: const ValueKey('insights-regular'),
          height: 130,
          said:
              'How often people come: ${[for (final b in bars)
                if (b.people > 0) '${many(b.people, 'person', 'people')} on ${b.label} days'].join(', ')}',
          bars: [
            for (final b in bars)
              (
                label: b.label,
                tip:
                    '${b.label} ${b.label == '1' ? 'day' : 'days'}\n'
                    '${many(b.people, 'person', 'people')}',
                value: b.people,
              ),
          ],
        ),
      ),
    );
  }
}

/// What Monday's summary said.
class _LastWeek extends ConsumerWidget {
  const _LastWeek(this.week);

  final InsightsWeek week;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    void go(InsightsView v) => ref.read(insightsViewProvider.notifier).open(v);
    final from = week.week, to = from.add(const Duration(days: 6, hours: 2));
    final errors = week.list('errors');
    final devices = week.list('devices');
    final fresh = week.count('new_errors'), alerts = week.count('alerts');
    final frozen = week.count('frozen');
    Widget row(
      String key,
      IconData icon,
      Tone tone,
      String title,
      String second,
      InsightsView to,
    ) => AppListRow(
      key: ValueKey('insights-week-$key'),
      leading: Icon(
        icon,
        size: 20,
        color: tone == Tone.neutral ? c.textMuted : c.tone(tone).solid,
      ),
      title: title,
      second: second,
      onTap: () => go(to),
    );
    return AppPanel(
      key: const ValueKey('insights-week'),
      title: 'Last week',
      subtitle:
          '${DateFormat('d MMM').format(from)} – '
          '${DateFormat('d MMM').format(to)}, made on Monday morning',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Dt.s8),
        child: AppRows(
          edge: false,
          children: [
            if (week.count('people') > 0)
              row(
                'use',
                Icons.groups_outlined,
                Tone.neutral,
                '${many(week.count('people'), 'person', 'people')}, '
                    '${spell(week.count('seconds'))} in the app',
                week.count('seconds_before') == 0
                    ? 'Opened ${many(week.count('opens'), 'time')}'
                    : '${spell(week.count('seconds_before'))} the week before',
                InsightsView.use,
              ),
            row(
              'errors',
              fresh > 0 ? Icons.error_outline : Icons.check_circle_outline,
              fresh > 0 ? Tone.red : Tone.green,
              fresh > 0
                  ? many(fresh, 'new problem')
                  : 'No new problems in the app',
              errors.isEmpty
                  ? 'Nobody met an error'
                  : 'Most met: ${errors.first['message']}',
              InsightsView.problems,
            ),
            if (devices.isNotEmpty || frozen > 0)
              row(
                'devices',
                Icons.speed_outlined,
                Tone.amber,
                devices.isEmpty
                    ? 'The app stood still on ${many(frozen, 'page')}'
                    : 'Slow for ${{for (final d in devices) '${d['who']}'}.join(', ')}',
                'See what their devices are',
                InsightsView.devices,
              ),
            row(
              'alerts',
              alerts > 0
                  ? Icons.gpp_maybe_outlined
                  : Icons.verified_user_outlined,
              alerts > 0 ? Tone.amber : Tone.green,
              alerts > 0
                  ? many(alerts, 'security alert')
                  : 'Nothing unusual in security',
              week.count('checks') == 0
                  ? 'The check-up found nothing to do'
                  : '${many(week.count('checks'), 'thing')} to look at in '
                        'the check-up',
              InsightsView.security,
            ),
          ],
        ),
      ),
    );
  }
}

class _WorthALook extends ConsumerWidget {
  const _WorthALook(this.findings);

  final List<Finding> findings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    return AppPanel(
      key: const ValueKey('insights-look'),
      title: 'Worth a look',
      child: Padding(
        padding: const EdgeInsets.only(top: Dt.s8, bottom: Dt.s8),
        child: findings.isEmpty
            ? const PanelEmpty(
                icon: Icons.check,
                title: 'Nothing stands out',
                message: 'No open problems, and forms are being saved.',
              )
            : AppRows(
                edge: false,
                children: [
                  for (final (i, f) in findings.indexed)
                    AppListRow(
                      key: ValueKey('insights-finding-$i'),
                      leading: Icon(
                        switch (f.about) {
                          FindingAbout.problems => Icons.error_outline,
                          FindingAbout.forms => Icons.edit_note,
                          FindingAbout.use => Icons.trending_down,
                        },
                        size: 20,
                        color: f.bad
                            ? c.tone(Tone.red).solid
                            : c.tone(Tone.amber).solid,
                      ),
                      title: f.title,
                      second: f.why,
                      onTap: () => ref.read(insightsViewProvider.notifier).open(
                        switch (f.about) {
                          FindingAbout.problems => InsightsView.problems,
                          FindingAbout.forms => InsightsView.paths,
                          FindingAbout.use => InsightsView.use,
                        },
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
