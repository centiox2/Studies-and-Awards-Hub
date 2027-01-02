import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/follow_ups.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../state/cloud_sync.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';
import '../daily_reports/open_notification.dart' show openNotification;
import '../daily_reports/report_editor.dart' show finishTask, reportSnack;
import '../daily_reports/report_style.dart';
import '../daily_reports/report_ui.dart' show TaskNews;
import '../daily_reports/task_detail.dart' show showReportDetails;
import '../leave/leave_screen.dart' show LeaveTab, showLeaveDialog;
import 'home_data.dart';
import 'home_rows.dart';

/// "Needs you": everything waiting for the person in one list, the most
/// pressing first, with what can be done about it on the spot.
class HomeNeedsCard extends ConsumerStatefulWidget {
  const HomeNeedsCard({super.key});

  /// How many show before "Show all".
  static const shown = 6;

  @override
  ConsumerState<HomeNeedsCard> createState() => _HomeNeedsCardState();
}

class _HomeNeedsCardState extends ConsumerState<HomeNeedsCard> {
  bool _all = false;

  /// The ones being ticked off, approved or read now.
  final _busy = <String>{};

  ReportsMeta? get _meta => ref.read(reportStartProvider)?.meta;

  /// Runs [work] for [n] once at a time, its button waiting meanwhile.
  Future<void> _once(HomeNeed n, Future<void> Function() work) async {
    if (!_busy.add(n.key)) return;
    setState(() {});
    try {
      await work();
    } finally {
      _busy.remove(n.key);
      if (mounted) setState(() {});
    }
  }

  Future<void> _finish(HomeNeed n) => _once(n, () async {
    final meta = _meta;
    if (meta == null) return;
    await finishTask(context, ref, meta: meta, task: n.task!);
  });

