import '../../widgets/parts/parts.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import '../../widgets/motion.dart';
import 'report_ui.dart';
import '../../l10n/words.dart';

/// The week for managers: for everyone they oversee, what was given,
/// sent (and how much by its due time), approved and returned that week,
/// and what's open, waiting, blocked and late now. Totals on top; a
/// person's row opens their late tasks.
class WeekSummaryPanel extends ConsumerStatefulWidget {
  const WeekSummaryPanel({
    super.key,
    required this.meta,
    required this.onOpenTask,
  });

  final ReportsMeta meta;

  /// Opens a task by its number.
  final ValueChanged<int> onOpenTask;

  @override
  ConsumerState<WeekSummaryPanel> createState() => _WeekSummaryPanelState();
}

class _WeekSummaryPanelState extends ConsumerState<WeekSummaryPanel> {
  late final Map<String, Object?> _memo = ref.read(reportMemoProvider);
  late DateTime _from =
      _memo['week-summary-from'] as DateTime? ?? mondayOf(widget.meta.today);
  String get _key => 'week-summary:${dateKey(_from)}';
  List<WeekSummaryRow>? _rows;
  Object? _error;
  int _seq = 0;

  /// Open: the person whose late tasks show.
  int? _open;

  /// Quiet people (nothing given, sent or open) are hidden until asked.
  bool _showQuiet = false;

