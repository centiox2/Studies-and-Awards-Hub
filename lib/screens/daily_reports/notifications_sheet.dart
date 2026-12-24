import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/students_service.dart'
    show StudentsFocus, studentsFocusProvider;
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../leave/leave_screen.dart' show LeaveTab, showLeaveDialog;
import 'report_editor.dart';
import 'report_style.dart';
import 'report_ui.dart';
import 'task_detail.dart';
import '../../widgets/mentions.dart';

/// The bell: the number of unread notifications. Opens the list.
///
/// [labelled]: a "Notifications" button with the count beside it (the
/// page header on desktop); otherwise an icon with a badge.
class ReportBell extends ConsumerWidget {
  const ReportBell({super.key, this.compact = false, this.labelled = false});

  final bool compact;
  final bool labelled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final badge = ref.watch(reportBadgeProvider);
    final unread = badge?.unread ?? 0;
    final tooltip = unread == 0
        ? 'Notifications'
        : '$unread unread notification${unread == 1 ? '' : 's'}';
    if (labelled) {
      final theme = Theme.of(context);
      final red = negativeTag(theme);
      return Tooltip(
        message: tooltip,
        // As the other pages' header buttons: an icon and a word.
        child: OutlinedButton.icon(
          key: const ValueKey('report-bell'),
          onPressed: () => showReportNotifications(context, ref),
          icon: Icon(
            unread > 0
                ? Icons.notifications_active_outlined
                : Icons.notifications_none,
            size: 16,
          ),
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Notifications'),
              if (unread > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: red.bg,
                    borderRadius: BorderRadius.circular(Dt.rPill),
                  ),
                  child: Text(
                    '$unread',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: red.fg,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return IconButton(
      key: const ValueKey('report-bell'),
      tooltip: tooltip,
      visualDensity: compact ? VisualDensity.compact : null,
      onPressed: () => showReportNotifications(context, ref),
      icon: Badge.count(
        count: unread,
        isLabelVisible: unread > 0,
        child: Icon(
          unread > 0
              ? Icons.notifications_active_outlined
              : Icons.notifications_none,
          size: compact ? 20 : 22,
        ),
      ),
    );
  }
}

/// The newest notifications: a panel under the button on wide screens, a
/// sheet on phones. Unread ones are marked; tapping one reads it and
/// opens its task.
Future<void> showReportNotifications(BuildContext context, WidgetRef ref) {
  final size = MediaQuery.sizeOf(context);
  if (size.width < 600) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SizedBox(
        height: size.height * 0.75,
        child: const _Notifications(sheet: true),
      ),
    );
  }
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x330A0E14),
    transitionDuration: const Duration(milliseconds: 140),
    pageBuilder: (_, _, _) => SafeArea(
      child: Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 64, 24, 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 440,
              maxHeight: (size.height - 120).clamp(280, 640),
            ),
            child: const _Notifications(sheet: false),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}

/// The task a notification is about, as it is now; null when it was
/// deleted or can no longer be seen. Usually it comes with the
/// notification, so it opens at once.
Future<ActivityReport?> notificationTask(
  DailyReportsService service,
  ReportNotification n,
) async {
  final id = n.reportId;
  if (id == null) return null;
  if (n.report case final task?) return task;
  if (n.task.isEmpty) return null;
  final found = await service.list(ReportFilter(search: '#$id', limit: 1));
  return found.where((t) => t.id == id).firstOrNull;
}

/// Which notifications the centre shows.
enum NotificationFilter { all, unread, mentions, tasks, students, leave }

/// Leave asked for, cancelled, approved or declined.
bool isLeaveNotification(ReportNotification n) =>
    n.kind == NotificationKind.leaveRequest ||
    n.kind == NotificationKind.leaveDecision;

bool notificationShown(ReportNotification n, NotificationFilter f) =>
    switch (f) {
      NotificationFilter.all => true,
      NotificationFilter.unread => !n.read,
      NotificationFilter.mentions => n.kind == NotificationKind.mention,
      NotificationFilter.tasks => n.reportId != null,
      NotificationFilter.students =>
        n.kind == NotificationKind.followUp ||
            n.kind == NotificationKind.docExpiry,
      NotificationFilter.leave => isLeaveNotification(n),
    };

/// "Today", "Yesterday" or "Earlier", by the day it came (on this device).
String notificationGroup(DateTime at, DateTime now) {
  final day = DateTime(at.year, at.month, at.day);
  final today = DateTime(now.year, now.month, now.day);
  final days = today.difference(day).inDays;
  return days <= 0
      ? 'Today'
      : days == 1
      ? 'Yesterday'
      : 'Earlier';
}

