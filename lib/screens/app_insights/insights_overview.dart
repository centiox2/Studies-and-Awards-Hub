part of 'app_insights_screen.dart';

/// "↑ 12 (20%) vs the 30 days before"; null when there's nothing to compare.
String? _change(UsageOverview u, int now, int before) {
  if (!u.comparable) return null;
  final diff = now - before;
  final vs = 'vs the ${u.days} days before';
  if (diff == 0) return 'The same as the ${u.days} days before';
  final share = before == 0 ? '' : '${(diff.abs() * 100 / before).round()}%';
  return '${diff > 0 ? '↑' : '↓'} '
      '${share.isEmpty ? count(diff.abs()) : share} $vs';
}

int _sum(Iterable<UsageDay> days, int Function(UsageDay d) of) =>
    days.fold(0, (s, d) => s + of(d));

class _Overview extends ConsumerWidget {
  const _Overview(this.u);

  final UsageOverview u;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final problems = ref.watch(appProblemsProvider).value ?? const [];
    final open = [
      for (final p in problems)
        if (!p.fixed && !p.ended) p,
    ];
    final opens = _sum(u.shown, (d) => d.opens);
    final time = _sum(u.shown, (d) => d.seconds);
    final forms = _sum(u.shown, (d) => d.forms);
    final finished = math.min(forms, _sum(u.shown, (d) => d.finished));
    void go(InsightsView v) => ref.read(insightsViewProvider.notifier).open(v);
    final pages = [
      for (final p in u.pages)
        if (p.seconds > 0) p,
    ];
    final features = [
      for (final f in u.features)
        if (f.uses > 0) f,
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final two = box.maxWidth >= 860;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            KpiGrid(
              minWidth: two ? 200 : 150,
              children: [
                KpiCard(
                  key: const ValueKey('insights-people'),
                  label: 'People using it',
                  value: count(u.people),
                  caption: u.days > 30 ? 'In the last 30 days' : null,
                ),
                KpiCard(
                  label: 'Times opened',
                  value: count(opens),
                  caption: _change(u, opens, _sum(u.earlier, (d) => d.opens)),
                ),
                KpiCard(
                  label: 'Time in the app',
                  value: spell(time),
                  caption: _change(u, time, _sum(u.earlier, (d) => d.seconds)),
                ),
                KpiCard(
                  label: 'Forms saved',
                  value: forms == 0
                      ? '–'
                      : '${(finished * 100 / forms).round()}%',
                  caption: forms == 0
                      ? 'None opened'
                      : '${count(finished)} of ${count(forms)} opened',
                  onTap: () => go(InsightsView.paths),
                ),
                KpiCard(
                  label: 'Open problems',
                  value: '${open.length}',
                  caption: open.isEmpty
                      ? 'Nothing to fix'
                      : 'Met by ${many(open.fold(0, (m, p) => math.max(m, p.people)), 'person', 'people')} at most',
                  onTap: () => go(InsightsView.problems),
                ),
              ],
            ),
            const SizedBox(height: Dt.s16),
            _EachDay(u),
            const SizedBox(height: Dt.s16),
            _SideBySide(
              two: two,
              children: [
                _WorthALook(worthALook(u, problems)),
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
                _Top(
                  title: 'Pages, by time',
                  onAll: () => go(InsightsView.use),
                  rows: [
                    for (final p in pages.take(6))
                      RankRow(
                        name: pageName(p.code),
                        icon: _pageIcon(p.code),
                        says: spell(p.seconds),
                        share: p.seconds / pages.first.seconds,
                        second: 'Opened ${many(p.uses, 'time')}',
                      ),
                  ],
                ),
                _Top(
                  title: 'Features used most',
                  onAll: () => go(InsightsView.use),
                  rows: [
                    for (final f in features.take(6))
                      RankRow(
                        name: featureName(f.feature),
                        says: count(f.uses),
                        share: f.uses / features.first.uses,
                        second: _featureFacts(f),
                      ),
                  ],
                ),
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

IconData _pageIcon(String code) =>
    AppTab.values.asNameMap()[code]?.icon ?? Icons.web_asset_outlined;

/// "On Revenue · by 3 people".
String _featureFacts(UsageItem f) => [
  'On ${pageName(f.page)}',
  if (f.people > 0) 'by ${many(f.people, 'person', 'people')}',
].join(' · ');

class _Top extends StatelessWidget {
  const _Top({required this.title, required this.rows, required this.onAll});

  final String title;
  final List<Widget> rows;
  final VoidCallback onAll;

  @override
  Widget build(BuildContext context) => AppPanel(
    title: title,
    compactHeader: true,
    trailingWidget: AppButton(
      'See all',
      kind: ButtonKind.quiet,
      size: ButtonSize.small,
      onPressed: onAll,
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(Dt.s20, Dt.s8, Dt.s20, Dt.s12),
      child: rows.isEmpty
          ? const PanelEmpty(
              icon: Icons.hourglass_empty,
              title: 'Nothing in these days',
            )
          : Column(children: rows),
    ),
  );
}

enum _Measure { people, opens, time }

/// A bar a day; over 90 days, a bar a week.
class _EachDay extends StatefulWidget {
  const _EachDay(this.u);

  final UsageOverview u;

  @override
  State<_EachDay> createState() => _EachDayState();
}

class _EachDayState extends State<_EachDay> {
  _Measure _of = _Measure.people;

  @override
  Widget build(BuildContext context) {
    final days = widget.u.shown;
    final weeks = days.length > 31;
    final groups = <List<UsageDay>>[
      if (!weeks)
        for (final d in days) [d]
      else
        // Whole weeks back from today; what's left over is the first.
        for (var end = days.length % 7; end <= days.length; end += 7)
          if (end > 0) days.sublist(math.max(0, end - 7), end),
    ];
    num value(List<UsageDay> g) => switch (_of) {
      // People a week: the most on a day, as the same ones come back.
      _Measure.people => g.fold(0, (m, d) => math.max(m, d.people)),
      _Measure.opens => _sum(g, (d) => d.opens),
      _Measure.time => _sum(g, (d) => d.seconds),
    };
    String says(num v) => switch (_of) {
      _Measure.people =>
        '${many(v.round(), 'person', 'people')}'
            '${weeks ? ' on the busiest day' : ''}',
      _Measure.opens => 'Opened ${many(v.round(), 'time')}',
      _Measure.time => spell(v.round()),
    };
    return AppPanel(
      title: weeks ? 'Each week' : 'Each day',
      trailingWidget: AppSegments<_Measure>(
        options: const [
          (_Measure.people, 'People', ValueKey('insights-by-people')),
          (_Measure.opens, 'Opened', ValueKey('insights-by-opens')),
          (_Measure.time, 'Time', ValueKey('insights-by-time')),
        ],
        selected: _of,
        onChanged: (v) => setState(() => _of = v),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Dt.s20, Dt.s24, Dt.s20, Dt.s16),
        child: BarsChart(
          key: ValueKey('insights-days-${_of.name}'),
          said:
              '${weeks ? 'Each week' : 'Each day'}: ${[for (final g in groups)
                if (value(g) > 0) '${DateFormat('d MMM').format(g.first.day)} ${says(value(g))}'].join(', ')}',
          axis: _of == _Measure.time
              ? (v) => v == 0 ? '0' : spell(v.round())
              : (v) => count(v.round()),
          bars: [
            for (final g in groups)
              (
                label: DateFormat('d MMM').format(g.first.day),
                tip:
                    '${weeks ? 'From ' : ''}${DateFormat('EEE d MMM').format(g.first.day)}\n'
                    '${says(value(g))}',
                value: value(g),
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
