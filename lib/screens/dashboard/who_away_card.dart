import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../models/holidays.dart';
import '../../services/leave_service.dart';
import '../../widgets/motion.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/panels.dart';
import '../leave/leave_screen.dart';
import '../leave/leave_widgets.dart';
import 'overview_cards.dart' show OverviewViewAll;

/// "Who's away" on the Overview: who is on approved leave today, then who
/// is away over the next four weeks. Opens the Leave page.
class WhoAwayPanel extends ConsumerWidget {
  const WhoAwayPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final load = ref.watch(upcomingLeaveProvider);
    final data = load.value;
    void open() => showLeaveDialog(context);

    Widget body;
    if (data == null) {
      body = load.isLoading
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Skeleton(lines: 2),
            )
          : const InlineEmpty(
              'Leave shows here when you’re online.',
              icon: Icons.cloud_off_outlined,
            );
    } else {
      final today = data.today;
      final away = data.awayOn(today);
      final soon = [
        for (final r in data.team)
          if (r.start.isAfter(today)) r,
      ]..sort((a, b) => a.start.compareTo(b.start));
      final waiting = data.toApprove.length;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (waiting > 0) ...[
            Material(
              color: c.warningBg,
              borderRadius: BorderRadius.circular(Dt.rSm),
              child: InkWell(
                key: const ValueKey('overview-leave-waiting'),
                borderRadius: BorderRadius.circular(Dt.rSm),
                onTap: () => showLeaveDialog(context, tab: LeaveTab.approvals),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.pending_actions_outlined,
                        size: 16,
                        color: c.warningFg,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          waiting == 1
                              ? '1 request waiting for your answer'
                              : '$waiting requests waiting for your answer',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: c.warningFg,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right, size: 18, color: c.warningFg),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          _Heading('Today', away.isEmpty ? 'Everyone’s in' : '${away.length}'),
          if (away.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                'Nobody’s on leave today.',
                style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
              ),
            )
          else
            for (final r in away.take(4))
              _AwayLine(
                key: ValueKey('overview-away-${r.id}'),
                request: r,
                detail: r.end == today
                    // (Over a weekend and the holidays after it.)
                    ? _backOn(today)
                    : 'Until ${leaveDates(r.end, r.end, today: today)}',
              ),
          if (away.length > 4) _More(away.length - 4, onTap: open),
          _Heading(
            'Next four weeks',
            soon.isEmpty ? 'None' : '${soon.length}',
            top: true,
          ),
          if (soon.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                'No approved leave coming up.',
                style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
              ),
            )
          else
            for (final r in soon.take(4))
              _AwayLine(
                key: ValueKey('overview-soon-${r.id}'),
                request: r,
                detail: leaveDates(r.start, r.end, today: today),
              ),
          if (soon.length > 4) _More(soon.length - 4, onTap: open),
        ],
      );
    }

    return AppPanel(
      key: const ValueKey('overview-who-away'),
      title: 'Who’s away',
      compactHeader: true,
      trailingWidget: OverviewViewAll(
        key: const ValueKey('overview-open-leave'),
        tooltip: 'Open Leave',
        onPressed: open,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
        child: body,
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.label, this.count, {this.top = false});

  final String label;
  final String count;
  final bool top;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Container(
      margin: EdgeInsets.only(top: top ? 10 : 0),
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      decoration: top
          ? BoxDecoration(
              border: Border(top: BorderSide(color: c.borderSubtle)),
            )
          : null,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Text(
            count,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      ),
    );
  }
}

class _AwayLine extends StatelessWidget {
  const _AwayLine({super.key, required this.request, required this.detail});

  final LeaveRequest request;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          LeaveTypeIcon(request.type, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              request.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            detail,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      ),
    );
  }
}

class _More extends StatelessWidget {
  const _More(this.n, {required this.onTap});

  final int n;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton(
      style: TextButton.styleFrom(padding: EdgeInsets.zero),
      onPressed: onTap,
      child: Text('$n more'),
    ),
  );
}

/// "Back tomorrow", "Back on Monday", "Back on Tue 29 Dec": the first
/// working day after [today].
String _backOn(DateTime today) {
  final day = HolidayBook.nextWorkday(today);
  final away = DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  return away == 1
      ? 'Back tomorrow'
      : away < 7
      ? 'Back on ${DateFormat('EEEE').format(day)}'
      : 'Back on ${DateFormat('EEE d MMM').format(day)}';
}
