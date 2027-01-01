import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/phone_alerts.dart' show PhoneAlerts;
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/mentions.dart';
import 'open_notification.dart';
import 'report_editor.dart';
import 'report_style.dart';
import 'report_ui.dart';
import '../../widgets/parts/messages.dart';
import '../../l10n/words.dart';
import '../../widgets/motion.dart';

/// The bell: the number of unread notifications. Opens the list.
///
/// [labelled]: a "Notifications" button with the count beside it (the
/// page header on desktop); otherwise an icon with a badge.
/// The bell is on Tasks and reports. Whoever doesn't have that page finds
/// it in the header of every other one (on a phone it's in the bar's title).
final bellEverywhereProvider = Provider<bool>(
  (ref) =>
      ref.watch(accountsEnabledProvider) &&
      ref.watch(currentUserProvider.select((u) => u != null)) &&
      !ref.watch(availableAppTabsProvider).contains(AppTab.dailyReports),
);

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
              const TrText('Notifications'),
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
                      fontWeight: FontWeight.w600,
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
/// opens what it's about in place of the list.
Future<void> showReportNotifications(
  BuildContext context,
  WidgetRef ref,
) async {
  final chosen = await _pickNotification(context);
  if (chosen != null && context.mounted) {
    await openNotification(context, ref, chosen);
  }
}

Future<ReportNotification?> _pickNotification(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  if (size.width < 600) {
    return showModalBottomSheet<ReportNotification>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SizedBox(
        height: size.height * 0.75,
        child: const _Notifications(sheet: true),
      ),
    );
  }
  return showGeneralDialog<ReportNotification>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: context.clarity.scrim,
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
        LightFadeTransition(opacity: animation, child: child),
  );
}

/// Which notifications the centre shows.
enum NotificationFilter {
  all,
  unread,
  mentions,
  tasks,
  students,
  tables,
  leave,
}

/// Leave asked for, cancelled, approved or declined.
bool isLeaveNotification(ReportNotification n) =>
    n.kind.topic == NotificationTopic.leave;

/// About a table or a record in it (also a kind newer than this version).
bool isTableNotification(ReportNotification n) =>
    n.kind.topic == NotificationTopic.tables ||
    n.link.startsWith('sahub://table/');

