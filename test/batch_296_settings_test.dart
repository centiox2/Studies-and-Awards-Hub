import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/settings/airtable_section.dart';
import 'package:client_tracker/screens/settings/notifications_section.dart';
import 'package:client_tracker/screens/settings/user_sign_ins.dart';
import 'package:client_tracker/services/account_services.dart';
import 'package:client_tracker/services/airtable_sync_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';

import 'test_helpers.dart';

/// 2.9.6, Settings: Airtable sync health for both trackers, notification
/// preferences, and an account's sign-ins and devices for the admin.
void main() {
  late AppDatabase db;
  setUp(() => db = openWorkspaceTestDatabase());
  // Review screenshots (UI_REVIEW_CAPTURE=1 … --update-goldens).
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
  Future<void> shot(String name) async {
    if (!capture) return;
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../tool/shots/review/desktop-$name.png'),
    );
  }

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
  tearDown(() => db.close());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    List overrides = const [],
  }) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db), ...overrides],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('filled from the app’s own tables: said so', (tester) async {
    final status = AirtableStatus.fromJson({
      'enabled': true,
      'tables': true,
      'source': 'app',
      'last_ok_at': '2026-12-06T08:00:00Z',
      'calls_this_month': 120,
      'limit': 100000,
      'students': {
        'source': 'airtable',
        'last_ok_at': '2026-12-05T08:00:00Z',
        'count': 563,
      },
    });
    await pump(
      tester,
      const AirtableSection(),
      overrides: [airtableStatusProvider.overrideWith((ref) async => status)],
    );
    expect(find.textContaining('filled from the app’s own tables'), findsOne);
    expect(find.text('From the app’s own table'), findsOne);
    expect(find.textContaining('Last good read: '), findsOne);
    await shot('settings-trackers-tables');
  });

  testWidgets('Airtable: Applications and Student tracker side by side, '
      'with what failed', (tester) async {
    final status = AirtableStatus.fromJson({
      'enabled': true,
      'last_ok_at': '2026-12-06T08:00:00Z',
      'last_full_at': '2026-12-06T00:00:00Z',
      'calls_this_month': 120,
      'limit': 1000,
      'students': {
        'last_ok_at': '2026-12-05T08:00:00Z',
        'last_error': 'airtable_token_rejected',
        'last_error_at': '2026-12-06T09:00:00Z',
        'count': 563,
      },
    });
    expect(status.students!.failing, isTrue);
    expect(status.students!.count, 563);
    await pump(
      tester,
      const AirtableSection(),
      overrides: [airtableStatusProvider.overrideWith((ref) async => status)],
    );
    final apps = find.byKey(const ValueKey('airtable-health-applications'));
    final students = find.byKey(const ValueKey('airtable-health-students'));
    expect(find.descendant(of: apps, matching: find.text('Working')), findsOne);
    expect(
      find.descendant(of: students, matching: find.text('Failing')),
      findsOne,
    );
    expect(
      find.descendant(of: students, matching: find.textContaining('563')),
      findsOne,
    );
    // The panel's summary says something is failing.
    expect(find.text('Failing'), findsWidgets);
    await shot('settings-airtable-health');

    // An older online database (or not the admin): no Student tracker row.
    expect(AirtableStatus.fromJson({'enabled': true}).students, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('notifications: switch a kind off for the account, and to-do '
      'reminders off on this device', (tester) async {
    final calls = <String, Map<String, Object?>?>{};
    var off = <String>['reminder'];
    final service = NotifyPrefsService((name, [params]) async {
      calls[name] = params;
      if (name == 'user_notify_settings_set') {
        off = [for (final k in params!['p_off'] as List) '$k'];
      }
      return {'off': off};
    });
    await pump(
      tester,
      const NotificationsSection(),
      overrides: [
        notifyPrefsProvider.overrideWithValue(service),
        availableAppTabsProvider.overrideWithValue(const [
          AppTab.dailyReports,
          AppTab.todo,
        ]),
      ],
    );
    Switch tile(String kind) =>
        tester.widget(find.byKey(ValueKey('notify-$kind')));
    expect(tile('reminder').value, isFalse);
    expect(tile('comment').value, isTrue);
    await shot('settings-notifications');

    await tester.tap(find.byKey(const ValueKey('notify-comment')));
    await tester.pumpAndSettle();
    expect((calls['user_notify_settings_set']!['p_off'] as List).toSet(), {
      'reminder',
      'comment',
    });
    expect(tile('comment').value, isFalse);

    final todo = find.byKey(const ValueKey('notify-todo-reminders'));
    await tester.ensureVisible(todo);
    await tester.tap(todo);
    await tester.pumpAndSettle();
    expect(todoRemindersOn(UiPrefs(db)), isFalse);
    await tester.tap(todo);
    await tester.pumpAndSettle();
    expect(todoRemindersOn(UiPrefs(db)), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an account’s sign-ins and devices, and signing it out '
      'everywhere', (tester) async {
    final calls = <String>[];
    final service = AccountSignInsService((name, [params]) async {
      calls.add('$name ${params?['p_user']}');
      if (name == 'admin_sign_out_user') return 2;
      return {
        'sessions': [
          {
            'device': 'Windows · Office PC',
            'signed_in': '2026-12-06T07:00:00Z',
            'last_seen': '2026-12-06T09:00:00Z',
            'remember': true,
          },
          {'device': 'Android phone', 'signed_in': '2026-12-05T07:00:00Z'},
        ],
        'history': [
          {'at': '2026-12-06T07:00:00Z', 'ok': true, 'device': 'Office PC'},
          {'at': '2026-12-06T06:59:00Z', 'ok': false},
        ],
      };
    });
    const user = AppUser(
      id: 9,
      username: 'tori',
      fullName: 'Tori Wanjiku',
      role: UserRole.adminTeam,
    );
    await pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showUserSignIns(context, user),
          child: const Text('open'),
        ),
      ),
      overrides: [accountSignInsProvider.overrideWithValue(service)],
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(calls, ['admin_user_sessions 9']);
    expect(find.text('Windows · Office PC'), findsOneWidget);
    expect(find.text('Android phone'), findsOneWidget);
    expect(find.text('Wrong password'), findsOneWidget);
    expect(find.byKey(const ValueKey('user-sign-in-1')), findsOneWidget);
    await shot('settings-user-sign-ins');

    await tester.tap(find.byKey(const ValueKey('sign-out-everywhere')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sign-out-everywhere-confirm')));
    await tester.pumpAndSettle();
    expect(calls, contains('admin_sign_out_user 9'));
    expect(find.text('Signed out on 2 devices.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
