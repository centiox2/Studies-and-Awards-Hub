import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import 'notifications_sheet.dart';
import 'report_editor.dart';
import 'report_ui.dart';
import 'task_detail.dart';

/// The column beside the page on wide screens: what needs you, what's due
/// soon, how your week is going, and the newest notifications. Everything
/// here is also elsewhere on the page; this keeps it in view.
class ReportSidePanel extends StatelessWidget {
  const ReportSidePanel({
    super.key,
    required this.start,
    required this.toReview,
    required this.onOpen,
    required this.onReview,
  });

  final ReportsStart start;

  /// Work waiting for this person's review (from the badge).
  final int toReview;

  /// Opens one of your tasks.
  final ValueChanged<ActivityReport> onOpen;

  /// Goes to the To review tab.
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final meta = start.meta;
    return Column(
      key: const ValueKey('side-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _NeedsYou(
          start: start,
          toReview: meta.reviews ? toReview : 0,
          onOpen: onOpen,
          onReview: onReview,
        ),
        const SizedBox(height: 16),
        _ComingUp(start: start, onOpen: onOpen),
        const SizedBox(height: 16),
        _ThisWeek(start: start),
        const SizedBox(height: 16),
        _LatestNotifications(meta: meta),
      ],
    );
  }
}

/// A card in the panel: a heading, then its content.
class _Card extends StatelessWidget {
  const _Card({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

/// One line in a card: a title, a quieter line under it, tappable.
class _Item extends StatelessWidget {
  const _Item({
    super.key,
    required this.title,
    this.sub = '',
    this.subColor,
    this.onTap,
    this.unread = false,
  });

  final String title;
  final String sub;
  final Color? subColor;
  final VoidCallback? onTap;

  /// A dot before the title (a notification not read yet).
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (unread)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: negativeTag(theme).fg,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 13,
                      fontWeight: unread ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                  if (sub.isNotEmpty)
                    Text(
                      sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: subColor ?? c.textMuted,
                      ),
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

/// The quiet line a card shows when it has nothing.
Widget _nothing(BuildContext context, String text) {
  final theme = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
    child: Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        color: Clarity.of(theme).textMuted,
      ),
    ),
  );
}

/// A small label over a group of items ("Overdue", "Today").
Widget _group(BuildContext context, String text, {Color? color}) {
  final theme = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
    child: Text(
      text,
      style: theme.textTheme.labelSmall?.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: color ?? Clarity.of(theme).textMuted,
      ),
    ),
  );
}

// ------------------------------------------------------------ Needs you ---

class _NeedsYou extends StatelessWidget {
  const _NeedsYou({
    required this.start,
    required this.toReview,
    required this.onOpen,
    required this.onReview,
  });