  Future<void> _approve(HomeNeed n) => _once(n, () async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(dailyReportsProvider).review(n.task!.id!, approve: true);
      reportSnack(messenger, 'Approved “${n.title}”');
      // Off the list once it has been read again.
      if (mounted) await ref.read(homeReviewsProvider.future);
    } catch (e) {
      reportSnack(messenger, describeReportError(e));
    }
  });

  Future<void> _read(HomeNeed n, {bool open = false}) => _once(n, () async {
    final messenger = ScaffoldMessenger.of(context);
    final badge = ref.read(reportBadgeProvider.notifier);
    final item = n.notification!;
    try {
      await badge.markRead([item.id]);
    } catch (e) {
      // Opened anyway; it stays on the list.
      if (!open) reportSnack(messenger, describeReportError(e));
    }
    if (mounted) ref.invalidate(homeMentionsProvider);
    if (open && mounted) await openNotification(context, ref, item);
  });

  Future<void> _called(HomeNeed n) => _once(n, () async {
    final messenger = ScaffoldMessenger.of(context);
    final mine = ref.read(myFollowUpsProvider.notifier);
    final rec = n.studentId!;
    final today = midnightOf(homeNow());
    final was = ref
        .read(myFollowUpsProvider)
        ?.where((f) => f.rec == rec)
        .firstOrNull;
    Future<void> set(DateTime? day, String note) async {
      try {
        await mine.set(rec, day, note: note);
      } catch (e) {
        reportSnack(messenger, describeFollowUpError(e));
        rethrow;
      }
    }

    try {
      await set(null, '');
    } catch (_) {
      return;
    }
    reportSnack(
      messenger,
      'Done: ${n.title}',
      // (A day gone by can't be set again: today does.)
      onUndo: was == null
          ? null
          : () => set(
              was.day.isBefore(today) ? today : was.day,
              was.note,
            ).ignore(),
    );
  });

  void _toStudents(StudentsFocus focus) {
    ref.read(studentsFocusProvider.notifier).request(focus);
    ref.read(appActionsProvider).selectTab(AppTab.students);
  }

  void _open(HomeNeed n) {
    switch (n.kind) {
      case HomeNeedKind.overdue ||
          HomeNeedKind.returned ||
          HomeNeedKind.dueToday ||
          HomeNeedKind.review:
        final meta = _meta;
        final task = n.task;
        if (task == null || meta == null) {
          // Only how many wait is known: the Team page lists them.
          ref.read(appActionsProvider).selectTab(AppTab.dailyReports);
          if (n.kind == HomeNeedKind.review) {
            ref.read(reportFocusProvider.notifier).request(ReportFocus.team);
          }
          return;
        }
        showReportDetails(context, meta: meta, report: task);
      case HomeNeedKind.leave:
        showLeaveDialog(context, tab: LeaveTab.approvals);
      case HomeNeedKind.mention:
        _read(n, open: true);
      case HomeNeedKind.document || HomeNeedKind.callAgain:
        _toStudents(StudentsFocus(studentId: n.studentId));
      case HomeNeedKind.followUp:
        _toStudents(StudentsFocus(followUps: true, studentId: n.studentId));
    }
  }

  static (IconData, Tone) _look(HomeNeedKind k) => switch (k) {
    HomeNeedKind.overdue => (Icons.schedule, Tone.red),
    HomeNeedKind.returned => (Icons.undo, Tone.red),
    HomeNeedKind.dueToday => (Icons.today_outlined, Tone.amber),
    HomeNeedKind.review => (Icons.rate_review_outlined, Tone.purple),
    HomeNeedKind.leave => (Icons.luggage_outlined, Tone.purple),
    HomeNeedKind.mention => (Icons.alternate_email, Tone.blue),
    HomeNeedKind.callAgain => (Icons.phone_callback_outlined, Tone.blue),
    HomeNeedKind.document => (Icons.event_busy_outlined, Tone.amber),
    HomeNeedKind.followUp => (Icons.person_search_outlined, Tone.neutral),
  };

  /// What can be done with [n] from here, if anything.
  Widget _action(HomeNeed n, {required bool mayReview}) {
    if (_busy.contains(n.key)) {
      return const SizedBox.square(
        dimension: 48,
        child: Center(child: LogoLoading()),
      );
    }
    final t = n.task;
    Widget button(String key, String label, VoidCallback onPressed) =>
        AppButton(
          label,
          key: ValueKey('home-$key-${n.key}'),
          size: ButtonSize.small,
          onPressed: onPressed,
        );
    switch (n.kind) {
      case HomeNeedKind.overdue || HomeNeedKind.dueToday
          // Blocked or waiting work is opened first: it can't be sent.
          when t != null && !t.pending && !t.status.needsReason:
        return Tooltip(
          message: 'Send it for review',
          child: button('done', 'Done', () => _finish(n)),
        );
      case HomeNeedKind.returned when t != null && !t.pending:
        return Tooltip(
          message: 'Send it for review again',
          child: button('done', 'Send again', () => _finish(n)),
        );
      case HomeNeedKind.review when t != null && mayReview:
        return button('approve', 'Approve', () => _approve(n));
      case HomeNeedKind.mention:
        return Tooltip(
          message: 'Mark as read',
          child: button('read', 'Read', () => _read(n)),
        );
      case HomeNeedKind.callAgain:
        return Tooltip(
          message: 'Called: take it off',
          child: button('called', 'Done', () => _called(n)),
        );
      default:
        return button('open', 'Open', () => _open(n));
    }
  }

  /// The heading [k] is under: what to do about it, in words.
  static String _group(HomeNeedKind k) => switch (k) {
    HomeNeedKind.overdue ||
    HomeNeedKind.returned ||
    HomeNeedKind.dueToday => 'To finish',
    HomeNeedKind.review || HomeNeedKind.leave => 'To approve',
    HomeNeedKind.mention ||
    HomeNeedKind.callAgain ||
    HomeNeedKind.document ||
    HomeNeedKind.followUp => 'To look at',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final day = ref.watch(homeDayProvider);
    final mayReview = ref.watch(mayDoProvider(ActionRight.review));
    final live = ref.watch(
      cloudSyncProvider.select((s) => s.phase == SyncPhase.live),
    );
    final needs = day.needs;
    // One too many: it shows, rather than a button to show it.
    final cut = !_all && needs.length > HomeNeedsCard.shown + 1;
    final shown = cut ? needs.take(HomeNeedsCard.shown).toList() : needs;
    return AppPanel(
      key: const ValueKey('home-needs'),
      title: 'Needs you',
      compactHeader: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (needs.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: day.loaded
                    ? const InlineEmpty(
                        'You’re all caught up. What needs you shows here.',
                        icon: Icons.check_circle_outline,
                      )
                    : live
                    ? const InlineEmpty('Loading…', icon: Icons.hourglass_empty)
                    : const InlineEmpty(
                        'You’re offline. Your tasks show here once you’re '
                        'back.',
                        icon: Icons.cloud_off_outlined,
                      ),
              ),
            for (final (i, n) in shown.indexed) ...[
              if (i == 0 || _group(shown[i - 1].kind) != _group(n.kind))
                Padding(
                  padding: EdgeInsets.fromLTRB(8, i == 0 ? 0 : 12, 8, 4),
                  child: GroupHeading(
                    _group(n.kind),
                    count: needs
                        .where((x) => _group(x.kind) == _group(n.kind))
                        .length,
                  ),
                ),
              HomeRow(
                key: ValueKey('home-need-${n.key}'),
                icon: _look(n.kind).$1,
                iconColors: toneColors(_look(n.kind).$2, theme),
                title: n.title,
                titleLines: 2,
                detail: n.detail,
                warn: n.late,
                news: n.task == null ? null : TaskNews(n.task!.id, left: 8),
                trailing: _action(n, mayReview: mayReview),
                onTap: () => _open(n),
              ),
            ],
            if (cut || (_all && needs.length > HomeNeedsCard.shown + 1))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const ValueKey('home-needs-all'),
                  onPressed: () => setState(() => _all = !_all),
                  child: Text(cut ? 'Show all ${needs.length}' : 'Show fewer'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