bool notificationShown(ReportNotification n, NotificationFilter f) =>
    switch (f) {
      NotificationFilter.all => true,
      NotificationFilter.unread => !n.read,
      NotificationFilter.mentions =>
        n.mentionsYou || n.code.endsWith('mention'),
      NotificationFilter.tasks => n.reportId != null,
      NotificationFilter.students => n.kind.topic == NotificationTopic.students,
      NotificationFilter.tables => isTableNotification(n),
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

/// What several notifications in a row can be about: one task, or one
/// record. Null: this one stands alone.
String? notificationSubject(ReportNotification n) => n.reportId != null
    ? 'task ${n.reportId}'
    : n.link.isEmpty
    ? null
    : n.link;

/// [items] (newest first) by day, and in each day those about the same
/// thing together, where the newest of them is.
List<(String day, List<List<ReportNotification>>)> notificationDays(
  List<ReportNotification> items,
  DateTime now,
) {
  final days = <(String, List<List<ReportNotification>>)>[];
  final bySubject = <String, List<ReportNotification>>{};
  for (final n in items) {
    final day = notificationGroup(n.createdAt, now);
    if (days.isEmpty || days.last.$1 != day) {
      days.add((day, []));
      bySubject.clear();
    }
    final subject = notificationSubject(n);
    final together = subject == null ? null : bySubject[subject];
    if (together != null) {
      together.add(n);
      continue;
    }
    final alone = [n];
    if (subject != null) bySubject[subject] = alone;
    days.last.$2.add(alone);
  }
  return days;
}

/// When "Remind me" can bring one back: in an hour, tomorrow morning, and
/// next Monday morning (unless that's tomorrow).
List<(String label, DateTime at)> remindTimes(DateTime now) {
  DateTime at8(int days) => DateTime(now.year, now.month, now.day + days, 8);
  final toMonday = 8 - now.weekday;
  return [
    ('In 1 hour', now.add(const Duration(hours: 1))),
    ('Tomorrow at 8:00', at8(1)),
    if (toMonday != 1) ('On Monday at 8:00', at8(toMonday)),
  ];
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
  var _filter = NotificationFilter.all;

  /// Read here, but perhaps not online yet: still read when the list is
  /// loaded again meanwhile.
  final _readHere = <int>{};

  /// The tasks and records whose older ones are shown too.
  final _open = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
    // A new one while the list is open.
    ref.listenManual(reportBadgeProvider, (before, after) {
      if (before != null && after != null && after.newSince(before)) _load();
    });
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final items = await ref.read(reportNotificationsProvider).load();
      if (!mounted) return;
      setState(() {
        _items = [
          for (final n in items)
            // Messages are in the Inbox, which has a number of its own.
            if (n.kind != NotificationKind.message)
              _readHere.contains(n.id) ? n.asRead() : n,
        ];
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// [ids]: null for all of them.
  Future<void> _markRead([List<int>? ids]) async {
    final items = _items;
    if (items == null) return;
    // The ones this changes, to put back (and only those) if it fails.
    final before = {
      for (final n in items)
        if (!n.read && (ids == null || ids.contains(n.id))) n.id: n,
    };
    if (before.isEmpty) return;
    _readHere.addAll(before.keys);
    setState(() {
      _items = [
        for (final n in items) before.containsKey(n.id) ? n.asRead() : n,
      ];
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(reportBadgeProvider.notifier)
          .markRead(ids == null ? null : before.keys.toList());
    } catch (e) {
      _readHere.removeAll(before.keys);
      // (Said also when the list has closed: it is still unread.)
      reportSnack(messenger, describeReportError(e));
      if (mounted) {
        setState(
          () => _items = [for (final n in _items ?? items) before[n.id] ?? n],
        );
      }
    }
  }

  /// Opens at once: marking it read (with the others about the same task)
  /// doesn't hold it up.
  void _choose(ReportNotification n) {
    final subject = notificationSubject(n);
    _markRead([
      for (final x in _items ?? [n])
        if (x.id == n.id ||
            (subject != null && notificationSubject(x) == subject))
          x.id,
    ]);
    Navigator.of(context).pop(n);
  }

  /// Away until [at], when it comes back as a new one.
  Future<void> _later(ReportNotification n, String label, DateTime at) async {
    final messenger = ScaffoldMessenger.of(context);
    final service = ref.read(dailyReportsProvider);
    final badge = ref.read(reportBadgeProvider.notifier);
    setState(() => _items = [...?_items]..removeWhere((x) => x.id == n.id));
    Future<bool> put(DateTime? when) async {
      var done = true;
      try {
        await service.remindLater(n.id, when);
        if (when != null) PhoneAlerts.clearShown([n.id]).ignore();
      } catch (e) {
        done = false;
        reportSnack(messenger, describeReportError(e));
      }
      unawaited(badge.refresh());
      if (mounted) await _load();
      return done;
    }

    if (!await put(at) || !messenger.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        key: const ValueKey('notification-later-said'),
        content: Text('You’ll be reminded ${label.toLowerCase()}'),
        action: SnackBarAction(label: 'Undo', onPressed: () => put(null)),
      ),
    );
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
    final tables =
        _filter == NotificationFilter.tables ||
        (items?.any(isTableNotification) ?? false);
    final leave =
        _filter == NotificationFilter.leave ||
        (items?.any(isLeaveNotification) ?? false);
    final shown = [
      for (final n in items ?? const <ReportNotification>[])
        if (notificationShown(n, _filter)) n,
    ];
    final rows = <Widget>[];
    for (final (day, bundles) in notificationDays(shown, DateTime.now())) {
      rows.add(
        Padding(
          padding: EdgeInsets.fromLTRB(4, rows.isEmpty ? 2 : 14, 4, 6),
          child: Text(
            day,
            style: theme.textTheme.labelSmall?.copyWith(
              color: c.textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
      for (final bundle in bundles) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _bundle(theme, c, day, bundle),
          ),
        );
      }
    }
    final list = items == null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: _error == null
                  ? const AppLoading()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          describeReportError(_error!),
                          textAlign: TextAlign.center,
                          style: muted,
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          key: const ValueKey('notifications-retry'),
                          onPressed: _load,
                          child: const TrText('Try again'),
                        ),
                      ],
                    ),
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
                    fontWeight: FontWeight.w600,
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
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: TrText(
                        'Notifications',
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (unread > 0) ...[
                      const SizedBox(width: 8),
                      ToneTag('$unread new', tone: Tone.red),
                    ],
                  ],
                ),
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
                      if (tables)
                        (
                          NotificationFilter.tables,
                          'Tables',
                          const ValueKey('notifications-filter-tables'),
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
                  label: Text(
                    widget.sheet ? 'Settings' : 'Notification settings',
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
                  child: const TrText(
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

  /// The newest about one task or record, with the day's others about it a
  /// tap away.
  Widget _bundle(
    ThemeData theme,
    Clarity c,
    String day,
    List<ReportNotification> bundle,
  ) {
    final [first, ...rest] = bundle;
    if (rest.isEmpty) return _item(theme, c, first);
    final key = '$day ${notificationSubject(first)}';
    final open = _open.contains(key);
    final unread = rest.where((n) => !n.read).length;
    final count = rest.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _item(theme, c, first),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: ValueKey('notifications-more-${first.id}'),
            style: TextButton.styleFrom(foregroundColor: c.textSecondary),
            onPressed: () =>
                setState(() => open ? _open.remove(key) : _open.add(key)),
            icon: Icon(open ? Icons.expand_less : Icons.expand_more, size: 18),
            label: Text(
              open
                  ? 'Show less'
                  : '$count more about this'
                        '${unread == 0 ? '' : ' ($unread unread)'}',
            ),
          ),
        ),
        if (open)
          for (final n in rest)
            Padding(
              padding: const EdgeInsets.only(left: 16, bottom: 6),
              child: _item(theme, c, n),
            ),
      ],
    );
  }

  /// Read it, or be reminded of it later.
  Widget _more(Clarity c, ReportNotification n) =>
      PopupMenuButton<VoidCallback>(
        key: ValueKey('notification-menu-${n.id}'),
        tooltip: 'More',
        icon: Icon(Icons.more_horiz, size: 18, color: c.textMuted),
        onSelected: (run) => run(),
        itemBuilder: (_) => [
          PopupMenuItem(value: () => _choose(n), child: const TrText('Open')),
          if (!n.read)
            PopupMenuItem(
              value: () => _markRead([n.id]),
              child: const TrText('Mark as read'),
            ),
          const PopupMenuDivider(),
          PopupMenuItem(
            enabled: false,
            height: 32,
            child: TrText(
              'Remind me',
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: c.textMuted),
            ),
          ),
          for (final (i, (label, at)) in remindTimes(DateTime.now()).indexed)
            PopupMenuItem(
              key: ValueKey('notification-later-$i'),
              value: () => _later(n, label, at),
              child: Text(label),
            ),
        ],
      );

  Widget _item(ThemeData theme, Clarity c, ReportNotification n) {
    final tone = toneColors(n.kind.tone, theme);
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
        onTap: () => _choose(n),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 2, 12),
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
                        fontWeight: n.read ? FontWeight.w500 : FontWeight.w600,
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
                      [
                        if (n.place.isNotEmpty) n.place,
                        taskStamp(n.createdAt),
                      ].join(' · '),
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
                  // (Easier to hit with a finger on the phone's sheet.)
                  visualDensity: widget.sheet ? null : VisualDensity.compact,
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
                ),
              _more(c, n),
            ],
          ),
        ),
      ),
    );
  }
}