/// A kind's colour in the list.
Tone notificationTone(NotificationKind k) => switch (k) {
  NotificationKind.returned ||
  NotificationKind.blocked ||
  NotificationKind.overdue => Tone.red,
  NotificationKind.approved => Tone.green,
  NotificationKind.submitted || NotificationKind.leaveRequest => Tone.purple,
  NotificationKind.leaveDecision => Tone.blue,
  NotificationKind.mention || NotificationKind.comment => Tone.blue,
  NotificationKind.dueToday ||
  NotificationKind.reminder ||
  NotificationKind.digest => Tone.amber,
  _ => Tone.neutral,
};

class _Notifications extends ConsumerStatefulWidget {
  const _Notifications({required this.sheet});
  final bool sheet;

  @override
  ConsumerState<_Notifications> createState() => _NotificationsState();
}

class _NotificationsState extends ConsumerState<_Notifications> {
  List<ReportNotification>? _items;
  Object? _error;
  var _filter = NotificationFilter.all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await ref.read(reportNotificationsProvider).load();
      if (!mounted) return;
      setState(() {
        _items = items;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _markRead([List<int>? ids]) async {
    final items = _items;
    if (items == null) return;
    // The ones this changes, to put back (and only those) if it fails.
    final before = {
      for (final n in items)
        if (!n.read && (ids == null || ids.contains(n.id))) n.id: n,
    };
    setState(() {
      _items = [
        for (final n in items)
          ids == null || ids.contains(n.id) ? n.asRead() : n,
      ];
    });
    try {
      await ref.read(dailyReportsProvider).markRead(ids);
      if (mounted) ref.read(reportBadgeProvider.notifier).refresh();
    } catch (e) {
      if (mounted) {
        setState(
          () => _items = [for (final n in _items ?? items) before[n.id] ?? n],
        );
        reportSnack(ScaffoldMessenger.of(context), describeReportError(e));
      }
    }
  }

  Future<void> _open(ReportNotification n) async {
    if (!n.read) await _markRead([n.id]);
    if (!mounted) return;
    final id = n.reportId;
    final appActions = ref.read(appActionsProvider);
    final navigator = Navigator.of(context);
    // Students to follow up: My students, only those, or the one.
    // A document expiring: that client.
    if (n.kind == NotificationKind.followUp ||
        n.kind == NotificationKind.docExpiry) {
      navigator.pop();
      ref
          .read(studentsFocusProvider.notifier)
          .request(
            StudentsFocus(
              followUps: n.kind == NotificationKind.followUp,
              studentId: n.studentId,
            ),
          );
      appActions.selectTab(AppTab.students);
      return;
    }
    // Leave: the requests waiting for an answer; one's own leave once
    // answered; the calendar when approved leave was cancelled.
    if (isLeaveNotification(n)) {
      final host = navigator.context;
      navigator.pop();
      if (host.mounted) {
        await showLeaveDialog(
          host,
          tab: n.kind == NotificationKind.leaveDecision
              ? LeaveTab.mine
              : n.body.startsWith('Cancelled: ')
              ? LeaveTab.calendar
              : LeaveTab.approvals,
        );
      }
      return;
    }
    // The 4 pm reminder: straight to the add box, ready to type.
    if (n.kind == NotificationKind.reminder || id == null) {
      navigator.pop();
      if (n.kind == NotificationKind.reminder) {
        ref.read(reportFocusProvider.notifier).request(ReportFocus.quickLine);
      }
      appActions.selectTab(AppTab.dailyReports);
      return;
    }
    final service = ref.read(dailyReportsProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final start = ref.read(reportStartProvider);
      final meta = start?.meta ?? await service.meta();
      final task = await notificationTask(service, n);
      if (!mounted) return;
      if (task == null) {
        reportSnack(messenger, 'That task has been deleted.');
        return;
      }
      // The task opens in place of this list.
      final host = navigator.context;
      navigator.pop();
      if (host.mounted) {
        await showReportDetails(host, meta: meta, report: task);
      }
    } catch (e) {
      reportSnack(messenger, describeReportError(e));
    }
  }

  void _settings() {
    final appActions = ref.read(appActionsProvider);
    Navigator.of(context).pop();
    appActions.selectTab(AppTab.settings);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final items = _items;
    final unread = items?.where((n) => !n.read).length ?? 0;
    final students = ref
        .watch(availableAppTabsProvider)
        .contains(AppTab.students);
    final leave =
        _filter == NotificationFilter.leave ||
        (items?.any(isLeaveNotification) ?? false);
    final shown = [
      for (final n in items ?? const <ReportNotification>[])
        if (notificationShown(n, _filter)) n,
    ];
    final now = DateTime.now();
    final rows = <Widget>[];
    String? group;
    for (final n in shown) {
      final g = notificationGroup(n.createdAt, now);
      if (g != group) {
        group = g;
        rows.add(
          Padding(
            padding: EdgeInsets.fromLTRB(4, rows.isEmpty ? 2 : 14, 4, 6),
            child: Text(
              g.toUpperCase(),
              style: theme.textTheme.labelSmall?.copyWith(
                color: c.textMuted,
                fontWeight: FontWeight.w700,
                letterSpacing: .8,
              ),
            ),
          ),
        );
      }
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _item(theme, c, n),
        ),
      );
    }
    final list = items == null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(describeReportError(_error!), style: muted),
            ),
          )
        : shown.isEmpty
        ? Padding(
            key: const ValueKey('notifications-empty'),
            padding: const EdgeInsets.fromLTRB(32, 32, 32, 36),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: c.chrome,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.borderSubtle),
                  ),
                  child: Icon(
                    items.isEmpty
                        ? Icons.notifications_none_rounded
                        : Icons.done_all_rounded,
                    size: 24,
                    color: c.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  items.isEmpty
                      ? 'No notifications yet'
                      : _filter == NotificationFilter.unread
                      ? 'You’re all caught up'
                      : 'Nothing here',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Text(
                    items.isEmpty
                        ? 'You’ll hear here when someone assigns you a task, '
                              'reviews your work or comments, and when '
                              'something is due.'
                        : _filter == NotificationFilter.unread
                        ? 'Everything here has been read.'
                        : 'None of your latest notifications are of this '
                              'kind.',
                    textAlign: TextAlign.center,
                    style: muted?.copyWith(height: 1.45),
                  ),
                ),
              ],
            ),
          )
        : ListView(
            key: const ValueKey('notifications-scroll'),
            shrinkWrap: !widget.sheet,
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            children: rows,
          );
    final body = Column(
      key: const ValueKey('notifications-list'),
      mainAxisSize: widget.sheet ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, widget.sheet ? 0 : 8, 6, 2),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  'Notifications',
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (unread > 0) ...[
                const SizedBox(width: 8),
                ToneTag('$unread new', tone: Tone.red),
              ],
              const Spacer(),
              IconButton(
                key: const ValueKey('notifications-close'),
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SoftSegments<NotificationFilter>(
                    options: [
                      (
                        NotificationFilter.all,
                        'All',
                        const ValueKey('notifications-filter-all'),
                      ),
                      (
                        NotificationFilter.unread,
                        unread > 0 ? 'Unread $unread' : 'Unread',
                        const ValueKey('notifications-filter-unread'),
                      ),
                      (
                        NotificationFilter.mentions,
                        'Mentions',
                        const ValueKey('notifications-filter-mentions'),
                      ),
                      (
                        NotificationFilter.tasks,
                        'Tasks',
                        const ValueKey('notifications-filter-tasks'),
                      ),
                      if (students)
                        (
                          NotificationFilter.students,
                          'Students',
                          const ValueKey('notifications-filter-students'),
                        ),
                      if (leave)
                        (
                          NotificationFilter.leave,
                          'Leave',
                          const ValueKey('notifications-filter-leave'),
                        ),
                    ],
                    selected: _filter,
                    onChanged: (f) => setState(() => _filter = f),
                  ),
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: c.borderSubtle),
        if (widget.sheet) Expanded(child: list) else Flexible(child: list),
        // What's always there at the bottom: the settings, and reading
        // everything at once.
        Divider(height: 1, color: c.borderSubtle),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: TextButton.icon(
                  key: const ValueKey('notifications-settings'),
                  style: TextButton.styleFrom(foregroundColor: c.textSecondary),
                  onPressed: _settings,
                  icon: const Icon(Icons.tune_rounded, size: 16),
                  label: const Text(
                    'Notification settings',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: TextButton(
                  key: const ValueKey('notifications-read-all'),
                  style: TextButton.styleFrom(foregroundColor: c.text),
                  onPressed: unread > 0 ? () => _markRead() : null,
                  child: const Text(
                    'Mark all as read',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    if (widget.sheet) return body;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Dt.rLg),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: theme.brightness == Brightness.dark ? .4 : .1,
            ),
            blurRadius: 28,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: c.border),
          borderRadius: BorderRadius.circular(Dt.rLg),
        ),
        clipBehavior: Clip.antiAlias,
        child: body,
      ),
    );
  }

  Widget _item(ThemeData theme, Clarity c, ReportNotification n) {
    final tone = toneColors(notificationTone(n.kind), theme);
    final accent = c.accent;
    return Material(
      color: n.read ? c.surface : accent.withValues(alpha: .06),
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: n.read ? c.borderSubtle : accent.withValues(alpha: .22),
        ),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('notification-${n.id}'),
        onTap: () => _open(n),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: tone.bg,
                  shape: BoxShape.circle,
                ),
                child: Icon(n.kind.icon, size: 16, color: tone.fg),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: n.read ? FontWeight.w500 : FontWeight.w700,
                      ),
                    ),
                    if (n.detail.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      MentionText(
                        n.detail,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      taskStamp(n.createdAt),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (!n.read)
                IconButton(
                  key: ValueKey('notification-read-${n.id}'),
                  tooltip: 'Mark read',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _markRead([n.id]),
                  icon: Semantics(
                    label: 'Unread',
                    child: Container(
                      key: ValueKey('unread-${n.id}'),
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                )
              else
                const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}
