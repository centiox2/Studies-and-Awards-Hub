import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../services/students_service.dart';
import '../../widgets/chart_tip.dart';
import '../../widgets/panels.dart';
import '../../l10n/words.dart';

/// Months or quarters along the chart.
enum StepsPeriod { month, quarter }

/// What each bar is split by.
enum StepsSplit { step, contact }

/// One bar's span: [from] to the day before [to].
typedef StepsBucket = ({DateTime from, DateTime to, String label, String long});

/// The last [count] months or quarters up to [today], oldest first.
List<StepsBucket> stepsBuckets(
  StepsPeriod period,
  DateTime today, {
  int? count,
}) {
  if (period == StepsPeriod.month) {
    final n = count ?? 6;
    return [
      for (var i = n - 1; i >= 0; i--)
        (
          from: DateTime(today.year, today.month - i),
          to: DateTime(today.year, today.month - i + 1),
          label: DateFormat('MMM')
              .format(DateTime(today.year, today.month - i)),
          long: DateFormat('MMMM y')
              .format(DateTime(today.year, today.month - i)),
        ),
    ];
  }
  final n = count ?? 4;
  final q0 = (today.month - 1) ~/ 3; // this quarter, 0–3
  return [
    for (var i = n - 1; i >= 0; i--)
      () {
        final from = DateTime(today.year, (q0 - i) * 3 + 1);
        final q = (from.month - 1) ~/ 3 + 1;
        return (
          from: from,
          to: DateTime(from.year, from.month + 3),
          label: 'Q$q ’${(from.year % 100).toString().padLeft(2, '0')}',
          long:
              'Q$q ${from.year} (${DateFormat('MMM').format(from)}–'
              '${DateFormat('MMM').format(DateTime(from.year, from.month + 2))})',
        );
      }(),
  ];
}

/// Steps reached in each bucket: per bucket, a count per step (column) or
/// per contact person, as the tracker's dates say.
List<Map<String, int>> stepsCounts(
  List<Student> students,
  List<StudentColumn> columns,
  List<StepsBucket> buckets,
  StepsSplit split,
) {
  final dateColumns = [
    for (final col in columns)
      if (col.isDate) col.name,
  ];
  final keys = [for (final b in buckets) dayKey(b.from)];
  final ends = [for (final b in buckets) dayKey(b.to)];
  final out = [for (final _ in buckets) <String, int>{}];
  if (keys.isEmpty) return out;
  for (final s in students) {
    final who = s.unassigned ? 'No contact person' : s.contactName;
    for (final name in dateColumns) {
      final k = s.day(name);
      if (k == null || k < keys.first || k >= ends.last) continue;
      for (var i = 0; i < buckets.length; i++) {
        if (k >= keys[i] && k < ends[i]) {
          final key = split == StepsSplit.step ? name : who;
          out[i][key] = (out[i][key] ?? 0) + 1;
          break;
        }
      }
    }
  }
  return out;
}

/// Steps reached by month or quarter, split by step or by who looks after
/// the students. Tap a bar for its numbers.
class StudentStepsChart extends StatefulWidget {
  const StudentStepsChart({
    super.key,
    required this.data,
    required this.students,
    required this.today,
    this.showContacts = false,
  });

  final StudentsData data;
  final List<Student> students;
  final DateTime today;

  /// May split by contact person (everyone's students are shown).
  final bool showContacts;

  @override
  State<StudentStepsChart> createState() => _StudentStepsChartState();
}

class _StudentStepsChartState extends State<StudentStepsChart> {
  StepsPeriod _period = StepsPeriod.month;
  StepsSplit _split = StepsSplit.step;

  /// The bar tapped: its numbers show under the chart.
  int? _picked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final label = theme.textTheme.bodySmall;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final split = widget.showContacts ? _split : StepsSplit.step;
    final buckets = stepsBuckets(_period, widget.today);
    final counts = stepsCounts(
      widget.students,
      widget.data.columns,
      buckets,
      split,
    );
    // Series in a steady order: the tracker's for steps, most first for
    // people; at most 8 named, the rest as "Others".
    final totals = <String, int>{};
    for (final m in counts) {
      for (final e in m.entries) {
        totals[e.key] = (totals[e.key] ?? 0) + e.value;
      }
    }
    var series = split == StepsSplit.step
        ? [
            for (final col in widget.data.columns)
              if (col.isDate && (totals[col.name] ?? 0) > 0) col.name,
          ]
        : (totals.keys.toList()
            ..sort((a, b) => totals[b]!.compareTo(totals[a]!)));
    const others = 'Others';
    final folded = series.length > 8;
    if (folded) series = [...series.take(7), others];
    int value(int i, String name) => name == others && folded
        ? counts[i].entries
              .where((e) => !series.take(7).contains(e.key))
              .fold(0, (n, e) => n + e.value)
        : counts[i][name] ?? 0;
    int total(int i) => counts[i].values.fold(0, (n, v) => n + v);
    final top = [for (var i = 0; i < buckets.length; i++) total(i)]
        .fold(1, (a, b) => b > a ? b : a);
    Color colour(String name) => name == others
        ? c.textMuted.withValues(alpha: .5)
        : AirtableTags.assigneeBar(name);
    final picked = _picked != null && _picked! < buckets.length
        ? _picked
        : null;

