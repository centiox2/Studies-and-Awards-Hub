import 'dart:async';
import 'dart:io';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/screens/daily_reports/notifications_sheet.dart';
import 'package:client_tracker/screens/dashboard/who_away_card.dart';
import 'package:client_tracker/screens/leave/leave_request_dialog.dart';
import 'package:client_tracker/screens/leave/leave_screen.dart';
import 'package:client_tracker/screens/weekly_tracker/weekly_tracker_screen.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/holidays_service.dart';
import 'package:client_tracker/services/leave_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

import 'package:client_tracker/models/dates.dart';

/// The leave calendar: asking for leave, approving it, days left, the
/// team's calendar, "Who's away" on the Overview, the Weekly tracker's
/// "On leave" and the leave notifications.

final _today = DateUtils.dateOnly(DateTime.now());
DateTime _in(int days) =>
    DateTime(_today.year, _today.month, _today.day + days);
String _iso(DateTime d) => dateKey(d);

/// The next Monday after today.
final _monday = _in(8 - _today.weekday);

/// The online database, as leave uses it.
class _Cloud {
  _Cloud({this.admin = false, this.approver = false});

  bool admin;
  bool approver;
  final holidays = <String, String>{};

  /// A slow connection: a holiday is saved once this is done.
  Completer<void>? slow;
  final calls = <(String, Map<String, Object?>)>[];

  Map<String, Object?> request(
    int id, {
    int userId = 1,
    String name = 'Mary Wanjiru',
    int? staffId,
    String? type = 'annual',
    required DateTime start,
    required DateTime end,
    String status = 'approved',
    String note = '',
    String decidedBy = '',
    String decisionNote = '',
    int? left,
  }) => {
    'id': id,
    'user_id': userId,
    'name': name,
    'staff_id': ?staffId,
    'type': ?type,
    'start_date': _iso(start),
    'end_date': _iso(end),
    'days': leaveWorkingDays(start, end),
    'note': note,
    'status': status,
    'decided_by_name': decidedBy,
    'decision_note': decisionNote,
    'left': ?left,
  };

  late List<Map<String, Object?>> mine = [
    request(
      1,
      start: _monday,
      end: _monday.add(const Duration(days: 4)),
      status: 'pending',
      note: 'Family wedding in Nakuru',
    ),
    request(
      2,
      type: 'sick',
      start: _in(-20),
      end: _in(-19),
      decidedBy: 'Hana Head',
      decisionNote: 'Get well soon',
    ),
  ];

  late List<Map<String, Object?>> toApprove = [
    request(
      7,
      userId: 2,
      name: 'Otis Kamau',
      start: _monday.add(const Duration(days: 7)),
      end: _monday.add(const Duration(days: 9)),
      status: 'pending',
      note: 'Graduation',
      left: 2,
    ),
    request(
      8,
      userId: 3,
      name: 'Bernard Njeri',
      type: 'other',
      start: _monday.add(const Duration(days: 14)),
      end: _monday.add(const Duration(days: 14)),
      status: 'pending',
      left: 5,
    ),
  ];

  late List<Map<String, Object?>> team = [
    request(
      20,
      userId: 4,
      name: 'Grace Achieng',
      staffId: 41,
      type: null,
      start: _today,
      end: _in(2),
    ),
    request(
      21,
      userId: 5,
      name: 'Peter Mwangi',
      type: null,
      start: _in(1),
      end: _in(1),
    ),
    request(
      22,
      userId: 6,
      name: 'Faith Otieno',
      type: 'sick',
      start: _today,
      end: _today,
      note: 'Clinic',
    ),
    request(
      23,
      userId: 7,
      name: 'Samuel Kiprono',
      type: null,
      start: _in(9),
      end: _in(12),
    ),
  ];

