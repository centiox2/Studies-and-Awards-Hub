import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/screens/settings/help_section.dart';
import 'package:client_tracker/screens/settings/tour_dialog.dart';
import 'package:client_tracker/services/desktop_alerts.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/update_check.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/app_visibility.dart';
import 'package:client_tracker/state/cloud_sync.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:client_tracker/widgets/attention_line.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

/// The app isn't in front, so Windows says what's new.
class _Behind extends AppInFront {
  @override
  bool build() => false;
}

class _Person extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 7,
    username: 'ellis',
    fullName: 'Ellis Wanjiru',
    role: UserRole.admin,
  );
}

class _Offline extends CloudSyncController {
  @override
  CloudSyncState build() =>
      const CloudSyncState(phase: SyncPhase.offline, pending: 2);
}

/// 3.0: a new version, offline and health in one line; How-tos; the tour;
/// Windows notifications.
void main() {
  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = openWorkspaceTestDatabase();
  });
  tearDown(() => db.close());

  test('versions are read from release names and compared', () {
    expect(versionIn('S&A Hub for Windows 3.0.1 (abc1234)'), '3.0.1');
    expect(versionIn('S&A Hub for Android'), isNull);
    expect(isNewer('3.0.1', '3.0.0'), isTrue);
    expect(isNewer('3.0.0', '2.9.7'), isTrue);
    expect(isNewer('2.10.0', '2.9.7'), isTrue);
    expect(isNewer('2.9.7', '2.9.7'), isFalse);
    expect(isNewer('2.9.6', '3.0.0'), isFalse);
  });

  test(
    'a newer release is offered with its download; Later hides it',
    () async {
      UpdateCheckNotifier.enabled = true;
      addTearDown(() => UpdateCheckNotifier.enabled = false);
      final asked = <String>[];
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          releaseReaderProvider.overrideWithValue((tag) async {
            asked.add(tag);
            return {'name': 'S&A Hub for Android 99.0.0 (abc1234)'};
          }),
        ],
      );
      addTearDown(container.dispose);
      container.read(updateCheckProvider);
      await container.read(updateCheckProvider.notifier).check();
      final update = container.read(updateCheckProvider);
      // Tests run as Android.
      expect(asked, contains('android-latest'));
      expect(update.phase, UpdatePhase.available);
      expect(update.version, '99.0.0');
      expect(
        update.download.toString(),
        'https://github.com/centiox2/Studies-and-Awards-Hub/releases/download/'
        'android-latest/SAHub.apk',
      );
      bool offered() => container.read(updateCheckProvider).offered;
      expect(offered(), isTrue);
      container.read(updateCheckProvider.notifier).later();
      expect(offered(), isFalse);
      await container.read(updateCheckProvider.notifier).check();
      expect(offered(), isFalse, reason: 'not again');
    },
  );

  testWidgets('offline: one line says changes are kept; nothing when well', (
    tester,
  ) async {
    Future<void> pump(List overrides) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db), ...overrides],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const Scaffold(body: AttentionLine()),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump([]);
    expect(find.byKey(const ValueKey('attention-offline')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await pump([cloudSyncProvider.overrideWith(_Offline.new)]);
    expect(find.byKey(const ValueKey('attention-offline')), findsOneWidget);
    expect(
      find.textContaining('2 changes are saved here and will sync'),
      findsOneWidget,
    );
  });

  testWidgets('How-tos: the pages this person can open', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          availableAppTabsProvider.overrideWithValue([
            AppTab.home,
            AppTab.todo,
          ]),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(
            body: SingleChildScrollView(child: HowTosSection()),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('help-home')), findsOneWidget);
    expect(find.byKey(const ValueKey('help-revenue')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-todo')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Press T on any page'), findsOneWidget);
    // Every page has a how-to.
    for (final tab in AppTab.values) {
      expect(pageHowTos[tab], isNotEmpty, reason: tab.name);
    }
  });

  testWidgets('the 3.0 tour: next, back, and everything that changed', (
    tester,
  ) async {
    bool? all;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => all = await showTour(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(tour30.first.title), findsOneWidget);
    for (var i = 1; i < tour30.length; i++) {
      await tester.tap(find.byKey(const ValueKey('tour-next')));
      await tester.pumpAndSettle();
      expect(find.text(tour30[i].title), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('tour-back')));
    await tester.pumpAndSettle();
    expect(find.text(tour30[tour30.length - 2].title), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tour-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tour-all')));
    await tester.pumpAndSettle();
    expect(all, isTrue);
  });

  group('Windows notifications', () {
    late List<(String, String)> shown;
    late List<Map<String, Object?>> notes;
    late ProviderContainer container;

    setUp(() {
      shown = [];
      notes = [];
      DesktopAlerts.enabled = true;
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          accountsEnabledProvider.overrideWithValue(true),
          currentUserProvider.overrideWith(_Person.new),
          appInFrontProvider.overrideWith(_Behind.new),
          desktopToasterProvider.overrideWith(
            (ref) async =>
                (id, title, body, {link, sound = true}) async =>
                    shown.add((title, body)),
          ),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [params]) async {
              if (name == 'report_notifications') return notes;
              if (name == 'report_badge') return {'unread': notes.length};
              return null;
            }),
          ),
        ],
      );
    });
    tearDown(() {
      DesktopAlerts.enabled = false;
      container.dispose();
    });

    Map<String, Object?> note(int id, String kind) => {
      'id': id,
      'kind': kind,
      'created_at': '2026-12-07T08:00:00Z',
      'actor_name': 'Grace',
      'task': 'Audit January files',
      'body': '',
    };

    test('a task given or returned shows; old ones never pop up', () async {
      notes = [note(1, 'assigned')];
      final alerts = container.read(desktopAlertsProvider.notifier);
      // The first look only notes where things are.
      await alerts.checkReports();
      expect(shown, isEmpty);
      notes = [note(3, 'returned'), note(2, 'approved'), ...notes];
      await alerts.checkReports();
      expect(shown, [
        ('Tasks: Grace returned your task', 'Audit January files'),
      ]);
      // Already shown: not again.
      await alerts.checkReports();
      expect(shown, hasLength(1));
    });

    test('switched off on this computer: nothing shows', () async {
      container.read(uiPrefProvider).set(desktopAlertsPref, 'off');
      notes = [note(1, 'assigned')];
      final alerts = container.read(desktopAlertsProvider.notifier);
      await alerts.checkReports();
      notes = [note(2, 'assigned'), ...notes];
      await alerts.checkReports();
      expect(shown, isEmpty);
    });

    test('my overdue offer letters, once a day', () async {
      final today = DateTime.now();
      DesktopAlerts.clock = () =>
          DateTime(today.year, today.month, today.day, 9);
      addTearDown(() => DesktopAlerts.clock = DateTime.now);
      final ago = DateFormat('MMMM d, y')
          .format(DateTime.now().subtract(const Duration(days: 40)));
      ApplicationRepository(db).importCsv(
        'Student name,RTO name,Country,Doc submit date,App submitted date,'
        'Offer letter received date,COE issue date,Status,Assignee,To do list\n'
        'Alice Late,ECU,Australia,,"$ago",,,Awaiting offer letter,Ellis,\n'
        'Ben Late,ECU,Australia,,"$ago",,,Awaiting offer letter,Ellis K,\n'
        'Cara Late,ECU,Australia,,"$ago",,,Awaiting offer letter,Devon,\n',
      );
      final alerts = container.read(desktopAlertsProvider.notifier);
      await alerts.checkOffers();
      await alerts.checkOffers();
      expect(shown, [
        (
          'Applications: 2 offer letters are overdue',
          'Waiting more than ${ApplicationRepository.offerReminderDays} days. '
              'Open Applications › My overdue offers.',
        ),
      ]);
    });
  });
}
