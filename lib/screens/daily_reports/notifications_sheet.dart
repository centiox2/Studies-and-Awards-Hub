import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/students_service.dart'
    show StudentsFocus, studentsFocusProvider;
import '../../state/app_state.dart';
import 'report_editor.dart';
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
              maxWidth: 400,
              maxHeight: (size.height - 120).clamp(240, 560),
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

class _Notifications extends ConsumerStatefulWidget {
  const _Notifications({required this.sheet});
  final bool sheet;

  @override
  ConsumerState<_Notifications> createState() => _NotificationsState();
}

class _NotificationsState extends ConsumerState<_Notifications> {
  List<ReportNotification>? _items;
  Object? _error;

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
        setState(() => _items = items);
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
    if (n.kind == NotificationKind.followUp) {
      navigator.pop();
      ref
          .read(studentsFocusProvider.notifier)
          .request(StudentsFocus(followUps: true, studentId: n.studentId));
      appActions.selectTab(AppTab.students);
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final items = _items;
    final unread = items?.where((n) => !n.read).length ?? 0;
    final list = items == null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(describeReportError(_error!), style: muted),
            ),
          )
        : items.isEmpty
        ? Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'No notifications yet. You’ll hear here when someone assigns '
              'you a task, reviews your work or comments, and when something '
              'is due.',
              textAlign: TextAlign.center,
              style: muted,
            ),
          )
        : ListView.separated(
            shrinkWrap: !widget.sheet,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (context, i) => _item(theme, c, items[i]),
          );
    final body = Column(
      key: const ValueKey('notifications-list'),
      mainAxisSize: widget.sheet ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Notifications',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (unread > 0)
                OutlinedButton(
                  key: const ValueKey('notifications-read-all'),
                  onPressed: () => _markRead(),
                  child: const Text('Mark all read'),
                ),
              IconButton(
                key: const ValueKey('notifications-close'),
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
        ),
        if (widget.sheet) Expanded(child: list) else Flexible(child: list),
      ],
    );
    if (widget.sheet) return body;
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      clipBehavior: Clip.antiAlias,
      child: body,
    );
  }

  Widget _item(ThemeData theme, Clarity c, ReportNotification n) {
    final red = negativeTag(theme);
    return Material(
      color: n.read ? c.surface : red.bg,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('notification-${n.id}'),
        onTap: () => _open(n),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13,
                        fontWeight: n.read ? FontWeight.w500 : FontWeight.w600,
                      ),
                    ),
                    if (n.detail.isNotEmpty)
                      MentionText(
                        n.detail,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    const SizedBox(height: 2),
                    Text(
                      taskStamp(n.createdAt),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (!n.read)
                Padding(
                  padding: const EdgeInsets.only(left: 8, top: 2),
                  child: Text(
                    'NEW',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: red.fg,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