  Future<Object?> call(String name, [Map<String, Object?>? params]) async {
    calls.add((name, params ?? const {}));
    switch (name) {
      case 'leave_list':
        return {
          'me': {'id': 1, 'admin': admin, 'approver': approver || admin},
          'today': _iso(_today),
          'mine': mine,
          'to_approve': approver || admin ? toApprove : const [],
          'team': team,
        };
      case 'leave_balances':
        return {
          'user_id': 1,
          'name': 'Mary Wanjiru',
          'year': _today.year,
          'types': [
            {'type': 'annual', 'allowance': 21, 'used': 5, 'pending': 5},
            {'type': 'sick', 'allowance': 10, 'used': 2, 'pending': 0},
            {'type': 'other', 'allowance': 5, 'used': 0, 'pending': 0},
          ],
        };
      case 'leave_request':
        return request(
          30,
          type: params!['p_type'] as String,
          start: DateTime.parse(params['p_start'] as String),
          end: DateTime.parse(params['p_end'] as String),
          status: 'pending',
          note: params['p_note'] as String,
        );
      case 'leave_decide':
        final r = toApprove.firstWhere((r) => r['id'] == params!['p_id']);
        toApprove.remove(r);
        return {
          ...r,
          'status': params!['p_approve'] == true ? 'approved' : 'declined',
        };
      case 'leave_cancel':
        final r = mine.firstWhere((r) => r['id'] == params!['p_id']);
        r['status'] = 'cancelled';
        return r;
      case 'leave_allowances':
        return {
          'defaults': {'annual': 21, 'sick': 10, 'other': 5},
          'people': [
            {'user_id': 1, 'name': 'Mary Wanjiru', 'annual': 25},
            {'user_id': 2, 'name': 'Otis Kamau'},
          ],
        };
      case 'holidays':
        return [
          for (final h in holidays.entries) {'day': h.key, 'name': h.value},
        ];
      case 'holiday_save':
        await slow?.future;
        holidays[params!['p_day'] as String] = params['p_name'] as String;
        return null;
      case 'holiday_remove':
        holidays.remove(params!['p_day']);
        return null;
      case 'leave_allowances_save':
        return call('leave_allowances');
    }
    throw StateError('unexpected $name');
  }

  Map<String, Object?>? last(String name) =>
      calls.lastWhere((c) => c.$1 == name, orElse: () => ('', {})).$2;
}

