import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/daily_reports/notifications_sheet.dart';
import 'package:client_tracker/screens/settings/notifications_section.dart';
import 'package:client_tracker/services/account_services.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/phone_alerts.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';

import 'test_helpers.dart';

/// Batch D, notifications: the centre (filters, days, read one or all),
/// settings per kind (bell and pop-up), quiet hours and the morning
/// summary, and this device's pop-ups following them.
void main() {
  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  tearDown(() => db.close());

  // Review screenshots (UI_REVIEW_CAPTURE=1 … --update-goldens).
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
        File(Platform.resolvedExecutable)
            .parent
            .parent
            .parent
            .parent
            .parent
            .path;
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

  /// (name, logical size, pixel ratio, dark, text scale)
  const modes = [
    ('desktop', Size(1400, 1000), 1.0, false, 1.0),
    ('hires', Size(1500, 1000), 2.0, false, 1.0),
    ('dark', Size(1400, 1000), 1.0, true, 1.0),
    ('phone', Size(390, 844), 3.0, false, 1.0),
    ('maxtext', Size(1400, 1000), 1.0, false, 1.6),
  ];

  Future<void> pumpIn(
    WidgetTester tester,
    Widget child, {
    List overrides = const [],
    Size size = const Size(1400, 1000),
    double ratio = 1,
    bool dark = false,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size * ratio;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db), ...overrides],
        child: MaterialApp(
          theme: buildAppTheme(dark ? Brightness.dark : Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: child,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('settings', () {
    test('quiet hours wrap past midnight, weekends all day', () {
      const s = NotifySettings(quietFrom: 22 * 60, quietTo: 7 * 60);
      // Office time is UTC+3: 20:00 UTC is 23:00 in Nairobi.
      expect(s.quietAt(DateTime.utc(2026, 12, 9, 20)), isTrue); // Wed 23:00
      expect(s.quietAt(DateTime.utc(2026, 12, 9, 3)), isTrue); // 06:00
      expect(s.quietAt(DateTime.utc(2026, 12, 9, 4)), isFalse); // 07:00
      expect(s.quietAt(DateTime.utc(2026, 12, 9, 9)), isFalse); // 12:00
      const day = NotifySettings(quietFrom: 13 * 60, quietTo: 14 * 60);
      expect(day.quietAt(DateTime.utc(2026, 12, 9, 10, 30)), isTrue);
      expect(day.quietAt(DateTime.utc(2026, 12, 9, 11)), isFalse);
      const weekends = NotifySettings(quietWeekends: true);
      expect(weekends.quietAt(DateTime.utc(2026, 12, 12, 9)), isTrue); // Sat
      expect(weekends.quietAt(DateTime.utc(2026, 12, 11, 9)), isFalse); // Fri
      // Saturday 00:30 in Nairobi is still Friday in UTC.
      expect(weekends.quietAt(DateTime.utc(2026, 12, 11, 21, 30)), isTrue);
      expect(const NotifySettings().quietAt(DateTime.utc(2026)), isFalse);
    });

    test('what pops up: switched on, under the bell, a kind that can', () {
      const s = NotifySettings(off: {'mention'}, pushOff: {'returned'});
      expect(s.popsUp('assigned'), isTrue);
      expect(s.popsUp('returned'), isFalse); // pop-up off
      expect(s.popsUp('mention'), isFalse); // not even under the bell
      expect(s.popsUp('submitted'), isFalse); // only ever under the bell
      expect(s.popsUp('comment'), isTrue);
      expect(s.underBell('returned'), isTrue);
    });

    test('which kinds can pop up is as the server has it', () {
      final s = NotifySettings.fromJson({
        'kinds': [
          {'kind': 'comment', 'label': 'x', 'pops_up': false},
          {'kind': 'submitted', 'label': 'y', 'pops_up': true},
        ],
      });
      expect(s.popsUp('comment'), isFalse);
      expect(s.popsUp('submitted'), isTrue);
      expect(
        [for (final k in s.kinds) (k.$1, k.$4)],
        [('submitted', true), ('comment', false)],
      );
    });

    test('read from and saved to the server as it words them', () async {
      Map<String, Object?>? sent;
      final service = NotifyPrefsService((name, [params]) async {
        if (name == 'user_notify_settings_set') {
          sent = params;
          return {
            'off': params!['p_off'],
            'push_off': params['p_push_off'],
            'quiet_from': params['p_quiet_from'],
            'quiet_to': params['p_quiet_to'],
            'quiet_weekends': params['p_quiet_weekends'],
            'digest_minute': params['p_digest_minute'],
            'quiet_now': true,
          };
        }
        return {
          'off': ['comment'],
          'push_off': [],
          'quiet_from': null,
          'quiet_to': null,
          'quiet_weekends': false,
          'digest_minute': 480,
          'quiet_now': false,
        };
      });
      final s = await service.settings();
      expect(s.off, {'comment'});
      expect(s.digestMinute, 480);
      expect(s.hasQuietHours, isFalse);
      final saved = await service.save(
        s.copyWith(
          quietFrom: () => 1320,
          quietTo: () => 420,
          pushOff: {'digest'},
        ),
      );
      expect(sent, {
        'p_off': ['comment'],
        'p_push_off': ['digest'],
        'p_quiet_from': 1320,
        'p_quiet_to': 420,
        'p_quiet_weekends': false,
        'p_digest_minute': 480,
      });
      expect(saved.quietNow, isTrue);
      expect(saved.quietFrom, 1320);
    });

    testWidgets('bell and pop-up per kind, quiet hours and the morning '
        'summary are saved; a failed save goes back', (tester) async {
      final saves = <Map<String, Object?>>[];
      var fail = false;
      Map<String, Object?> state = {
        'off': ['comment'],
        'push_off': ['overdue'],
        'quiet_from': null,
        'quiet_to': null,
        'quiet_weekends': false,
        'digest_minute': null,
        'quiet_now': false,
      };
      final service = NotifyPrefsService((name, [params]) async {
        if (name == 'user_notify_settings_set') {
          if (fail) throw Exception('offline');
          saves.add(params!);
          state = {
            'off': params['p_off'],
            'push_off': params['p_push_off'],
            'quiet_from': params['p_quiet_from'],
            'quiet_to': params['p_quiet_to'],
            'quiet_weekends': params['p_quiet_weekends'],
            'digest_minute': params['p_digest_minute'],
            'quiet_now': false,
          };
        }
        return state;
      });
      await pumpIn(
        tester,
        const Scaffold(
          body: SingleChildScrollView(child: NotificationsSection()),
        ),
        overrides: [
          notifyPrefsProvider.overrideWithValue(service),
          availableAppTabsProvider.overrideWithValue(const [
            AppTab.dailyReports,
          ]),
        ],
      );
      Switch sw(String key) => tester.widget(find.byKey(ValueKey(key)));
      Future<void> tap(String key) async {
        final f = find.byKey(ValueKey(key));
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      expect(sw('notify-comment').value, isFalse);
      expect(sw('notify-assigned').value, isTrue);
      expect(sw('notify-push-assigned').value, isTrue);
      expect(sw('notify-push-overdue').value, isFalse);
      // Messages on tasks pop up too; off under the bell, not that either.
      expect(sw('notify-push-comment').value, isFalse);
      // Sent for review only ever waits under the bell: no pop-up switch.
      expect(find.byKey(const ValueKey('notify-push-submitted')), findsNothing);
      // The summary has its own part, not a row in the table.
      expect(find.byKey(const ValueKey('notify-digest-row')), findsNothing);

      await tap('notify-push-assigned');
      expect(saves.last['p_push_off'], containsAll(['assigned', 'overdue']));
      expect(sw('notify-push-assigned').value, isFalse);

      // Off under the bell: its pop-up is off and can't be switched.
      await tap('notify-mention');
      expect(saves.last['p_off'], containsAll(['comment', 'mention']));
      expect(sw('notify-push-mention').value, isFalse);
      expect(sw('notify-push-mention').onChanged, isNull);

      await tap('notify-quiet');
      expect(saves.last['p_quiet_from'], 22 * 60);
      expect(saves.last['p_quiet_to'], 7 * 60);
      expect(find.text('22:00'), findsOneWidget);
      expect(find.text('07:00'), findsOneWidget);

      await tap('notify-quiet-weekends');
      expect(saves.last['p_quiet_weekends'], isTrue);

      await tap('notify-digest');
      expect(saves.last['p_digest_minute'], 8 * 60);
      expect(find.text('08:00'), findsOneWidget);
      expect(sw('notify-push-digest').value, isTrue);
      await tap('notify-push-digest');
      expect(saves.last['p_push_off'], contains('digest'));

      // Offline: back as it was, and said so.
      fail = true;
      final before = saves.length;
      await tap('notify-quiet');
      expect(saves, hasLength(before));
      expect(find.text('22:00'), findsOneWidget);
      expect(find.textContaining('Couldn’t save that'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('this device', () {
    ReportNotification note(int id, NotificationKind kind) =>
        ReportNotification(
          id: id,
          kind: kind,
          createdAt: DateTime(2026, 12, 9, 9),
          actorName: 'Grace',
          task: 'Audit January files',
          body: kind == NotificationKind.digest ? '2 due today' : '',
        );

    test('pop-ups follow the settings and wait in quiet hours', () {
      final items = [
        note(4, NotificationKind.digest),
        note(3, NotificationKind.returned),
        note(2, NotificationKind.assigned),
      ];
      final wed = DateTime.utc(2026, 12, 9, 9); // 12:00 in Nairobi
      expect(alertsToShow(items, 1, now: wed), hasLength(3));
      expect(
        alertsToShow(
          items,
          1,
          settings: const NotifySettings(pushOff: {'returned'}),
          now: wed,
        ).map((a) => a.id),
        [4, 2],
      );
      expect(
        alertsToShow(
          items,
          1,
          settings: const NotifySettings(quietFrom: 660, quietTo: 780),
          now: wed,
        ),
        isEmpty,
      );
      final digest = alertsToShow(items, 3, now: wed).single;
      expect(digest.title, 'Your morning summary');
      expect(digest.body, '2 due today');
    });

    test('the phone’s background check reads the settings too', () async {
      final shown = <int>[];
      int? last = 1;
      Future<void> run(Object? settings) => backgroundCheck(
        isOn: () async => true,
        account: () async => 'grace\ntoken-1',
        fetch: (_) async => [
          {'id': 2, 'kind': 'assigned', 'created_at': '2026-12-09T06:00:00Z'},
        ],
        fetchSettings: (_) async => settings,
        show: (id, _, _, {link, sound = true}) async => shown.add(id),
        now: DateTime.utc(2026, 12, 9, 9),
        lastShown: (_) async => last,
        setLastShown: (_, id) async => last = id,
      );
      await run({
        'off': [],
        'push_off': ['assigned'],
      });
      expect(shown, isEmpty);
      // Not shown later either: it waits under the bell.
      expect(last, 2);
      last = 1;
      // An older online database without settings: as before.
      await run(null);
      expect(shown, [2]);
    });
  });

  group('notification centre', () {
    final now = DateTime.now();
    // (Just after midnight, minutes ago is still today and the day before
    // still yesterday.)
    String at(Duration ago) {
      final day = DateTime(now.year, now.month, now.day - ago.inDays);
      final then = now.subtract(ago);
      return (then.isBefore(day) ? day : then).toUtc().toIso8601String();
    }

    late List<Map<String, Object?>> rows;
    late List<Object?> marked;

    setUp(() {
      marked = [];
      rows = [
        {
          'id': 6,
          'kind': 'mention',
          'created_at': at(const Duration(minutes: 5)),
          'actor_name': 'Grace Wanjiru',
          'report_id': 11,
          'task': 'Audit January files',
          'body': 'Details: @zawadi please check the totals',
        },
        {
          'id': 5,
          'kind': 'digest',
          'created_at': at(const Duration(minutes: 30)),
          'body': '2 due today · 1 overdue · 3 unread',
        },
        {
          'id': 4,
          'kind': 'returned',
          'created_at': at(const Duration(days: 1)),
          'actor_name': 'Brian Otieno',
          'report_id': 12,
          'task': 'Visa checklist for Perth',
          'body': 'Add the second passport page',
          'read': true,
        },
        {
          'id': 3,
          'kind': 'approved',
          'created_at': at(const Duration(days: 1, hours: 1)),
          'actor_name': 'Brian Otieno',
          'report_id': 13,
          'task': 'Call the three new leads',
          'read': true,
        },
        {
          'id': 2,
          'kind': 'follow_up',
          'created_at': at(const Duration(days: 4)),
          'body': 'Wanjiku Kamau and 2 more have had no dated note in 30 days',
        },
        {
          'id': 1,
          'kind': 'assigned',
          'created_at': at(const Duration(days: 6)),
          'actor_name': 'Grace Wanjiru',
          'report_id': 14,
          'task': 'Send the December payment summary',
          'read': true,
        },
      ];
    });

    // Set: marking as read waits for it, then fails.
    Completer<void>? holdRead;

    List overrides() => [
      availableAppTabsProvider.overrideWithValue(const [
        AppTab.dailyReports,
        AppTab.students,
      ]),
      dailyReportsProvider.overrideWithValue(
        DailyReportsService((name, [params]) async {
          if (name == 'report_notifications') return rows;
          if (name == 'report_notifications_read') {
            final wait = holdRead;
            if (wait != null) {
              await wait.future;
              throw CloudException('offline');
            }
            marked.add(params?['p_ids']);
            return null;
          }
          if (name == 'report_badge') {
            return {'unread': rows.where((r) => r['read'] != true).length};
          }
          return null;
        }),
      ),
    ];

    Widget host() => Scaffold(
      body: Consumer(
        builder: (context, ref, _) => Align(
          alignment: Alignment.topRight,
          child: TextButton(
            key: const ValueKey('open'),
            onPressed: () => showReportNotifications(context, ref),
            child: const Text('Open'),
          ),
        ),
      ),
    );

    testWidgets('one that couldn’t be marked read goes back alone', (
      tester,
    ) async {
      await pumpIn(tester, host(), overrides: overrides());
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pumpAndSettle();
      expect(find.text('3 new'), findsOne);
      final hold = holdRead = Completer<void>();
      addTearDown(() => holdRead = null);
      await tester.tap(find.byKey(const ValueKey('notification-read-6')));
      await tester.pump();
      expect(find.text('2 new'), findsOne);
      // Another is read while that one is on its way.
      holdRead = null;
      await tester.tap(find.byKey(const ValueKey('notification-read-5')));
      await tester.pump();
      expect(find.text('1 new'), findsOne);
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text('2 new'), findsOne);
      expect(find.byKey(const ValueKey('notification-read-6')), findsOne);
      expect(find.byKey(const ValueKey('notification-read-5')), findsNothing);
    });

    testWidgets('grouped by day, filtered, and read one or all', (
      tester,
    ) async {
      await pumpIn(tester, host(), overrides: overrides());
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pumpAndSettle();
      final centre = find.byKey(const ValueKey('notifications-list'));
      expect(
        find.descendant(of: centre, matching: find.text('Today')),
        findsOne,
      );
      expect(
        find.descendant(of: centre, matching: find.text('Yesterday')),
        findsOne,
      );
      // Further down the list.
      await tester.scrollUntilVisible(
        find.text('Earlier'),
        120,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('notifications-scroll')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(
        find.descendant(of: centre, matching: find.text('Earlier')),
        findsOne,
      );
      expect(find.text('3 new'), findsOne);
      expect(find.text('Your morning summary'), findsOne);
      expect(find.text('2 due today · 1 overdue · 3 unread'), findsOne);

      await tester.ensureVisible(
        find.byKey(const ValueKey('notifications-filter-mentions')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('notifications-filter-mentions')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notification-6')), findsOne);
      expect(find.byKey(const ValueKey('notification-5')), findsNothing);

      await tester.ensureVisible(
        find.byKey(const ValueKey('notifications-filter-tasks')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('notifications-filter-tasks')),
      );
      await tester.pumpAndSettle();
      for (final id in [6, 4, 3, 1]) {
        // The panel's footer leaves less room: the oldest is scrolled to.
        await tester.scrollUntilVisible(
          find.byKey(ValueKey('notification-$id')),
          80,
          scrollable: find
              .descendant(of: centre, matching: find.byType(Scrollable))
              .first,
        );
        expect(find.byKey(ValueKey('notification-$id')), findsOne);
      }
      expect(find.byKey(const ValueKey('notification-2')), findsNothing);

      await tester.ensureVisible(
        find.byKey(const ValueKey('notifications-filter-students')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('notifications-filter-students')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notification-2')), findsOne);

      await tester.ensureVisible(
        find.byKey(const ValueKey('notifications-filter-unread')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('notifications-filter-unread')),
      );
      await tester.pumpAndSettle();
      for (final id in [6, 5, 2]) {
        expect(find.byKey(ValueKey('notification-$id')), findsOne);
      }
      // One read: marked online, gone from Unread, the count goes down.
      await tester.tap(find.byKey(const ValueKey('notification-read-5')));
      await tester.pumpAndSettle();
      expect(marked, [
        [5],
      ]);
      expect(find.byKey(const ValueKey('notification-5')), findsNothing);
      expect(find.text('2 new'), findsOne);

      await tester.tap(find.byKey(const ValueKey('notifications-read-all')));
      await tester.pumpAndSettle();
      expect(marked.last, isNull);
      expect(find.text('You’re all caught up'), findsOne);
      // Nothing left to read: the button stays, but does nothing.
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('notifications-read-all')),
            )
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the settings button goes to Settings', (tester) async {
      AppTab? went;
      await pumpIn(
        tester,
        host(),
        overrides: [
          ...overrides(),
          appActionsProvider.overrideWith(
            (ref) => _Actions(ref, (t) => went = t),
          ),
        ],
      );
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notifications-settings')));
      await tester.pumpAndSettle();
      expect(went, AppTab.settings);
      expect(find.byKey(const ValueKey('notifications-list')), findsNothing);
    });

    for (final (mode, size, ratio, dark, scale) in modes) {
      testWidgets('review screenshot: centre and settings, $mode', (
        tester,
      ) async {
        await pumpIn(
          tester,
          host(),
          overrides: overrides(),
          size: size,
          ratio: ratio,
          dark: dark,
          textScale: scale,
        );
        await tester.tap(find.byKey(const ValueKey('open')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (capture) {
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('../tool/shots/review/$mode-notify-centre.png'),
          );
        }
        final service = NotifyPrefsService(
          (name, [params]) async => {
            'off': ['comment'],
            'push_off': ['overdue'],
            'quiet_from': 22 * 60,
            'quiet_to': 7 * 60,
            'quiet_weekends': true,
            'digest_minute': 8 * 60 + 30,
            'quiet_now': true,
          },
        );
        await tester.pumpWidget(const SizedBox());
        await pumpIn(
          tester,
          const Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: SizedBox(width: 760, child: NotificationsSection()),
                ),
              ),
            ),
          ),
          overrides: [
            notifyPrefsProvider.overrideWithValue(service),
            availableAppTabsProvider.overrideWithValue(const [
              AppTab.dailyReports,
            ]),
          ],
          // Tall enough for the whole panel.
          size: Size(size.width, size.height * 2.2),
          ratio: ratio,
          dark: dark,
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
        if (capture) {
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('../tool/shots/review/$mode-notify-settings.png'),
          );
        }
      });
    }
  });
}

class _Actions extends AppActions {
  _Actions(super.ref, this.onTab);
  final void Function(AppTab) onTab;

  @override
  void selectTab(AppTab tab, {int? weekId}) => onTab(tab);
}
