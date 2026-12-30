import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/daily_reports/notifications_sheet.dart';
import 'package:client_tracker/screens/settings/notifications_section.dart';
import 'package:client_tracker/services/account_services.dart';
import 'package:client_tracker/services/alert_check.dart';
import 'package:client_tracker/services/alert_sound.dart';
import 'package:client_tracker/services/app_links.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/desktop_shell.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:client_tracker/widgets/app_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'review_fonts.dart';
import 'test_helpers.dart';

class _Person extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 7,
    username: 'ellis',
    fullName: 'Ellis Wanjiru',
    role: UserRole.admin,
  );
}

/// The list under the bell, and Settings › Notifications: the sound, the
/// preview and the test.
void main() {
  late AppDatabase db;
  late List<Map<String, Object?>> notes;
  late List<(String, Map<String, Object?>?)> calls;
  late List<AlertSound> played;
  Object? broken;
  setUpAll(loadReviewFonts);
  setUp(() {
    db = openWorkspaceTestDatabase();
    calls = [];
    played = [];
    broken = null;
    final now = DateTime.now();
    Map<String, Object?> note(
      int id,
      String kind,
      Duration ago, {
      String actor = 'Jem',
      int? report,
      String task = '',
      String body = '',
      bool read = false,
      String? title,
      String? link,
    }) => {
      'id': id,
      'kind': kind,
      'created_at': now.subtract(ago).toUtc().toIso8601String(),
      'actor_name': actor,
      'report_id': report,
      'task': task,
      'body': body,
      'read': read,
      'title': ?title,
      'link': ?link,
    };
    notes = [
      note(
        9,
        'grid_comment_new',
        const Duration(seconds: 20),
        title: 'Tori mentioned you in Suppliers',
        body: '“Desk order”: could you check the price?',
        link: 'sahub://table/12/recAAAAAAAAAAAAAA',
      ),
      note(
        8,
        'comment',
        const Duration(seconds: 40),
        report: 51,
        task: 'Call the visa office',
        body: 'They close at four',
      ),
      note(
        7,
        'mention',
        const Duration(seconds: 50),
        actor: 'Devon',
        report: 51,
        task: 'Call the visa office',
        body: 'Details: @ellis have the file ready',
      ),
      note(
        6,
        'assigned',
        const Duration(seconds: 55),
        report: 51,
        task: 'Call the visa office',
        read: true,
      ),
      note(
        5,
        'returned',
        const Duration(days: 4),
        actor: 'Devon',
        report: 40,
        task: 'Audit January files',
        body: 'Two are missing',
      ),
    ];
  });
  tearDown(() => db.close());

  List overrides({Future<void>? slowRead}) => [
    databaseProvider.overrideWithValue(db),
    accountsEnabledProvider.overrideWithValue(true),
    currentUserProvider.overrideWith(_Person.new),
    availableAppTabsProvider.overrideWithValue(const [
      AppTab.dailyReports,
      AppTab.todo,
      AppTab.settings,
    ]),
    alertPlayerProvider.overrideWithValue((
      sound, {
      volume = 1,
      anyway = false,
    }) async {
      played.add(sound);
      return true;
    }),
    notifyPrefsProvider.overrideWithValue(
      NotifyPrefsService(
        (name, [params]) async => {
          'digest_minute': 480,
          'quiet_from': 1320,
          'quiet_to': 420,
        },
      ),
    ),
    dailyReportsProvider.overrideWithValue(
      DailyReportsService((name, [params]) async {
        calls.add((name, params));
        if (broken != null) throw broken!;
        if (name == 'report_notifications_read') await slowRead;
        return name == 'report_notifications' ? [...notes] : null;
      }),
    ),
  ];

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    double ratio = 1,
    double text = 1,
    bool dark = false,
    Widget? child,
    Future<void>? slowRead,
  }) async {
    tester.view.physicalSize = size * ratio;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: overrides(slowRead: slowRead).cast(),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(dark ? Brightness.dark : Brightness.light),
          builder: (context, page) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: AppToastMessenger(child: page!),
          ),
          home: Scaffold(
            body:
                child ??
                Consumer(
                  builder: (context, ref, _) => Align(
                    alignment: Alignment.topRight,
                    child: TextButton(
                      onPressed: () => showReportNotifications(context, ref),
                      child: const Text('bell'),
                    ),
                  ),
                ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (child == null) {
      await tester.tap(find.text('bell'));
      await tester.pumpAndSettle();
    }
    return container;
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  testWidgets('one task’s together, by day; a kind it does not know as the '
      'server wrote it', (tester) async {
    await pump(tester);
    expect(find.text('Tori mentioned you in Suppliers'), findsOneWidget);
    expect(key('notifications-filter-tables'), findsOneWidget);
    expect(key('notification-8'), findsOneWidget);
    expect(key('notification-7'), findsNothing);
    expect(find.text('2 more about this (1 unread)'), findsOneWidget);
    await tester.tap(key('notifications-more-8'));
    await tester.pumpAndSettle();
    expect(key('notification-7'), findsOneWidget);
    expect(key('notification-6'), findsOneWidget);
    expect(find.text('Show less'), findsOneWidget);

    await tester.ensureVisible(key('notifications-filter-tables'));
    await tester.pumpAndSettle();
    await tester.tap(key('notifications-filter-tables'));
    await tester.pumpAndSettle();
    expect(key('notification-9'), findsOneWidget);
    expect(key('notification-8'), findsNothing);
    await tester.ensureVisible(key('notifications-filter-mentions'));
    await tester.pumpAndSettle();
    await tester.tap(key('notifications-filter-mentions'));
    await tester.pumpAndSettle();
    expect(key('notification-7'), findsOneWidget);
  });

  testWidgets('opening one closes the list at once and reads the others '
      'about it, however slow the internet', (tester) async {
    await pump(tester, slowRead: Future.delayed(const Duration(minutes: 1)));
    await tester.tap(key('notification-8'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(key('notifications-list'), findsNothing);
    final read = calls.where((c) => c.$1 == 'report_notifications_read');
    expect(read.single.$2.toString(), contains('8, 7'));
    await tester.pump(const Duration(minutes: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('remind me later, and undone', (tester) async {
    await pump(tester);
    await tester.tap(key('notification-menu-9'));
    await tester.pumpAndSettle();
    final all = [...notes];
    notes = notes.where((n) => n['id'] != 9).toList();
    await tester.tap(key('notification-later-0'));
    await tester.pumpAndSettle();
    expect(key('notification-9'), findsNothing);
    var sent = calls.lastWhere((c) => c.$1 == 'report_notification_later');
    expect(sent.$2!['p_id'], 9);
    expect(sent.$2!['p_at'], isNotNull);
    expect(key('notification-later-said'), findsOneWidget);
    notes = all;
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    sent = calls.lastWhere((c) => c.$1 == 'report_notification_later');
    expect(sent.$2!['p_at'], isNull);
    expect(key('notification-9'), findsOneWidget);
  });

  testWidgets('offline: says so, and can be tried again', (tester) async {
    broken = Exception('offline');
    await pump(tester);
    expect(key('notifications-retry'), findsOneWidget);
    broken = null;
    await tester.tap(key('notifications-retry'));
    await tester.pumpAndSettle();
    expect(key('notification-9'), findsOneWidget);
  });

  test('when to be reminded: Monday only when it is not tomorrow', () {
    expect(remindTimes(DateTime(2026, 12, 13, 15)), hasLength(2)); // Sunday
    final fri = remindTimes(DateTime(2026, 12, 11, 15));
    expect(fri.last.$2, DateTime(2026, 12, 14, 8));
    final mon = remindTimes(DateTime(2026, 12, 14, 7));
    expect(mon.last.$2, DateTime(2026, 12, 21, 8));
  });

  test('links to tables, records and notifications; nothing else', () {
    const rec = 'recAAAAAAAAAAAAAA';
    for (final url in [
      'sahub://table/12',
      'sahub://table/12/$rec',
      'sahub://notification/5',
      'sahub://notifications',
    ]) {
      expect(AppLink.parse(url)?.url, url);
    }
    for (final url in [
      'sahub://table/0',
      'sahub://table/x',
      'sahub://table/12/rec1',
      'sahub://table/12/$rec/more',
      'sahub://notification/-1',
      'https://table/12',
    ]) {
      expect(AppLink.parse(url), isNull, reason: url);
    }
  });

  const settings = SingleChildScrollView(
    padding: EdgeInsets.all(16),
    child: NotificationsSection(),
  );

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await tester.pumpAndSettle();
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  testWidgets('Settings: choose a sound and hear it; off; softly in front', (
    tester,
  ) async {
    await pump(tester, child: settings);
    final prefs = UiPrefs(db);
    await tap(tester, 'notify-sound-bell');
    expect(alertSoundOf(prefs), AlertSound.bell);
    expect(played, [AlertSound.bell]);
    await tap(tester, 'notify-sound-preview');
    expect(played, [AlertSound.bell, AlertSound.bell]);
    await tap(tester, 'notify-sound-front');
    expect(alertSoundInFront(prefs), isFalse);
    await tap(tester, 'notify-sound-off');
    expect(played, hasLength(2));
    expect(
      tester.widget<OutlinedButton>(key('notify-sound-preview')).onPressed,
      isNull,
    );
    await tap(tester, 'notify-sound-chime');
    expect(alertSoundOf(prefs), AlertSound.chime);
    await tap(tester, 'notify-sound-system');
    expect(prefs.get(alertSoundPref), isNull);
    expect(alertSoundOf(prefs), AlertSound.system);
  });

  testWidgets('Send a test on Windows says what is in the way', (tester) async {
    DesktopShell.enabled = true;
    addTearDown(() => DesktopShell.enabled = false);
    String held = 'app_off';
    var opened = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      DesktopShell.channel,
      (call) async {
        if (call.method == 'whatHoldsNotifications') return held;
        if (call.method == 'openNotificationSettings') opened++;
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        DesktopShell.channel,
        null,
      ),
    );
    await pump(tester, child: settings);
    await tap(tester, 'notify-test');
    expect(
      find.text('Windows has notifications from S&A Hub switched off.'),
      findsOneWidget,
    );
    expect(played, isEmpty);
    await tap(tester, 'notify-fix-windows');
    expect(opened, 1);
    held = '';
    await tap(tester, 'notify-test');
    expect(
      find.text('Windows has notifications from S&A Hub switched off.'),
      findsNothing,
    );
    expect(played, [AlertSound.system]);
  });

  for (final (mode, size, ratio, text, dark) in [
    ('phone', const Size(375, 812), 2.0, 1.0, false),
    ('phone-dark', const Size(375, 812), 2.0, 1.0, true),
    ('tablet', const Size(720, 1152), 1.0, 1.15, false),
    ('desktop', const Size(1440, 900), 1.0, 1.0, false),
    ('desktop-dark', const Size(1440, 900), 1.0, 1.0, true),
    ('hires', const Size(1500, 1000), 2.0, 1.0, false),
  ]) {
    testWidgets('pictures at $mode', skip: !reviewCapture, (tester) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/notify-$mode-$name.png'),
      );
      await pump(tester, size: size, ratio: ratio, text: text, dark: dark);
      await tap(tester, 'notifications-more-8');
      await shot('list');
      await tap(tester, 'notification-menu-9');
      await shot('menu');
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      final c = await pump(
        tester,
        size: size,
        ratio: ratio,
        text: text,
        dark: dark,
        child: settings,
      );
      expect(c.read(alertCheckProvider), isNotNull);
      await tap(tester, 'notify-test');
      await tester.ensureVisible(key('notify-sound-front'));
      await tester.pumpAndSettle();
      await shot('settings');
      expect(tester.takeException(), isNull);
    });
  }
}
