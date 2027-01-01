part of 'reports_screen.dart';

// ------------------------------------------------------ student tracker ----

/// Loads Student tracker for the report when it isn't loaded yet (the
/// same list the Student tracker page keeps).
final _reportStudentsProvider = FutureProvider.autoDispose<void>((ref) async {
  if (ref.read(studentsCacheProvider) != null) return;
  final data = await ref.read(studentsProvider).read();
  ref.read(studentsCacheProvider.notifier).put(data);
});

Color _stageColor(BuildContext context, StudentStage s) {
  final c = context.clarity;
  return switch (s) {
    StudentStage.active => c.seriesExisting,
    StudentStage.hold => c.warningFg,
    StudentStage.granted => c.positiveFg,
    StudentStage.closed => c.neutralFg,
  };
}

/// Reports › Student tracker: where students stand now, how that changed
/// since the server began recording it, and each contact person's
/// students by stage.
class _StudentsReport extends ConsumerWidget {
  const _StudentsReport({super.key, required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    final loading = ref.watch(_reportStudentsProvider);
    final data = ref.watch(studentsCacheProvider);
    if (data == null) {
      return _Panel(
        title: 'Students',
        icon: Icons.school_outlined,
        child: loading.hasError
            ? Padding(
                padding: const EdgeInsets.all(20),
                child: LoadFailed(
                  'Couldn’t load the students. Check the internet.',
                  onRetry: () => ref.refresh(_reportStudentsProvider.future),
                ),
              )
            : const Padding(
                padding: EdgeInsets.all(20),
                child: Skeleton(lines: 4),
              ),
      );
    }
    final today = DateUtils.dateOnly(DateTime.now());
    final current = [
      for (final s in data.students)
        if (!s.finished) s,
    ];
    final now = {
      for (final st in StudentStage.values)
        st: current.where((s) => s.stage == st).length,
    };

    final tiles = KpiGrid(
      grouped: true,
      orderKey: 'reports.students',
      columns: compact ? 2 : 4,
      ids: [for (final st in StudentStage.values) st.label],
      children: [
        for (final st in StudentStage.values)
          _Tile(
            label: st.label,
            value: '${now[st]}',
            caption: st.caption,
            color: _stageColor(context, st),
          ),
      ],
    );

    // ---- Over time ---------------------------------------------------------
    final history = ref.watch(studentStageHistoryProvider);
    final overTime = _Panel(
      title: 'Stages over time',
      icon: Icons.stacked_bar_chart,
      child: history.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(20),
          child: Skeleton(lines: 4),
        ),
        error: (_, _) => Padding(
          padding: const EdgeInsets.all(20),
          child: LoadFailed(
            'Couldn’t load the history. Check the internet.',
            onRetry: () => ref.refresh(studentStageHistoryProvider.future),
          ),
        ),
        data: (days) {
          if (days.isEmpty) {
            return const _Note(
              'Nothing recorded yet. Counts are kept each time the '
              'students are read.',
            );
          }
          final points = stageHistoryPoints(days);
          final first = days.first, last = days.last;
          String change(StudentStage st) {
            final d = last.counts[st]! - first.counts[st]!;
            return '${st.label.toLowerCase()} '
                '${d == 0 ? 'unchanged' : '${d > 0 ? '+' : '−'}${d.abs()}'}';
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: _StageLegend(),
              ),
              _StageBars(points: points, weekly: points.length < days.length),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                child: Text(
                  [
                    if (days.length > 1)
                      'Since ${DateFormat('d MMM y').format(first.day)}: '
                          '${StudentStage.values.map(change).join(' · ')}.',
                    'Recorded each time the students are read, since '
                        '${DateFormat('d MMM y').format(first.day)}'
                        '${points.length < days.length ? ', shown by week' : ''}. '
                        'Only today’s status is kept with them, so nothing '
                        'earlier is shown.',
                  ].join(' '),
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              ),
            ],
          );
        },
      ),
    );

    // ---- By contact person -----------------------------------------------
    final work = studentWorkload(current, today);
    final quietToo = data.seesAll;
    const w = 88.0;
    final byPerson = _Panel(
      title: 'Students per contact person',
      icon: Icons.groups_outlined,
      trailing: '${work.where((x) => x.contact.isNotEmpty).length} people',
      child: work.isEmpty
          ? const _Note('No students yet.')
          // The panel's width; a phone scrolls sideways to see every stage.
          : LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: box.maxWidth < 620 ? 620 : box.maxWidth,
                  child: Column(
                    key: const ValueKey('students-by-person'),
                    children: [
                      _Row(
                        header: true,
                        widths: [
                          for (final _ in StudentStage.values) w,
                          w,
                          if (quietToo) w + 10,
                        ],
                        cells: [
                          Text('Contact person', style: _headStyle(theme)),
                          for (final st in StudentStage.values)
                            Text(
                              st.label,
                              textAlign: TextAlign.right,
                              style: _headStyle(theme),
                            ),
                          Text('Total', style: _headStyle(theme)),
                          if (quietToo)
                            Text(
                              'No note\nin $studentFollowUpDays days',
                              textAlign: TextAlign.right,
                              style: _headStyle(theme),
                            ),
                        ],
                      ),
                      for (final (i, p) in work.indexed)
                        _Row(
                          key: ValueKey('students-person-${p.contact}'),
                          last: i == work.length - 1,
                          widths: [
                            for (final _ in StudentStage.values) w,
                            w,
                            if (quietToo) w + 10,
                          ],
                          cells: [
                            Text(
                              p.contact.isEmpty
                                  ? 'No contact person'
                                  : p.contact,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: p.contact.isEmpty
                                  ? theme.textTheme.bodyMedium?.copyWith(
                                      color: muted,
                                    )
                                  : theme.textTheme.bodyMedium,
                            ),
                            for (final st in StudentStage.values)
                              _count(theme, p.byStage[st]!),
                            _count(theme, p.total, bold: true),
                            if (quietToo)
                              _count(
                                theme,
                                p.quiet,
                                color: context.clarity.warningFg,
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tiles,
        const SizedBox(height: 12),
        // Both are as wide as the page: moved up and down.
        CardBoard(
          boardKey: 'reports.students',
          maxColumns: 1,
          cards: [
            BoardCard('over-time', overTime),
            BoardCard('by-person', byPerson),
          ],
        ),
        const BoardFoot(boardKey: 'reports.students', cards: []),
        const SizedBox(height: 8),
        Align(
          child: TextButton.icon(
            key: const ValueKey('students-report-open'),
            onPressed: () =>
                ref.read(appActionsProvider).selectTab(AppTab.students),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Open Students'),
          ),
        ),
      ],
    );
  }
}

class _StageLegend extends StatelessWidget {
  const _StageLegend();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      children: [
        for (final st in StudentStage.values)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: _stageColor(context, st),
                  borderRadius: BorderRadius.circular(Dt.rMark),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                st.label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: Dt.textMuted(theme),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// One stacked bar per recorded day (or week): the four stages, bottom to
/// top. Hover or press and hold a bar for its numbers.
class _StageBars extends StatelessWidget {
  const _StageBars({required this.points, required this.weekly});

  final List<StudentStageDay> points;
  final bool weekly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    final max = points.fold(1, (m, p) => p.total > m ? p.total : m);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
      child: LayoutBuilder(
        builder: (context, box) {
          final each = box.maxWidth / points.length;
          final dense = each < 26;
          // Labels as wide as they need: every bar's when there's room,
          // otherwise every second or third.
          final step = each >= 44 ? 1 : (each >= 28 ? 2 : 3);
          String label(DateTime d) =>
              DateFormat(weekly ? 'd MMM' : (each >= 44 ? 'E d' : 'd MMM'))
                  .format(d);
          return SizedBox(
            height: 170,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, p) in points.indexed)
                  Expanded(
                    child: ChartTip(
                      key: ValueKey('stage-bar-$i'),
                      message: [
                        '${DateFormat('EEE d MMM y').format(p.day)}'
                            '${weekly ? ' (latest that week)' : ''}: '
                            '${p.total} ${p.total == 1 ? 'student' : 'students'}',
                        for (final st in StudentStage.values)
                          '${st.label}: ${p.counts[st]}',
                      ].join('\n'),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: dense ? 1 : 4,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Expanded(
                              child: LayoutBuilder(
                                builder: (context, box) => Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    for (final st
                                        in StudentStage.values.reversed)
                                      Container(
                                        height:
                                            box.maxHeight * p.counts[st]! / max,
                                        color: _stageColor(context, st),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            SizedBox(
                              height: 14,
                              child: (i % step != 0)
                                  ? null
                                  : OverflowBox(
                                      maxWidth: each * step,
                                      child: Text(
                                        label(p.day),
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(color: muted),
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
          );
        },
      ),
    );
  }
}
