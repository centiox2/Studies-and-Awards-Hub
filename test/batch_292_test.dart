import 'package:client_tracker/models/daily_report.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2.9.2: repeating tasks and @mentions in Daily reports.
void main() {
  test('a task carries how often it repeats, and sends it when saved', () {
    final t = ActivityReport.fromJson({
      'id': 4,
      'description': 'Weekly returns',
      'status': 'to_do',
      'repeat': 'weekly',
    });
    expect(t.repeat, TaskRepeat.weekly);
    expect(t.toSaveJson()['repeat'], 'weekly');
    expect(ActivityReport.fromJson(t.toJson()).repeat, TaskRepeat.weekly);
    // A status change keeps it; it can be turned off.
    expect(t.withStatus(ReportStatus.inProgress).repeat, TaskRepeat.weekly);
    final off = t.copyWith(repeat: null);
    expect(off.repeat, isNull);
    // Sent as null, so the online database turns it off too.
    expect(off.toSaveJson().containsKey('repeat'), isTrue);
    expect(off.toSaveJson()['repeat'], isNull);
  });

  test('an unknown or missing repeat is "never"', () {
    expect(TaskRepeat.fromCode(null), isNull);
    expect(TaskRepeat.fromCode('daily'), isNull);
    expect(TaskRepeat.fromCode('monthly'), TaskRepeat.monthly);
  });

  test('the people to mention come with the page’s details', () {
    final meta = ReportsMeta.fromJson({
      'today': '2026-12-07',
      'me': {'id': 1, 'full_name': 'Grace', 'scope': 'department'},
      'mentionable': [
        {'id': 2, 'full_name': 'Mary Wanjiku', 'username': 'mary'},
      ],
    });
    expect(meta.mentionable.single.username, 'mary');
    final again = ReportsMeta.fromJson(meta.toJson());
    expect(again.mentionable.single.fullName, 'Mary Wanjiku');
    // Saved by an older version: nobody to suggest, nothing breaks.
    expect(
      ReportsMeta.fromJson({
        'today': '2026-12-07',
        'me': {'id': 1, 'full_name': 'Grace', 'scope': 'own'},
      }).mentionable,
      isEmpty,
    );
  });

  test('a mention reads as one', () {
    final n = ReportNotification(
      id: 1,
      kind: NotificationKind.fromCode('mention'),
      createdAt: DateTime(2026, 12, 7),
      actorName: 'Grace',
    );
    expect(n.kind, NotificationKind.mention);
    expect(n.title, 'Grace mentioned you in a comment');
  });
}
