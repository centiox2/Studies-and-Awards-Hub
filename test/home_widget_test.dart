import 'dart:convert';

import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/home_widget.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_fixtures.dart';

/// Android's My day widget: what the app hands it, and when.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ReportsStart withTasks(List<ActivityReport> extra) {
    final base = sampleReportsStart();
    return ReportsStart(
      meta: base.meta,
      badge: base.badge,
      tasks: [...base.tasks, ...extra],
      submissions: base.submissions,
    );
  }

  List<Map<String, Object?>> tasksOf(Map<String, Object?> data) =>
      (data['tasks']! as List).cast<Map<String, Object?>>();

  test('signed out: no tasks at all', () {
    final data = HomeWidget.payload(null);
    expect(data['signedIn'], isFalse);
    expect(data['tasks'], isEmpty);
  });

  test('your open tasks with a day, soonest first, with their time', () {
    final start = withTasks([
      ActivityReport(
        id: 30,
        userId: 2,
        departmentId: 1,
        description: 'Someone else’s',
        dueDate: sampleReportsStart().meta.today,
      ),
      ActivityReport(
        id: 31,
        userId: 1,
        departmentId: 1,
        description: 'Snoozed till next week',
        dueDate: sampleReportsStart().meta.today,
        snoozedUntil: sampleReportsStart().meta.today.add(
          const Duration(days: 5),
        ),
      ),
      ActivityReport(
        id: 32,
        userId: 1,
        departmentId: 1,
        description: 'Done already',
        dueDate: sampleReportsStart().meta.today,
        status: ReportStatus.done,
      ),
      ActivityReport(
        id: 33,
        userId: 1,
        departmentId: 1,
        description: 'Call the embassy',
        dueDate: sampleReportsStart().meta.today,
        dueMinute: 9 * 60 + 30,
      ),
    ]);
    final now = DateTime(2026, 12, 9, 10);
    final data = HomeWidget.payload(start, now: now);
    expect(data['signedIn'], isTrue);
    expect(data['updated'], now.millisecondsSinceEpoch);
    final tasks = tasksOf(data);
    final ids = [for (final t in tasks) t['id']];
    // Yesterday's (2), today 9:30 (33), today with no time (1), in two
    // days (4). Not: other people's, snoozed, done, or without a day (5).
    expect(ids, [2, 33, 1, 4]);
    final call = tasks[1];
    expect(call['title'], 'Call the embassy');
    expect(call['time'], '9:30 am');
    expect(call['minute'], 9 * 60 + 30);
    expect(call['due'], isA<String>());
    expect(
      RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(call['due']! as String),
      isTrue,
    );
    expect(tasks[2].containsKey('time'), isFalse);
  });

  testWidgets('sent when tasks change and on sign-out, once per burst', (
    tester,
  ) async {
    final sent = <Map<String, Object?>>[];
    final methods = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      HomeWidget.channel,
      (call) async {
        methods.add(call.method);
        sent.add(
          (jsonDecode(call.arguments as String) as Map).cast<String, Object?>(),
        );
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        HomeWidget.channel,
        null,
      ),
    );
    HomeWidget.enabled = true;
    addTearDown(() => HomeWidget.enabled = false);

    final view = NotifierProvider<_View, ReportsStart?>(_View.new);
    final container = ProviderContainer(
      overrides: [reportViewProvider.overrideWith((ref) => ref.watch(view))],
    );
    addTearDown(container.dispose);

    container.listen(homeWidgetProvider, (_, _) {});
    await tester.pump(const Duration(seconds: 1));
    expect(sent, hasLength(1));
    expect(sent.single['signedIn'], isTrue);
    expect(tasksOf(sent.single), isNotEmpty);

    // Two quick changes: one send.
    container.read(view.notifier).set(withTasks(const []));
    container.read(view.notifier).set(sampleReportsStart());
    await tester.pump(const Duration(seconds: 1));
    expect(sent, hasLength(1), reason: 'nothing changed in the end');

    // Signed out: the widget is told, and keeps no tasks.
    container.read(view.notifier).set(null);
    await tester.pump(const Duration(seconds: 1));
    expect(sent, hasLength(2));
    expect(sent.last['signedIn'], isFalse);
    expect(sent.last['tasks'], isEmpty);
    expect(methods.toSet(), {'update'});
  });

  testWidgets('signed in, the tasks not here yet: it keeps what it shows', (
    tester,
  ) async {
    final sent = <Map<String, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      HomeWidget.channel,
      (call) async {
        sent.add(
          (jsonDecode(call.arguments as String) as Map).cast<String, Object?>(),
        );
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        HomeWidget.channel,
        null,
      ),
    );
    HomeWidget.enabled = true;
    addTearDown(() => HomeWidget.enabled = false);
    final container = ProviderContainer(
      overrides: [
        reportViewProvider.overrideWith((ref) => null),
        currentUserProvider.overrideWith(_Me.new),
      ],
    );
    addTearDown(container.dispose);
    container.listen(homeWidgetProvider, (_, _) {});
    await tester.pump(const Duration(seconds: 1));
    expect(sent, isEmpty);

    // Signed out before they ever came: the widget is told.
    (container.read(currentUserProvider.notifier) as _Me).leave();
    await tester.pump(const Duration(seconds: 1));
    expect(sent.single['signedIn'], isFalse);
  });

  test('off (not Android): nothing is sent', () {
    HomeWidget.enabled = false;
    final container = ProviderContainer(
      overrides: [
        reportViewProvider.overrideWith((ref) => sampleReportsStart()),
      ],
    );
    addTearDown(container.dispose);
    expect(() => container.read(homeWidgetProvider), returnsNormally);
  });
}

class _Me extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 1,
    username: 'ada',
    fullName: 'Ada Admin',
    role: UserRole.admin,
  );

  void leave() => state = null;
}

class _View extends Notifier<ReportsStart?> {
  @override
  ReportsStart? build() => sampleReportsStart();

  void set(ReportsStart? s) => state = s;
}