    final toggles = Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        SegmentedButton<StepsPeriod>(
          key: const ValueKey('steps-period'),
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: StepsPeriod.month, label: TrText('Months')),
            ButtonSegment(
              value: StepsPeriod.quarter,
              label: TrText('Quarters'),
            ),
          ],
          selected: {_period},
          onSelectionChanged: (v) => setState(() {
            _period = v.first;
            _picked = null;
          }),
        ),
        if (widget.showContacts)
          SegmentedButton<StepsSplit>(
            key: const ValueKey('steps-split'),
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(value: StepsSplit.step, label: TrText('By step')),
              ButtonSegment(
                value: StepsSplit.contact,
                label: TrText('By contact'),
              ),
            ],
            selected: {_split},
            onSelectionChanged: (v) => setState(() => _split = v.first),
          ),
      ],
    );

    return AppPanel(
      key: const ValueKey('students-quick-months'),
      title: _period == StepsPeriod.month
          ? 'Steps by month'
          : 'Steps by quarter',
      subtitle: _period == StepsPeriod.month
          ? 'Dates in the tracker, the last 6 months'
          : 'Dates in the tracker, the last 4 quarters',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            toggles,
            const SizedBox(height: 12),
            if (series.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  _period == StepsPeriod.month
                      ? 'No dates in the last 6 months.'
                      : 'No dates in the last 4 quarters.',
                  style: muted,
                ),
              )
            else ...[
              SizedBox(
                height: 120 + MediaQuery.textScalerOf(context).scale(48),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < buckets.length; i++)
                      Expanded(
                        child: ChartTip(
                          message: [
                            '${buckets[i].long}: ${total(i)}',
                            for (final name in series)
                              if (value(i, name) > 0)
                                '$name: ${value(i, name)}',
                          ].join('\n'),
                          child: InkWell(
                            key: ValueKey('students-quick-month-$i'),
                            borderRadius: BorderRadius.circular(Dt.rSm),
                            onTap: () => setState(
                              () => _picked = _picked == i ? null : i,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Text(
                                  '${total(i)}',
                                  style: Dt.tab(theme.textTheme.labelMedium!),
                                ),
                                const SizedBox(height: 3),
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOutCubic,
                                  height: 100 * total(i) / top + 2,
                                  margin: EdgeInsets.symmetric(
                                    horizontal: _period == StepsPeriod.month
                                        ? 8
                                        : 14,
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  decoration: BoxDecoration(
                                    color: c.track,
                                    border: picked == i
                                        ? Border.all(color: c.accent, width: 2)
                                        : null,
                                    borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(3),
                                    ),
                                  ),
                                  child: Column(
                                    children: [
                                      for (final name in series.reversed)
                                        if (value(i, name) > 0)
                                          Expanded(
                                            flex: value(i, name),
                                            child: ColoredBox(
                                              color: colour(name),
                                              child: const SizedBox.expand(),
                                            ),
                                          ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 4),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    buckets[i].label,
                                    style: label?.copyWith(
                                      fontWeight: picked == i
                                          ? FontWeight.w600
                                          : null,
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
              const SizedBox(height: 10),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  for (final name in series)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: colour(name),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Flexible(child: Text(name, style: label)),
                      ],
                    ),
                ],
              ),
              if (picked != null) ...[
                const SizedBox(height: 12),
                Container(
                  key: const ValueKey('steps-picked'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: c.surfaceRaised,
                    border: Border.all(color: c.border),
                    borderRadius: BorderRadius.circular(Dt.rMd),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${buckets[picked].long} · ${total(picked)} '
                        '${total(picked) == 1 ? 'step' : 'steps'}',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      for (final e
                          in (counts[picked].entries.toList()
                            ..sort((a, b) => b.value.compareTo(a.value))))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: colour(
                                    series.contains(e.key) ? e.key : others,
                                  ),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  e.key,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              Text(
                                '${e.value}',
                                style: Dt.tab(theme.textTheme.labelMedium!),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
