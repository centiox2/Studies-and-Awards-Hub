import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../screens/daily_reports/report_ui.dart' show dueTimeText;
import '../state/app_state.dart' show currentUserProvider;
import 'daily_reports_service.dart';

/// Android's "My day" home-screen widget (TodayWidget.kt): the app hands
/// over your open tasks whenever they change, and nothing (signed out)
/// once you sign out. The widget works out "today" and "overdue" itself.
class HomeWidget {
  /// Set by main() for the real app on Android.
  static bool enabled = false;

  static const channel = MethodChannel('sahub/widget');

  /// At most this many tasks (the widget shows four).
  static const most = 12;

  /// What the widget is given: signed in or not, when, and your open
  /// tasks with a due day (soonest first).
  static Map<String, Object?> payload(ReportsStart? start, {DateTime? now}) {
    if (start == null) return {'signedIn': false, 'tasks': const []};
    final meta = start.meta;
    final mine = [
      for (final t in start.tasks)
        if (t.id != null &&
            t.userId == meta.myId &&
            t.isOpen &&
            t.dueDate != null &&
            !t.startsLater &&
            !t.isSnoozedOn(meta.today))
          t,
    ]..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
    String day(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    return {
      'signedIn': true,
      'updated': (now ?? DateTime.now()).millisecondsSinceEpoch,
      'tasks': [
        for (final t in mine.take(most))
          {
            'id': t.id,
            'title': t.description,
            'due': day(t.dueDate!),
            if (t.dueMinute != null) ...{
              'time': dueTimeText(t.dueMinute!),
              'minute': t.dueMinute,
            },
          },
      ],
    };
  }

  static Future<void> send(Map<String, Object?> data) async {
    try {
      await channel.invokeMethod<void>('update', jsonEncode(data));
    } catch (_) {
      // No widget support here: nothing to update.
    }
  }
}

/// Keeps the widget in step with Daily reports (read once by the app).
final homeWidgetProvider = Provider<void>((ref) {
  if (!HomeWidget.enabled) return;
  Timer? wait;
  String? sent;
  DateTime? sentAt;
  void push(ReportsStart? start) {
    // Signed in, but the tasks aren't here yet (opening the app, or offline):
    // the widget keeps what it shows.
    if (start == null && ref.read(currentUserProvider) != null) return;
    wait?.cancel();
    // Several changes in a row (a refresh, then queued edits) send once.
    wait = Timer(const Duration(milliseconds: 600), () {
      final data = HomeWidget.payload(start);
      final same = jsonEncode({...data}..remove('updated'));
      final now = DateTime.now();
      // Unchanged: sent again now and then, so "Updated" stays honest.
      if (same == sent &&
          sentAt != null &&
          now.difference(sentAt!) < const Duration(minutes: 10)) {
        return;
      }
      sent = same;
      sentAt = now;
      unawaited(HomeWidget.send(data));
    });
  }

  ref.listen(reportViewProvider, (_, s) => push(s), fireImmediately: true);
  // Signing out before the tasks ever came changes nothing above.
  ref.listen(currentUserProvider.select((u) => u?.id), (_, me) {
    if (me == null) push(null);
  });
  ref.onDispose(() => wait?.cancel());
});