  static DateTime mondayOf(DateTime d) =>
      DateTime(d.year, d.month, d.day - (d.weekday - DateTime.monday));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final key = _key;
    _memo['week-summary-from'] = _from;
    setState(() {
      // What was shown last time, while it's asked again.
      _rows = _memo[key] as List<WeekSummaryRow>?;
      _error = null;
    });
    try {
      final rows = await ref.read(dailyReportsProvider).weekSummary(_from);
      _memo[key] = rows;
      if (mounted && seq == _seq) setState(() => _rows = rows);
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = e);
    }
  }

  void _step(int weeks) {
    final next = DateTime(_from.year, _from.month, _from.day + 7 * weeks);
    if (next.isAfter(widget.meta.today)) return;
    _from = next;
    _open = null;
    _load();
  }

  @override
  Widget build(BuildContext context) {
    // Work was sent, given or reviewed: counted again.
    ref.listen(reportsChangedProvider, (_, _) => _load());
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final to = DateTime(_from.year, _from.month, _from.day + 6);
    final thisWeek = mondayOf(widget.meta.today) == _from;
    final fmt = DateFormat('d MMM');
    final rows = _rows;
    final shown = rows == null
        ? const <WeekSummaryRow>[]
        : [
            for (final r in rows)
              if (_showQuiet || !r.isQuiet) r,
          ];
    final quiet = (rows ?? const []).where((r) => r.isQuiet).length;
    int sum(int Function(WeekSummaryRow r) f) =>
        (rows ?? const []).fold(0, (a, r) => a + f(r));
    final sent = sum((r) => r.sent);
    final onTime = sum((r) => r.onTime);

    return Container(
      key: const ValueKey('week-summary'),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 6,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TrText(
                      'Week summary',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Mon ${fmt.format(_from)} – Sun ${fmt.format(to)}'
                      '${thisWeek ? ' · this week so far' : ''}',
                      key: const ValueKey('week-summary-range'),
                      style: muted,
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const ValueKey('week-summary-prev'),
                      tooltip: 'Week before',
                      onPressed: () => _step(-1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      key: const ValueKey('week-summary-next'),
                      tooltip: 'Week after',
                      onPressed: thisWeek ? null : () => _step(1),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: LoadFailed(describeReportError(_error!), onRetry: _load),
            )
          else if (rows == null)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Skeleton(),
            )
          else if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: TrText('No one to summarise.', style: muted),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: SummaryRow(
                tiles: [
                  SummaryTile(
                    sum((r) => r.given),
                    'Given',
                    key: const ValueKey('week-given'),
                  ),
                  SummaryTile(sent, 'Sent', key: const ValueKey('week-sent')),
                  SummaryTile(
                    sum((r) => r.approved),
                    'Approved',
                    key: const ValueKey('week-approved'),
                  ),
                  SummaryTile(
                    sum((r) => r.returned),
                    'Returned',
                    key: const ValueKey('week-returned'),
                  ),
                  SummaryTile(
                    sum((r) => r.late),
                    'Late now',
                    color: c.negativeFg,
                    key: const ValueKey('week-late'),
                  ),
                ],
              ),
            ),
            if (sent > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Text(
                  '${(onTime * 100 / sent).round()}% sent by its due time',
                  key: const ValueKey('week-on-time'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            Divider(height: 1, color: c.borderSubtle),
            _header(theme, c),
            for (final r in shown) ...[
              Divider(height: 1, color: c.borderSubtle),
              _row(theme, c, r),
              if (_open == r.userId && r.lateTasks.isNotEmpty)
                _late(theme, c, r),
            ],
            if (quiet > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: TextButton(
                  key: const ValueKey('week-summary-quiet'),
                  onPressed: () => setState(() => _showQuiet = !_showQuiet),
                  child: Text(
                    _showQuiet
                        ? 'Hide people with nothing this week'
                        : 'Show $quiet with nothing this week',
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  static const _cols = [
    ('Given', 'given'),
    ('Sent', 'sent'),
    ('On time', 'ontime'),
    ('Approved', 'approved'),
    ('Returned', 'returned'),
    ('Open', 'open'),
    ('Waiting', 'waiting'),
    ('Late', 'late'),
  ];

  Widget _header(ThemeData theme, Clarity c) {
    final style = theme.textTheme.labelSmall?.copyWith(
      color: c.textMuted,
      fontWeight: FontWeight.w600,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 640;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(child: TrText('Person', style: style)),
              for (final (label, _) in narrow ? _cols.where(_narrowCol) : _cols)
                SizedBox(
                  width: 64,
                  child: Text(label, textAlign: TextAlign.right, style: style),
                ),
            ],
          ),
        );
      },
    );
  }

  /// On a phone: the columns that matter most.
  static bool _narrowCol((String, String) col) =>
      const {'sent', 'returned', 'late'}.contains(col.$2);

  Widget _row(ThemeData theme, Clarity c, WeekSummaryRow r) {
    String value(String id) => switch (id) {
      'given' => '${r.given}',
      'sent' => '${r.sent}',
      'ontime' =>
        r.onTimeRate == null ? '–' : '${(r.onTimeRate! * 100).round()}%',
      'approved' => '${r.approved}',
      'returned' => '${r.returned}',
      'open' => '${r.open}',
      'waiting' => '${r.waiting}',
      'late' => '${r.late}',
      _ => '',
    };
    Color? colour(String id) => switch (id) {
      'late' when r.late > 0 => c.negativeFg,
      'returned' when r.returned > 0 => c.warningFg,
      'ontime' when (r.onTimeRate ?? 1) < .7 => c.warningFg,
      _ => null,
    };
    final num = Dt.tab(theme.textTheme.bodyMedium!);
    final open = _open == r.userId;
    return InkWell(
      key: ValueKey('week-row-${r.userId}'),
      onTap: r.lateTasks.isEmpty
          ? null
          : () => setState(() => _open = open ? null : r.userId),
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 640;
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 9, 16, 9),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              r.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (r.departmentName.isNotEmpty)
                              Text(
                                r.departmentName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: c.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (r.lateTasks.isNotEmpty)
                        Icon(
                          open ? Icons.expand_less : Icons.expand_more,
                          size: 16,
                          color: c.textMuted,
                        ),
                    ],
                  ),
                ),
                for (final (_, id) in narrow ? _cols.where(_narrowCol) : _cols)
                  SizedBox(
                    width: 64,
                    child: Text(
                      value(id),
                      key: ValueKey('week-${r.userId}-$id'),
                      textAlign: TextAlign.right,
                      style: num.copyWith(
                        color: colour(id),
                        fontWeight: colour(id) == null ? null : FontWeight.w600,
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

  Widget _late(ThemeData theme, Clarity c, WeekSummaryRow r) {
    final fmt = DateFormat('EEE d MMM');
    return Container(
      color: c.chrome,
      padding: const EdgeInsets.fromLTRB(28, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (id, title, due) in r.lateTasks)
            InkWell(
              key: ValueKey('week-late-$id'),
              onTap: () => widget.onOpenTask(id),
              borderRadius: BorderRadius.circular(Dt.rSm),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Icon(Icons.schedule, size: 14, color: c.negativeFg),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    if (due != null)
                      Text(
                        'due ${fmt.format(due)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.negativeFg,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (r.late > r.lateTasks.length)
            Text(
              'and ${r.late - r.lateTasks.length} more',
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
        ],
      ),
    );
  }
}