void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';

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

  group('days and balances', () {
    test('working days count Monday to Friday only', () {
      // Mon 4 – Sun 10 Jan 2027.
      expect(leaveWorkingDays(DateTime(2027, 1, 4), DateTime(2027, 1, 10)), 5);
      expect(leaveWorkingDays(DateTime(2027, 1, 9), DateTime(2027, 1, 10)), 0);
      expect(leaveWorkingDays(DateTime(2027, 1, 8), DateTime(2027, 1, 11)), 2);
      expect(leaveWorkingDays(DateTime(2027, 1, 8), DateTime(2027, 1, 7)), 0);
      // Across the new year: each year counts its own days.
      // Half days count half, and read as such.
      final half = LeaveRequest.fromJson({
        'id': 1,
        'user_id': 1,
        'start_date': '2027-01-04',
        'end_date': '2027-01-04',
        'half': 'am',
      });
      expect(half.workingDays, .5);
      expect(half.half, HalfDay.morning);
      expect(workingDaysText(.5), 'Half a day');
      expect(workingDaysText(1.5), '1.5 working days');
      expect(daysText(2.0), '2 days');
      final s = DateTime(2026, 12, 30), e = DateTime(2027, 1, 5);
      expect(leaveWorkingDays(s, e), 5);
      expect(leaveWorkingDaysIn(2026, s, e), 2);
      expect(leaveWorkingDaysIn(2027, s, e), 3);
    });

    test('dates read short, with the year only when it isn’t this one', () {
      final now = DateTime(2027, 1, 2);
      expect(
        leaveDates(DateTime(2027, 1, 4), DateTime(2027, 1, 8), today: now),
        '4 – 8 Jan',
      );
      expect(
        leaveDates(DateTime(2027, 1, 4), DateTime(2027, 1, 4), today: now),
        'Mon 4 Jan',
      );
      expect(
        leaveDates(DateTime(2027, 1, 29), DateTime(2027, 2, 2), today: now),
        '29 Jan – 2 Feb',
      );
      expect(
        leaveDates(DateTime(2026, 12, 30), DateTime(2027, 1, 5), today: now),
        '30 Dec 2026 – 5 Jan 2027',
      );
      expect(workingDaysText(1), '1 working day');
      expect(daysText(-3), '-3 days');
    });

    test('balances: left, and left after more days', () {
      final b = LeaveBalances.fromJson({
        'user_id': 1,
        'name': 'Mary',
        'year': 2027,
        'types': [
          {'type': 'annual', 'allowance': 21, 'used': 5, 'pending': 3},
          {'type': 'sick', 'allowance': 10, 'used': 12},
        ],
      });
      final annual = b.of(LeaveType.annual)!;
      expect(annual.left, 16);
      expect(annual.leftAfter(5), 11);
      expect(annual.pending, 3);
      expect(b.of(LeaveType.sick)!.left, -2);
      expect(b.of(LeaveType.other), isNull);
    });

    test('requests: who may cancel, which days they cover', () {
      final today = DateTime(2027, 1, 6);
      LeaveRequest r(String status, DateTime start) => LeaveRequest.fromJson({
        'id': 1,
        'user_id': 1,
        'name': 'Mary',
        'type': 'annual',
        'start_date': _iso(start),
        'end_date': _iso(start.add(const Duration(days: 2))),
        'status': status,
      });
      expect(r('pending', DateTime(2027, 1, 4)).canCancel(today), isTrue);
      expect(r('approved', DateTime(2027, 1, 7)).canCancel(today), isTrue);
      expect(r('approved', DateTime(2027, 1, 6)).canCancel(today), isFalse);
      expect(r('declined', DateTime(2027, 1, 9)).canCancel(today), isFalse);
      expect(r('cancelled', DateTime(2027, 1, 9)).canCancel(today), isFalse);
      final a = r('approved', DateTime(2027, 1, 4));
      expect(a.covers(DateTime(2027, 1, 6, 15)), isTrue);
      expect(a.covers(DateTime(2027, 1, 7)), isFalse);
      expect(a.workingDays, 3);
      // On the team calendar, others' type isn't sent: approved, no type.
      final team = LeaveRequest.fromJson({
        'id': 2,
        'user_id': 4,
        'name': 'Grace',
        'staff_id': 41,
        'start_date': '2027-01-04',
        'end_date': '2027-01-05',
      });
      expect(team.type, isNull);
      expect(team.status, LeaveStatus.approved);
      expect(
        leaveStaffByDay(
          [team, a],
          [DateTime(2027, 1, 4), DateTime(2027, 1, 6)],
        ),
        {
          '2027-01-04': {41},
          '2027-01-06': <int>{},
        },
      );
    });

    test('the service sends what the server expects', () async {
      final cloud = _Cloud();
      final s = LeaveService(cloud.call);
      await s.request(
        type: LeaveType.sick,
        start: DateTime(2027, 1, 4),
        end: DateTime(2027, 1, 5),
        note: '  Flu ',
      );
      expect(cloud.last('leave_request'), {
        'p_type': 'sick',
        'p_start': '2027-01-04',
        'p_end': '2027-01-05',
        'p_note': 'Flu',
      });
      await s.saveAllowances(
        defaults: {LeaveType.annual: 24},
        people: {
          1: {LeaveType.annual: null, LeaveType.sick: 12},
        },
      );
      expect(cloud.last('leave_allowances_save'), {
        'p_defaults': {'annual': 24},
        'p_people': [
          {'user_id': 1, 'annual': null, 'sick': 12},
        ],
      });
      final a = await s.allowances();
      expect(a.defaults[LeaveType.sick], 10);
      expect(a.people.first.days[LeaveType.annual], 25);
      expect(a.people.last.days[LeaveType.annual], isNull);
    });
  });

  group('notifications', () {
    ReportNotification n(String kind, String body) =>
        ReportNotification.fromJson({
          'id': 1,
          'kind': kind,
          'created_at': DateTime.now().toIso8601String(),
          'body': body,
          'task': body,
          'actor_name': 'Hana Head',
        });

    test('worded, filtered, switchable and popping up', () {
      final ask = n('leave_request', 'Annual leave, 4 Jan – 8 Jan 2027.');
      expect(ask.kind, NotificationKind.leaveRequest);
      expect(ask.title, 'Hana Head asked for leave');
      expect(ask.detail, 'Annual leave, 4 Jan – 8 Jan 2027.');
      expect(
        n('leave_request', 'Cancelled: Annual leave, 4 Jan.').title,
        'Hana Head cancelled their leave',
      );
      final yes = n('leave_decision', 'Approved: Annual leave, 4 Jan – Enjoy');
      expect(yes.title, 'Hana Head approved your leave');
      expect(yes.detail, 'Annual leave, 4 Jan – Enjoy');
      expect(
        n('leave_decision', 'Declined: Sick leave, 4 Jan.').title,
        'Hana Head declined your leave',
      );
      expect(notificationShown(yes, NotificationFilter.leave), isTrue);
      expect(
        notificationShown(n('mention', 'x'), NotificationFilter.leave),
        isFalse,
      );
      expect(notificationShown(yes, NotificationFilter.tasks), isFalse);
      expect(popUpKinds, containsAll(['leave_request', 'leave_decision']));
      expect(
        notificationKinds.map((k) => k.$1),
        containsAll(['leave_request', 'leave_decision']),
      );
    });
  });

  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  Future<ProviderContainer> pumpIn(
    WidgetTester tester,
    Widget child, {
    required _Cloud cloud,
    Size size = const Size(1400, 1000),
    Brightness brightness = Brightness.light,
    double text = 1,
    bool available = true,
    LeaveService? service,
    List extra = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        leaveAvailableProvider.overrideWithValue(available),
        leaveServiceProvider.overrideWithValue(
          service ?? LeaveService(cloud.call),
        ),
        ...extra,
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: child,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Widget opener({LeaveTab tab = LeaveTab.calendar}) => Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: TextButton(
          key: const ValueKey('open'),
          onPressed: () => showLeaveDialog(context, tab: tab),
          child: const Text('Open'),
        ),
      ),
    ),
  );

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
  }

  group('the Leave page', () {
    testWidgets('the team calendar: who is away, on the day picked', (
      tester,
    ) async {
      final cloud = _Cloud();
      await pumpIn(tester, opener(), cloud: cloud);
      await open(tester);
      expect(find.byKey(const ValueKey('leave-page')), findsOne);
      // Today: Grace and Faith, by name.
      final heading = find.byKey(const ValueKey('leave-day-heading'));
      expect(tester.widget<Text>(heading).data, startsWith('Away on '));
      expect(find.byKey(const ValueKey('leave-away-20')), findsOne);
      expect(find.byKey(const ValueKey('leave-away-22')), findsOne);
      expect(find.byKey(const ValueKey('leave-away-21')), findsNothing);
      // Others' type isn't known: the row says no type for Grace.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('leave-away-20')),
          matching: find.textContaining('Annual'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('leave-away-22')),
          matching: find.textContaining('Sick leave'),
        ),
        findsOne,
      );
      // Read for the month shown, with a week either side.
      final asked = cloud.last('leave_list')!;
      expect(asked['p_from'], _iso(DateTime(_today.year, _today.month, -6)));
      // Not an approver: no Approvals, no Allowances.
      expect(find.byKey(const ValueKey('leave-tab-approvals')), findsNothing);
      expect(find.byKey(const ValueKey('leave-allowances')), findsNothing);
      // The next month is read when shown.
      await tester.tap(find.byKey(const ValueKey('leave-month-next')));
      await tester.pumpAndSettle();
      final next = DateTime(_today.year, _today.month + 1);
      expect(
        cloud.last('leave_list')!['p_to'],
        _iso(DateTime(next.year, next.month + 1, 7)),
      );
    });

    testWidgets('my leave: days left, requests, and cancelling', (
      tester,
    ) async {
      final cloud = _Cloud();
      await pumpIn(tester, opener(tab: LeaveTab.mine), cloud: cloud);
      await open(tester);
      final annual = find.byKey(const ValueKey('leave-balance-annual'));
      expect(
        find.descendant(of: annual, matching: find.text('5 used · 5 waiting')),
        findsOne,
      );
      expect(
        find.descendant(of: annual, matching: find.textContaining('16')),
        findsOne,
      );
      expect(find.byKey(const ValueKey('leave-mine-1')), findsOne);
      expect(find.text('Approved by Hana Head: Get well soon'), findsOne);
      // Only the waiting one can be cancelled (the other is past).
      expect(find.byKey(const ValueKey('leave-cancel-1')), findsOne);
      expect(find.byKey(const ValueKey('leave-cancel-2')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('leave-cancel-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('leave-cancel-go')));
      await tester.pumpAndSettle();
      expect(cloud.last('leave_cancel'), {'p_id': 1});
      expect(find.byKey(const ValueKey('leave-cancel-1')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('leave-mine-1')),
          matching: find.text('Cancelled'),
        ),
        findsOne,
      );
    });

    testWidgets('leave over New Year: only this year’s days come off what’s '
        'left of it', (tester) async {
      final cloud = _Cloud(approver: true);
      cloud.toApprove = [
        cloud.request(
          9,
          userId: 2,
          name: 'Otis Kamau',
          // Four working days in 2026, six in 2027.
          start: DateTime(2026, 12, 28),
          end: DateTime(2027, 1, 8),
          status: 'pending',
          left: 5,
        ),
      ];
      await pumpIn(tester, opener(tab: LeaveTab.approvals), cloud: cloud);
      await open(tester);
      expect(find.text('5 days of annual left, 1 day after'), findsOne);
    });

    testWidgets('approvers answer requests; declining asks why', (
      tester,
    ) async {
      final cloud = _Cloud(approver: true);
      await pumpIn(tester, opener(tab: LeaveTab.approvals), cloud: cloud);
      await open(tester);
      expect(find.text('Approvals · 2'), findsOne);
      expect(find.byKey(const ValueKey('leave-allowances')), findsNothing);
      // Otis asks for 3 days with 2 left.
      expect(find.text('2 days of annual left: 1 day over'), findsOne);
      expect(find.text('5 days of other left, 4 days after'), findsOne);
      await tester.tap(find.byKey(const ValueKey('leave-approve-7')));
      await tester.pumpAndSettle();
      expect(cloud.last('leave_decide'), {
        'p_id': 7,
        'p_approve': true,
        'p_note': '',
      });
      expect(find.text('Approvals · 1'), findsOne);
      await tester.tap(find.byKey(const ValueKey('leave-decline-8')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('leave-decline-note')),
        'Two others are away',
      );
      await tester.tap(find.byKey(const ValueKey('leave-decline-go')));
      await tester.pumpAndSettle();
      expect(cloud.last('leave_decide'), {
        'p_id': 8,
        'p_approve': false,
        'p_note': 'Two others are away',
      });
      expect(find.text('Nothing waiting'), findsOne);
    });

    testWidgets('a public holiday: named, not counted, and '
        'looked after by the admins', (tester) async {
      addTearDown(() => HolidayBook.all = const {});
      final cloud = _Cloud(admin: true)
        ..holidays[_iso(_monday)] = 'Madaraka Day';
      final container = await pumpIn(tester, opener(), cloud: cloud);
      container.listen(holidaysProvider, (_, _) {});
      await tester.pumpAndSettle();
      expect(HolidayBook.nameOf(_monday), 'Madaraka Day');
      expect(
        leaveWorkingDays(_monday, _monday.add(const Duration(days: 4))),
        4,
      );
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('leave-holidays')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('holidays-${_monday.year}')));
      await tester.pumpAndSettle();
      final row = find.byKey(
        ValueKey('holiday-${_monday.month}-${_monday.day}'),
      );
      expect(row, findsOne);
      // Renamed.
      await tester.tap(find.text('Madaraka Day').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('holiday-name')),
          matching: find.byType(TextField),
        ),
        'Office day',
      );
      await tester.tap(find.byKey(const ValueKey('holiday-save')));
      await tester.pumpAndSettle();
      expect(cloud.last('holiday_save'), {
        'p_day': _iso(_monday),
        'p_name': 'Office day',
      });
      expect(HolidayBook.nameOf(_monday), 'Office day');
      // Taken off, after asking.
      await tester.tap(find.byTooltip('Take off Office day'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take off'));
      await tester.pumpAndSettle();
      expect(cloud.last('holiday_remove'), {'p_day': _iso(_monday)});
      expect(row, findsNothing);
      expect(HolidayBook.has(_monday), isFalse);
    });

    testWidgets('a holiday saved after its window was closed still shows', (
      tester,
    ) async {
      addTearDown(() => HolidayBook.all = const {});
      final cloud = _Cloud(admin: true)
        ..holidays[_iso(_monday)] = 'Madaraka Day'
        ..slow = Completer<void>();
      final container = await pumpIn(tester, opener(), cloud: cloud);
      container.listen(holidaysProvider, (_, _) {});
      await tester.pumpAndSettle();
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('leave-holidays')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('holidays-${_monday.year}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Madaraka Day').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('holiday-save')));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      final before = container.read(leaveVersionProvider);
      Navigator.of(
        tester.element(find.byKey(const ValueKey('holidays-window'))),
      ).pop();
      // (It keeps turning while it waits, so nothing settles.)
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(find.byKey(const ValueKey('holidays-window')), findsNothing);
      cloud.slow!.complete();
      await tester.pumpAndSettle();
      // What shows leave counts its days again.
      expect(container.read(leaveVersionProvider), before + 1);
    });

    testWidgets('admins set the allowances', (tester) async {
      final cloud = _Cloud(admin: true);
      await pumpIn(tester, opener(), cloud: cloud);
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('leave-allowances')));
      await tester.pumpAndSettle();
      expect(find.text('Leave allowances'), findsOne);
      await tester.enterText(
        find.byKey(const ValueKey('leave-default-annual')),
        '24',
      );
      // Mary goes back to the default; Otis gets 12 sick days.
      await tester.enterText(
        find.byKey(const ValueKey('leave-own-1-annual')),
        '',
      );
      await tester.enterText(
        find.byKey(const ValueKey('leave-own-2-sick')),
        '12',
      );
      await tester.tap(find.byKey(const ValueKey('leave-allowances-save')));
      await tester.pumpAndSettle();
      expect(cloud.last('leave_allowances_save'), {
        'p_defaults': {'annual': 24},
        'p_people': [
          {'user_id': 1, 'annual': null},
          {'user_id': 2, 'sick': 12},
        ],
      });
      expect(find.text('Leave allowances'), findsNothing);
    });
  });

  group('asking for leave', () {
    final balances = LeaveBalances.fromJson({
      'user_id': 1,
      'name': 'Mary',
      'year': _monday.year,
      'types': [
        {'type': 'annual', 'allowance': 21, 'used': 18},
        {'type': 'sick', 'allowance': 10, 'used': 0},
        {'type': 'other', 'allowance': 5, 'used': 0},
      ],
    });

    Widget form({DateTimeRange? days, List<LeaveRequest> mine = const []}) =>
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const ValueKey('open'),
                onPressed: () => showLeaveRequestDialog(
                  context,
                  balances: balances,
                  mine: mine,
                  days: days,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        );

    final week = DateTimeRange(
      start: _monday,
      end: _monday.add(const Duration(days: 6)),
    );

    testWidgets('shows the working days and what’s left after', (tester) async {
      final cloud = _Cloud();
      await pumpIn(tester, form(days: week), cloud: cloud);
      await open(tester);
      final summary = find.byKey(const ValueKey('leave-request-summary'));
      expect(
        find.descendant(of: summary, matching: find.text('5 working days')),
        findsOne,
      );
      // The weekend isn't counted; only 3 annual days are left (the days
      // in the balance's year come off it).
      final counted = leaveWorkingDaysIn(_monday.year, week.start, week.end);
      expect(
        find.descendant(
          of: summary,
          matching: find.text(leaveAfterText(LeaveType.annual, 3, 3 - counted)),
        ),
        findsOne,
      );
      expect(
        leaveAfterText(LeaveType.annual, 3, -2),
        'Annual: 3 days left, 2 days over',
      );
      expect(
        find.textContaining('More than you have left'),
        counted > 3 ? findsOne : findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('leave-type-sick')));
      await tester.pumpAndSettle();
      expect(
        find.text(leaveAfterText(LeaveType.sick, 10, 10 - counted)),
        findsOne,
      );
      await tester.enterText(
        find.byKey(const ValueKey('leave-request-note')),
        'Doctor’s note to follow',
      );
      await tester.tap(find.byKey(const ValueKey('leave-request-send')));
      await tester.pumpAndSettle();
      expect(cloud.last('leave_request'), {
        'p_type': 'sick',
        'p_start': _iso(week.start),
        'p_end': _iso(week.end),
        'p_note': 'Doctor’s note to follow',
      });
      expect(find.byKey(const ValueKey('leave-request-dialog')), findsNothing);
    });

    testWidgets('says why before sending: no days, weekend, overlap', (
      tester,
    ) async {
      final cloud = _Cloud();
      final saturday = _monday.add(const Duration(days: 5));
      await pumpIn(
        tester,
        form(
          days: DateTimeRange(
            start: saturday,
            end: saturday.add(const Duration(days: 1)),
          ),
        ),
        cloud: cloud,
      );
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('leave-request-send')));
      await tester.pumpAndSettle();
      expect(find.text('Those days are all weekend or holidays.'), findsOne);
      expect(cloud.last('leave_request'), isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await pumpIn(
        tester,
        form(
          days: week,
          mine: [
            LeaveRequest(
              id: 1,
              userId: 1,
              name: 'Mary',
              start: _monday.add(const Duration(days: 2)),
              end: _monday.add(const Duration(days: 2)),
              status: LeaveStatus.pending,
            ),
          ],
        ),
        cloud: cloud,
      );
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('leave-request-send')));
      await tester.pumpAndSettle();
      expect(
        find.text('You already have leave on some of those days.'),
        findsOne,
      );
      expect(cloud.last('leave_request'), isEmpty);
    });

    testWidgets('half a day: one day only, sent as its half', (tester) async {
      final cloud = _Cloud();
      final day = _monday.add(const Duration(days: 8));
      await pumpIn(
        tester,
        Scaffold(
          body: LeaveRequestDialog(
            initialDays: DateTimeRange(start: day, end: day),
          ),
        ),
        cloud: cloud,
      );
      expect(find.text('1 working day'), findsOne);
      await tester.tap(find.byKey(const ValueKey('leave-pm')));
      await tester.pumpAndSettle();
      expect(find.text('Half a day'), findsOne);
      await tester.tap(find.byKey(const ValueKey('leave-request-send')));
      await tester.pumpAndSettle();
      expect(cloud.last('leave_request')!['p_half'], 'pm');
    });

    testWidgets('a server refusal is said plainly', (tester) async {
      final cloud = _Cloud();
      await pumpIn(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: const ValueKey('open'),
              onPressed: () => showLeaveRequestDialog(context, days: week),
              child: const Text('Open'),
            ),
          ),
        ),
        cloud: cloud,
        service: LeaveService((name, [params]) async {
          throw CloudException('overlaps');
        }),
      );
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('leave-request-send')));
      await tester.pumpAndSettle();
      expect(
        find.text('You already have leave on some of those days.'),
        findsOne,
      );
      expect(find.byKey(const ValueKey('leave-request-dialog')), findsOne);
    });
  });

  group('elsewhere', () {
    testWidgets('Who’s away on the Overview: today, then coming up', (
      tester,
    ) async {
      final cloud = _Cloud(approver: true);
      await pumpIn(
        tester,
        const Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(width: 480, child: WhoAwayPanel()),
          ),
        ),
        cloud: cloud,
      );
      final card = find.byKey(const ValueKey('overview-who-away'));
      expect(
        find.descendant(of: card, matching: find.text('Who’s away')),
        findsOne,
      );
      expect(find.byKey(const ValueKey('overview-away-20')), findsOne);
      expect(find.byKey(const ValueKey('overview-away-22')), findsOne);
      expect(find.byKey(const ValueKey('overview-soon-21')), findsOne);
      expect(find.byKey(const ValueKey('overview-soon-23')), findsOne);
      expect(find.text('2 requests waiting for your answer'), findsOne);
      // Read from today for four weeks.
      // (Nairobi's day, whatever the device's clock is set to.)
      final day = nairobiToday();
      expect(cloud.last('leave_list'), {
        'p_from': _iso(day),
        'p_to': _iso(DateTime(day.year, day.month, day.day + 28)),
      });
      await tester.tap(find.byKey(const ValueKey('overview-leave-waiting')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('leave-approvals')), findsOne);
    });

    testWidgets('without a personal account the card says so', (tester) async {
      final cloud = _Cloud();
      await pumpIn(
        tester,
        const Scaffold(body: WhoAwayPanel()),
        cloud: cloud,
        available: false,
      );
      expect(find.text('Leave shows here when you’re online.'), findsOne);
      expect(cloud.calls, isEmpty);
    });

    testWidgets('the Weekly tracker marks approved leave as “On leave”', (
      tester,
    ) async {
      trackerClock = () => DateTime(2026, 10, 21, 10);
      addTearDown(() => trackerClock = DateTime.now);
      final weeks = WeekRepository(db);
      final staff = StaffRepository(db).getAll().first;
      weeks.createWeekFor(DateTime(2026, 10, 19));
      final cloud = _Cloud()
        ..team = [
          _Cloud().request(
            40,
            name: staff.name,
            staffId: staff.id,
            start: DateTime(2026, 10, 20),
            end: DateTime(2026, 10, 21),
          ),
        ];
      await pumpIn(
        tester,
        const Scaffold(body: WeeklyTrackerScreen()),
        cloud: cloud,
        size: const Size(1600, 1000),
      );
      expect(cloud.last('leave_list'), {
        'p_from': '2026-10-19',
        'p_to': '2026-10-25',
      });
      // Tuesday and Wednesday (columns 1 and 2): off, marked on leave.
      expect(find.byKey(ValueKey('tracker-on-leave-${staff.id}-1')), findsOne);
      expect(find.byKey(ValueKey('tracker-on-leave-${staff.id}-2')), findsOne);
      expect(
        find.byKey(ValueKey('tracker-on-leave-${staff.id}-0')),
        findsNothing,
      );
      // Nothing was stored as a day off.
      expect(
        db.raw.select('SELECT COUNT(*) AS n FROM staff_day_off;').first['n'],
        0,
      );
      // The Leave button opens the Leave page.
      await tester.tap(find.byKey(const ValueKey('tracker-leave')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('leave-page')), findsOne);
    });

    testWidgets('on a phone the day shows “On leave” too', (tester) async {
      trackerClock = () => DateTime(2026, 10, 20, 10);
      addTearDown(() => trackerClock = DateTime.now);
      final weeks = WeekRepository(db);
      final staff = StaffRepository(db).getAll().first;
      weeks.createWeekFor(DateTime(2026, 10, 19));
      final cloud = _Cloud()
        ..team = [
          _Cloud().request(
            40,
            name: staff.name,
            staffId: staff.id,
            start: DateTime(2026, 10, 20),
            end: DateTime(2026, 10, 20),
          ),
        ];
      await pumpIn(
        tester,
        const Scaffold(body: WeeklyTrackerScreen()),
        cloud: cloud,
        size: const Size(390, 844),
      );
      expect(find.byKey(ValueKey('tracker-on-leave-${staff.id}')), findsOne);
      await tester.tap(find.byKey(const ValueKey('tracker-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tracker-leave')), findsOne);
    });

    testWidgets('a leave notification opens the Leave page', (tester) async {
      final cloud = _Cloud(approver: true);
      final rows = [
        {
          'id': 5,
          'kind': 'leave_request',
          'created_at': DateTime.now().toIso8601String(),
          'body': 'Annual leave, 4 Jan – 8 Jan 2027 (5 working days).',
          'task': 'Annual leave, 4 Jan – 8 Jan 2027 (5 working days).',
          'actor_name': 'Otis Kamau',
          'read': false,
        },
        {
          'id': 4,
          'kind': 'mention',
          'created_at': DateTime.now().toIso8601String(),
          'body': 'Details: hi',
          'task': 'A task',
          'report_id': 9,
          'actor_name': 'Hana Head',
          'read': true,
        },
      ];
      await pumpIn(
        tester,
        Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              key: const ValueKey('open'),
              onPressed: () => showReportNotifications(context, ref),
              child: const Text('Open'),
            ),
          ),
        ),
        cloud: cloud,
        extra: [
          availableAppTabsProvider.overrideWithValue(const [
            AppTab.dailyReports,
          ]),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [params]) async {
              if (name == 'report_notifications') return rows;
              if (name == 'report_badge') return {'unread': 1};
              return null;
            }),
          ),
        ],
      );
      await open(tester);
      expect(find.text('Otis Kamau asked for leave'), findsOne);
      await tester.ensureVisible(
        find.byKey(const ValueKey('notifications-filter-leave')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('notifications-filter-leave')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notification-4')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('notification-5')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('leave-approvals')), findsOne);
    });
  });

  // UI_REVIEW_CAPTURE=1: pictures of the Leave page, the form, approvals,
  // allowances, the Overview card and the tracker.
  for (final (mode, size, scale, brightness) in [
    ('desktop', const Size(1440, 1000), 1.0, Brightness.light),
    ('tablet-portrait-dark', const Size(720, 1152), 1.15, Brightness.dark),
    ('phone', const Size(390, 844), 1.0, Brightness.light),
    ('hi-res', const Size(3000, 2000), 1.0, Brightness.light),
  ]) {
    testWidgets('pictures at $mode', skip: !capture, (tester) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-leave-$name.png'),
      );
      final cloud = _Cloud(admin: true);
      await pumpIn(
        tester,
        opener(),
        cloud: cloud,
        size: size,
        brightness: brightness,
        text: scale,
      );
      await open(tester);
      await shot('calendar');
      await tester.tap(find.byKey(const ValueKey('leave-tab-mine')));
      await tester.pumpAndSettle();
      await shot('mine');
      await tester.tap(find.byKey(const ValueKey('leave-tab-approvals')));
      await tester.pumpAndSettle();
      await shot('approvals');
      await tester.tap(find.byKey(const ValueKey('leave-allowances')));
      await tester.pumpAndSettle();
      await shot('allowances');
      // (A page with an arrow on a phone, a window with Cancel elsewhere.)
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('leave-tab-calendar')));
      await tester.pumpAndSettle();
      // Next Monday may be in the next month.
      if (_monday.month != _today.month) {
        await tester.tap(find.byKey(const ValueKey('leave-month-next')));
        await tester.pumpAndSettle();
      }
      await tester.tap(
        find.byKey(
          ValueKey('leave-day-${_monday.year}-${_monday.month}-${_monday.day}'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('leave-ask')));
      await tester.pumpAndSettle();
      await shot('ask');
    });

    testWidgets('pictures of the card and tracker at $mode', skip: !capture, (
      tester,
    ) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-leave-$name.png'),
      );
      final cloud = _Cloud(approver: true);
      await pumpIn(
        tester,
        Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: size.width < 600 ? size.width : 520,
              child: const Padding(
                padding: EdgeInsets.all(16),
                child: WhoAwayPanel(),
              ),
            ),
          ),
        ),
        cloud: cloud,
        size: size,
        brightness: brightness,
        text: scale,
      );
      await shot('overview-card');

      trackerClock = () => DateTime(2026, 10, 21, 10);
      addTearDown(() => trackerClock = DateTime.now);
      final staff = StaffRepository(db).getAll();
      WeekRepository(db).createWeekFor(DateTime(2026, 10, 19));
      final tracker = _Cloud()
        ..team = [
          _Cloud().request(
            40,
            name: staff.first.name,
            staffId: staff.first.id,
            start: DateTime(2026, 10, 20),
            end: DateTime(2026, 10, 22),
          ),
          if (staff.length > 2)
            _Cloud().request(
              41,
              name: staff[2].name,
              staffId: staff[2].id,
              start: DateTime(2026, 10, 21),
              end: DateTime(2026, 10, 21),
            ),
        ];
      await pumpIn(
        tester,
        const Scaffold(body: WeeklyTrackerScreen()),
        cloud: tracker,
        size: size,
        brightness: brightness,
        text: scale,
      );
      await shot('tracker');
      // Let the tracker's own timers run out before the tree goes.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
