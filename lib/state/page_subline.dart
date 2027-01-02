import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../services/daily_reports_service.dart';
import '../services/grid_tables.dart';
import '../services/students_service.dart';
import '../widgets/week_label.dart';
import 'app_state.dart';
import '../models/dates.dart';

/// What stands under a page's title: one short fact about the page itself,
/// from what's already on this device (nothing is asked for it). Without
/// one, the day; so the line is always there and the tabs never move.
final pageSublineProvider = Provider.autoDispose
    .family<String, (AppTab, DateTime)>((ref, at) {
      final (tab, today) = at;
      final fact = switch (tab) {
        AppTab.dailyReports ||
        AppTab.todo => tasksSubline(ref.watch(reportViewProvider), today),
        AppTab.inbox => switch (ref.watch(
          reportBadgeProvider.select((b) => b?.inbox ?? 0),
        )) {
          0 => 'Chats with colleagues',
          final n => _n(n, 'unread chat'),
        },
        AppTab.week => switch (ref.watch(currentWeekProvider)) {
          final w? =>
            '${shortRangeLabel(w.week.startDate, w.week.endDate)}, '
                '${_n(w.totals.total, 'client')}',
          _ => null,
        },
        AppTab.history => _n(ref.watch(historyProvider).length, 'week'),
        AppTab.students => switch (ref.watch(studentsCacheProvider)) {
          final d? when d.students.isNotEmpty => _n(
            d.students.length,
            'student',
          ),
          _ => null,
        },
        AppTab.tables => switch (ref.watch(gridTablesProvider).value) {
          final t? when t.isNotEmpty => _n(t.length, 'table'),
          _ => null,
        },
        _ => null,
      };
      return fact ?? Dates.longDay.format(today);
    });

/// "4 to do, 1 overdue, 2 to review".
String? tasksSubline(ReportsStart? s, DateTime today) {
  if (s == null) return null;
  final open = s.tasks.where((t) => t.isOpen);
  final late = open
      .where((t) => !t.startsLater && (t.dueAt?.isBefore(today) ?? false))
      .length;
  final review = s.badge.toReview;
  final parts = [
    if (open.isNotEmpty) '${open.length} to do',
    if (late > 0) '$late overdue',
    if (review > 0) '$review to review',
  ];
  return parts.isEmpty ? 'Nothing to do' : parts.join(', ');
}

String _n(int n, String one) =>
    '${NumberFormat.decimalPattern('en').format(n)} $one${n == 1 ? '' : 's'}';
