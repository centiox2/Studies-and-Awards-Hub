import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'chat_fake.dart';

class _Team extends AdminSessionNotifier {
  @override
  UserRole? build() => UserRole.team;
}

class _Person extends CurrentUserNotifier {
  _Person(this.user);
  final AppUser user;
  @override
  AppUser? build() => user;
}

AppUser _staff({required bool transactions}) => AppUser(
  id: 9,
  username: 'grace',
  fullName: 'Grace Otieno',
  role: UserRole.team,
  pages: const {'dailyReports', 'todo'},
  seesTransactions: transactions,
);

/// Staff the admin allows see Revenue › All transactions (read only) and
/// link transactions to tasks, from either side.
void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
  Future<void> shot(String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../tool/shots/review/$name.png'),
  );

  setUpAll(() async {
    if (!capture) return;
    final geist = FontLoader('Geist');
    for (final weight in [400, 500, 600, 700]) {
      geist.addFont(rootBundle.load('assets/fonts/Geist-$weight.ttf'));
    }
    await geist.load();
    final root =
        Platform.environment['FLUTTER_ROOT'] ??
        File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await (FontLoader('MaterialIcons')..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                '$root/bin/cache/artifacts/material_fonts/'
                'MaterialIcons-Regular.otf',
              ).readAsBytesSync(),
            ),
          ),
        ))
        .load();
  });

  for (final on in [false, true]) {
    test('the Revenue page is ${on ? '' : 'not '}there for staff '
        '${on ? 'allowed' : 'not allowed'} to see all transactions', () {
      final db = openInMemoryDatabase();
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          accountsEnabledProvider.overrideWithValue(true),
          adminSessionProvider.overrideWith(_Team.new),
          currentUserProvider.overrideWith(
            () => _Person(_staff(transactions: on)),
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(container.read(seesRevenueProvider), isFalse);
      expect(container.read(seesTransactionsProvider), on);
      expect(
        container.read(availableAppTabsProvider).contains(AppTab.revenue),
        on,
      );
    });
  }

  test('a user and a task read the new fields', () {
    final user = AppUser.fromJson({
      'id': 9,
      'username': 'grace',
      'full_name': 'Grace Otieno',
      'role': 'team',
      'sees_transactions': true,
    });
    expect(user.seesTransactions, isTrue);
    expect(AppUser.fromJson(user.toJson()).seesTransactions, isTrue);
    final task = ActivityReport.fromJson({
      'id': 3,
      'description': 'Pay the visa fee',
      'payment_ids': [1796882167657492],
    });
    expect(task.paymentIds, [1796882167657492]);
    expect(ActivityReport.fromJson(task.toJson()).paymentIds, task.paymentIds);
  });

  /// Grace (allowed) on Revenue; every call is kept.
  Future<(List<(String, Map<String, Object?>?)>, int)> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    double ratio = 1,
    Set<int> linkedTo = const {22},
    AppTab tab = AppTab.revenue,
  }) async {
    final calls = <(String, Map<String, Object?>?)>[];
    SharedPreferences.setMockInitialValues({});
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    final paid = RevenueRepository(db)
        .entriesBetween(DateTime(2000), DateTime(2100));
    final id = paid.first.id;
    final linked = {...linkedTo};
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final tasks = sampleTeamTasks();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(_Team.new),
          currentUserProvider.overrideWith(
            () => _Person(_staff(transactions: true)),
          ),
          navTabProvider.overrideWith(() => InitialTab(tab)),
          accountsEnabledProvider.overrideWithValue(true),
          reportViewProvider.overrideWithValue(sampleReportsStart()),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              calls.add((name, p));
              Map<String, Object?> task(int report) =>
                  tasks.firstWhere((t) => t['id'] == report);
              switch (name) {
                // Not read yet this run (Daily reports not opened).
                case 'reports_meta':
                  return sampleReportsStart().meta.toJson();
                case 'revenue_task_links':
                  return [
                    for (final r in linked)
                      {
                        'revenue_id': id,
                        'report_id': r,
                        'description': task(r)['description'],
                        'user_name': task(r)['user_name'],
                        'status': task(r)['status'],
                        'review': task(r)['review'],
                      },
                  ];
                case 'report_list':
                  return [
                    for (final t in tasks)
                      {
                        ...t,
                        if (linked.contains(t['id'])) 'payment_ids': [id],
                      },
                  ];
                case 'report_save':
                  final saved = (p!['p_report']! as Map)
                      .cast<String, Object?>();
                  return {
                    ...saved,
                    'id': 500,
                    'user_id': saved['user_id'] ?? 9,
                    'review': 'none',
                    'status': saved['status'] ?? 'to_do',
                  };
                case 'report_payment_link':
                  final r = p!['p_report']! as int;
                  if (p['p_on'] == true) {
                    linked.add(r);
                  } else {
                    linked.remove(r);
                  }
                  return {
                    ...task(r),
                    'payment_ids': [if (linked.contains(r)) id],
                  };
              }
              return sampleReportCalls(name, p);
            }),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    return (calls, id);
  }

  testWidgets('staff get All transactions only, read only, with linked '
      'tasks under each payment', (tester) async {
    final (calls, id) = await pump(tester);
    // No Day or Insights, no change log, no adding.
    expect(find.byKey(const ValueKey('revenue-view')), findsNothing);
    expect(find.byKey(const ValueKey('header-change-log')), findsNothing);
    expect(find.byKey(const ValueKey('all-revenue-search')), findsOneWidget);
    expect(find.textContaining('Brian Sample'), findsWidgets);
    expect(calls.any((c) => c.$1 == 'revenue_task_links'), isTrue);
    expect(find.byKey(ValueKey('payment-task-$id-22')), findsOneWidget);
    if (capture) await shot('staff-transactions');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Link to a task: search the tasks, link one, unlink one', (
    tester,
  ) async {
    final (calls, id) = await pump(tester);
    await tester.tap(find.byKey(ValueKey('revenue-more-$id')));
    await tester.pumpAndSettle();
    // No Remove or edit for staff: only linking and the payer's payments.
    expect(find.text('Remove'), findsNothing);
    await tester.tap(find.byKey(ValueKey('revenue-link-$id')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'Link to a task'), findsOneWidget);
    // The search starts with the payer's name.
    final search = calls.lastWhere((c) => c.$1 == 'report_list').$2!;
    expect((search['p_filter']! as Map)['search'], 'Brian Sample');
    if (capture) await shot('staff-transactions-link');
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('link-task-21')),
        matching: find.text('Link'),
      ),
    );
    await tester.pumpAndSettle();
    final link = calls.lastWhere((c) => c.$1 == 'report_payment_link').$2!;
    expect(link, {'p_report': 21, 'p_revenue': id, 'p_on': true});
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('link-task-21')),
        matching: find.text('Linked'),
      ),
      findsOneWidget,
    );
    // Task 22 was linked already: tapping Linked unlinks it.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('link-task-22')),
        matching: find.text('Linked'),
      ),
    );
    await tester.pumpAndSettle();
    final unlink = calls.lastWhere((c) => c.$1 == 'report_payment_link').$2!;
    expect(unlink, {'p_report': 22, 'p_revenue': id, 'p_on': false});
    await tester.tap(find.byKey(const ValueKey('link-task-done')));
    await tester.pumpAndSettle();
    // The list reads the links again: task 21 now, not task 22.
    expect(find.byKey(ValueKey('payment-task-$id-21')), findsOneWidget);
    expect(find.byKey(ValueKey('payment-task-$id-22')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a linked task opens from the payment; its Payments field '
      'shows the payment and can unlink it', (tester) async {
    final (calls, id) = await pump(tester);
    await tester.tap(find.byKey(ValueKey('payment-task-$id-22')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-detail')), findsOneWidget);
    await openTaskRow(tester, 'payments');
    final chip = find.byKey(ValueKey('detail-payment-chip-$id'));
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: chip, matching: find.textContaining('12,500')),
      findsOneWidget,
    );
    if (capture) await shot('staff-transactions-task');
    await tester.tap(
      find.descendant(
        of: chip,
        matching: find.byTooltip('Unlink this payment'),
      ),
    );
    await tester.pumpAndSettle();
    final unlink = calls.lastWhere((c) => c.$1 == 'report_payment_link').$2!;
    expect(unlink, {'p_report': 22, 'p_revenue': id, 'p_on': false});
    expect(chip, findsNothing);
    expect(find.byKey(const ValueKey('detail-link-payment')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Samsung tablet upright: the list, the link dialog and the '
      'task\'s payments fit', (tester) async {
    // Galaxy Tab S10 FE held upright.
    final (_, id) = await pump(tester, size: const Size(720, 1152));
    if (capture) await shot('tablet-portrait-staff-transactions');
    await tester.tap(find.byKey(ValueKey('revenue-more-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('revenue-link-$id')));
    await tester.pumpAndSettle();
    if (capture) await shot('tablet-portrait-staff-transactions-link');
    await tester.tap(find.byKey(const ValueKey('link-task-done')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('payment-task-$id-22')));
    await tester.pumpAndSettle();
    await openTaskRow(tester, 'payments');
    final chip = find.byKey(ValueKey('detail-payment-chip-$id'));
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    if (capture) await shot('tablet-portrait-staff-transactions-task');
    expect(tester.takeException(), isNull);
  });

  testWidgets('an approved task still takes and gives up payments', (
    tester,
  ) async {
    final (calls, id) = await pump(tester, linkedTo: {27});
    await tester.tap(find.byKey(ValueKey('payment-task-$id-27')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-detail')), findsOneWidget);
    await openTaskRow(tester, 'payments');
    final chip = find.byKey(ValueKey('detail-payment-chip-$id'));
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('detail-link-payment')), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: chip,
        matching: find.byTooltip('Unlink this payment'),
      ),
    );
    await tester.pumpAndSettle();
    final unlink = calls.lastWhere((c) => c.$1 == 'report_payment_link').$2!;
    expect(unlink, {'p_report': 27, 'p_revenue': id, 'p_on': false});
    await tester.tap(find.byKey(const ValueKey('detail-link-payment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('pick-payment-$id')));
    await tester.pumpAndSettle();
    final relink = calls.lastWhere((c) => c.$1 == 'report_payment_link').$2!;
    expect(relink, {'p_report': 27, 'p_revenue': id, 'p_on': true});
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new task: payments go with it, and a step takes a student '
      'and a payment', (tester) async {
    final (calls, id) = await pump(tester, tab: AppTab.dailyReports);
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Pay the visa fee',
    );
    await tester.tap(find.byKey(const ValueKey('new-payments')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-link-payment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('pick-payment-$id')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('report-payment-chip-$id')), findsOneWidget);
    // A step, with the payment on it.
    await tester.ensureVisible(find.byKey(const ValueKey('report-more')));
    await tester.tap(find.byKey(const ValueKey('report-more')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('checklist-add')),
      'Send the receipt',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    Finder byKeyStart(String start) => find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith(start),
    );
    final link = byKeyStart('checklist-link-').first;
    final stepId = (tester.widget(link).key! as ValueKey<String>).value
        .substring('checklist-link-'.length);
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.text('Add a student'), findsNothing);
    await tester.tap(find.byKey(ValueKey('checklist-link-payment-$stepId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('pick-payment-$id')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('checklist-payment-$stepId-$id')),
      findsOneWidget,
    );
    // And while a step is being typed: it's on it once it's added.
    await tester.enterText(
      find.byKey(const ValueKey('checklist-add')),
      'Keep the slip',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('checklist-attach')));
    await tester.tap(find.byKey(const ValueKey('checklist-attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('checklist-link-payment-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('pick-payment-$id')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('checklist-payment-new-$id')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('checklist-add-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('checklist-payment-new-$id')), findsNothing);
    if (capture) await shot('new-task-payments');
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await tester.pumpAndSettle();
    final save =
        (calls.lastWhere((c) => c.$1 == 'report_save').$2!['p_report']! as Map)
            .cast<String, Object?>();
    expect(save['payment_ids'], [id]);
    final steps = save['checklist']! as List;
    expect((steps.last as Map)['text'], 'Keep the slip');
    expect((steps.last as Map)['payments'], [id]);
    expect(steps.take(1), [
      {
        'id': stepId,
        'text': 'Send the receipt',
        'done': false,
        'payments': [id],
        'records': <Object?>[],
        'files': <Object?>[],
      },
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Assign a task: no Helpers (everyone goes in "Choose a '
      'person"), Payments there', (tester) async {
    await pump(tester, tab: AppTab.dailyReports);
    await tester.tap(find.byKey(const ValueKey('assign-task-top')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'Assign a task'), findsOneWidget);
    expect(find.byKey(const ValueKey('new-helpers')), findsNothing);
    expect(find.byKey(const ValueKey('new-payments')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hi-res: staff transactions at 200%', (tester) async {
    await pump(tester, size: const Size(3000, 2000), ratio: 2);
    if (capture) await shot('hi-res-staff-transactions');
    expect(tester.takeException(), isNull);
  });
}