  final ReportsStart start;
  final int toReview;
  final ValueChanged<ActivityReport> onOpen;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final red = negativeTag(theme);
    final returned = [
      for (final t in start.tasks)
        if (t.review == ReviewState.returned) t,
    ];
    return _Card(
      key: const ValueKey('panel-needs-you'),
      title: 'Needs you',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (returned.isEmpty && toReview == 0)
            _nothing(context, 'Nothing needs you right now.'),
          if (toReview > 0)
            _Item(
              key: const ValueKey('panel-to-review'),
              title:
                  '$toReview task${toReview == 1 ? '' : 's'} waiting for your '
                  'review',
              sub: 'Open To review',
              onTap: onReview,
            ),
          for (final t in returned.take(4))
            _Item(
              key: ValueKey('panel-returned-${t.id}'),
              title: t.description,
              sub:
                  'Returned by '
                  '${t.reviewedByName.isEmpty ? 'a reviewer' : t.reviewedByName}'
                  '${t.lastReviewNote.isEmpty ? '' : ': “${t.lastReviewNote}”'}',
              subColor: red.fg,
              onTap: () => onOpen(t),
            ),
          if (returned.length > 4)
            _nothing(context, '${returned.length - 4} more returned'),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ Coming up ---

class _ComingUp extends StatelessWidget {
  const _ComingUp({required this.start, required this.onOpen});

  final ReportsStart start;
  final ValueChanged<ActivityReport> onOpen;

  static const _shown = 6;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = start.meta.today;
    final week = today.add(const Duration(days: 7));
    final due = [
      for (final t in start.tasks)
        if (t.dueDate != null &&
            t.status.isOpen &&
            !t.isSubmitted &&
            !t.dueDate!.isAfter(week))
          t,
    ]..sort((a, b) => a.dueDate!.compareTo(b.dueDate!));
    final overdue = due.where((t) => t.isOverdue(today)).toList();
    final todays = due.where((t) => t.isDueToday(today)).toList();
    final later = due
        .where((t) => !t.isOverdue(today) && !t.isDueToday(today))
        .toList();

    var left = _shown;
    List<Widget> group(String label, List<ActivityReport> tasks, Color? col) {
      if (tasks.isEmpty || left == 0) return const [];
      final shown = tasks.take(left).toList();
      left -= shown.length;
      return [
        _group(context, label, color: col),
        for (final t in shown)
          _Item(
            key: ValueKey('panel-due-${t.id}'),
            title: t.description,
            sub: [
              dueText(t, today),
              if (t.urgency.index > TaskUrgency.normal.index) t.urgency.label,
            ].where((s) => s.isNotEmpty).join(' · '),
            subColor: t.isOverdue(today) ? col : null,
            onTap: () => onOpen(t),
          ),
      ];
    }

    return _Card(
      key: const ValueKey('panel-coming-up'),
      title: 'Coming up',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (due.isEmpty) _nothing(context, 'Nothing due in the next 7 days.'),
          ...group('Overdue', overdue, negativeTag(theme).fg),
          ...group('Today', todays, null),
          ...group('Next 7 days', later, null),
          if (due.length > _shown)
            _nothing(context, '${due.length - _shown} more on your list'),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ This week ---

class _ThisWeek extends StatelessWidget {
  const _ThisWeek({required this.start});

  final ReportsStart start;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final meta = start.meta;
    final today = meta.today;
    final monday = today.subtract(Duration(days: today.weekday - 1));
    bool thisWeek(DateTime? d) =>
        d != null && !DateTime(d.year, d.month, d.day).isBefore(monday);

    final sent = [
      for (final s in start.submissions)
        if (s.pending || thisWeek(s.date ?? s.submittedAt)) s,
    ];
    final approved = sent.where((s) => s.review == ReviewState.approved).length;
    final returned = start.tasks
        .where(
          (t) => t.review == ReviewState.returned && thisWeek(t.reviewedAt),
        )
        .length;

    final dept = meta.myDepartment;
    final totals = <String, int>{};
    for (final s in sent) {
      s.outputs.forEach((k, v) => totals[k] = (totals[k] ?? 0) + v);
    }
    final counts = [
      for (final f in dept?.outputs ?? const <OutputField>[])
        if ((totals[f.key] ?? 0) > 0) (f.label, totals[f.key]!),
      for (final e in totals.entries)
        if (e.value > 0 && dept?.outputs.any((f) => f.key == e.key) != true)
          (e.key.replaceAll('_', ' '), e.value),
    ];

    Widget figure(String key, int n, String label, Color? color) => Expanded(
      child: Column(
        key: ValueKey('week-$key'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$n',
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: n == 0 ? null : color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      ),
    );

    return _Card(
      key: const ValueKey('panel-this-week'),
      title: 'This week',
      trailing: Text(
        'From ${taskDay(monday, today: today)}',
        style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                figure('sent', sent.length, 'Sent', null),
                figure('approved', approved, 'Approved', c.positiveFg),
                figure('returned', returned, 'Returned', negativeTag(theme).fg),
              ],
            ),
          ),
          if (counts.isNotEmpty) ...[
            const SizedBox(height: 10),
            Divider(height: 1, color: c.border),
            const SizedBox(height: 6),
            for (final (label, n) in counts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 13,
                        ),
                      ),
                    ),
                    Text(
                      '$n',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// -------------------------------------------------------- Notifications ---

class _LatestNotifications extends ConsumerStatefulWidget {
  const _LatestNotifications({required this.meta});

  final ReportsMeta meta;

  @override
  ConsumerState<_LatestNotifications> createState() =>
      _LatestNotificationsState();
}

class _LatestNotificationsState extends ConsumerState<_LatestNotifications> {
  static const _shown = 5;

  List<ReportNotification>? _items;
  Object? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    try {
      final items = await ref.read(dailyReportsProvider).notifications();
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = items;
        _error = null;
      });
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = e);
    }
  }

  Future<void> _open(ReportNotification n) async {
    final service = ref.read(dailyReportsProvider);
    final messenger = ScaffoldMessenger.of(context);
    if (!n.read) {
      setState(() {
        _items = [
          for (final x in _items ?? const <ReportNotification>[])
            x.id == n.id ? x.asRead() : x,
        ];
      });
      try {
        await service.markRead([n.id]);
        if (mounted) ref.read(reportBadgeProvider.notifier).refresh();
      } catch (_) {
        // Still opens; it shows as unread again at the next check.
      }
    }
    if (!mounted) return;
    if (n.kind == NotificationKind.reminder) {
      ref.read(reportFocusProvider.notifier).request(ReportFocus.quickLine);
      return;
    }
    if (n.reportId == null) return;
    try {
      final task = await notificationTask(service, n);
      if (!mounted) return;
      if (task == null) {
        reportSnack(messenger, 'That task has been deleted.');
        return;
      }
      await showReportDetails(context, meta: widget.meta, report: task);
    } catch (e) {
      reportSnack(messenger, describeReportError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    // Something changed, or a notification came or was read elsewhere.
    ref.listen(reportsChangedProvider, (_, _) => _load());
    ref.listen(reportBadgeProvider, (before, after) {
      if (before?.unread != after?.unread) _load();
    });
    final items = _items;
    final unread = items?.where((n) => !n.read).length ?? 0;
    return _Card(
      key: const ValueKey('panel-notifications'),
      title: unread == 0 ? 'Notifications' : 'Notifications ($unread new)',
      trailing: TextButton(
        key: const ValueKey('panel-notifications-all'),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(0, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: () async {
          await showReportNotifications(context, ref);
          if (mounted) _load();
        },
        child: const Text('See all'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (items == null)
            _error == null
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: LinearProgressIndicator(),
                  )
                : _nothing(context, describeReportError(_error!))
          else if (items.isEmpty)
            _nothing(context, 'No notifications yet.')
          else
            for (final n in items.take(_shown))
              _Item(
                key: ValueKey('panel-notification-${n.id}'),
                title: n.title,
                sub: [
                  if (n.detail.isNotEmpty) n.detail,
                  taskStamp(n.createdAt),
                ].join(' · '),
                unread: !n.read,
                onTap: () => _open(n),
              ),
        ],
      ),
    );
  }
}
