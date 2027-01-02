import 'dart:convert';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/auth_repository.dart';
import 'package:client_tracker/screens/settings/background_notify_tile.dart';
import 'package:client_tracker/screens/settings/notifications_section.dart';
import 'package:client_tracker/services/alert_sound.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/desktop_alerts.dart';
import 'package:client_tracker/services/desktop_shell.dart';
import 'package:client_tracker/services/session_secrets.dart';
import 'package:client_tracker/services/uploads.dart';
import 'package:client_tracker/services/windows_notifier.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/app_visibility.dart';
import 'package:client_tracker/state/cloud_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'review_fonts.dart';
import 'test_helpers.dart';

const _ellis = AppUser(
  id: 7,
  username: 'ellis',
  fullName: 'Ellis Wanjiru',
  role: UserRole.admin,
);

class _Person extends CurrentUserNotifier {
  @override
  AppUser? build() => _ellis;
}

class _Front extends AppInFront {
  @override
  bool build() => true;
}

/// The online database: gives keys, or can't be reached.
class _Online extends CloudSyncController {
  static final asked = <String>[];
  static bool offline = false;

  @override
  Future<Object?> callAsUserWhenReady(
    String name, [
    Map<String, Object?>? params,
  ]) async {
    asked.add(name);
    if (offline) throw CloudException('other');
    return name == 'agent_enroll' ? {'key': 'key ${asked.length}'} : null;
  }
}

/// Windows notifications with the app closed: the app's side of the small
/// program (windows/notifier). Its own side is checked on Windows
/// (tool/notifier_check.ps1).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReviewFonts);
  late AppDatabase db;
  late List<MethodCall> calls;
  late List<MethodCall> window;
  late Map<String, Object?> program;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    db = openWorkspaceTestDatabase();
    calls = [];
    window = [];
    program = {'here': true, 'kept': false, 'running': false, 'status': ''};
    _Online.asked.clear();
    _Online.offline = false;
    DesktopShell.enabled = true;
    messenger
      ..setMockMethodCallHandler(DesktopShell.channel, (call) async {
        window.add(call);
        return call.method == 'isHidden' ? true : null;
      })
      ..setMockMethodCallHandler(WindowsNotifier.channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'state':
            return program;
          case 'keep':
            program = {...program, 'kept': true, 'running': true};
            return true;
          case 'start' || 'restart':
            program = {...program, 'running': true};
            return true;
          case 'forget':
            program = {'here': true, 'kept': false, 'running': false};
          case 'said':
            program = {...program, 'last': call.arguments};
        }
        return null;
      });
  });
  tearDown(() {
    DesktopShell.enabled = false;
    messenger
      ..setMockMethodCallHandler(DesktopShell.channel, null)
      ..setMockMethodCallHandler(WindowsNotifier.channel, null);
    db.close();
  });

  ProviderContainer app({
    bool remember = true,
    List<Map<String, Object?>> Function()? notes,
  }) {
    final auth = AuthRepository(db, SessionSecrets());
    auth.saveSignIn(_ellis, 'a password', token: 'token', remember: remember);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        authRepositoryProvider.overrideWithValue(auth),
        accountsEnabledProvider.overrideWithValue(true),
        currentUserProvider.overrideWith(_Person.new),
        cloudSyncProvider.overrideWith(_Online.new),
        appInFrontProvider.overrideWith(_Front.new),
        alertPlayerProvider.overrideWithValue(null),
        notifierAddressProvider.overrideWithValue((
          url: 'https://made-up.example',
          key: 'public',
        )),
        if (notes != null)
          dailyReportsProvider.overrideWithValue(
            DailyReportsService(
              (name, [params]) async =>
                  name == 'report_notifications' ? notes() : null,
            ),
          ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Iterable<String> methods() => calls.map((c) => c.method);
  Future<void> apply(ProviderContainer c, {bool again = false}) async {
    c.read(windowsNotifierProvider);
    await pumpEventQueue();
    await c.read(windowsNotifierProvider.notifier).apply(again: again);
    await pumpEventQueue();
  }

  test('gets its key once, and then closing really closes', () async {
    final c = app();
    final prefs = c.read(uiPrefProvider);
    expect(keepInTrayOn(prefs), isTrue, reason: 'until it has its key');
    await apply(c);
    expect(_Online.asked, ['agent_enroll']);
    final kept = calls.singleWhere((c) => c.method == 'keep').arguments;
    expect(jsonDecode(kept as String), {
      'url': 'https://made-up.example',
      'apikey': 'public',
      'key': 'key 1',
      'sound': 'system',
      'todos': true,
    });
    expect(backgroundNotifyReady(prefs), isTrue);
    expect(keepInTrayOn(prefs), isFalse);
    expect(startWithWindowsOn(prefs), isTrue);
    await DesktopShell.configure(prefs, release: true);
    expect(window.last.arguments, {
      'keepInTray': false,
      'startWithWindows': true,
      'startNotifier': true,
    });

    // The tray as well, if somebody wants it: then S&A Hub itself starts.
    prefs.set(keepInTrayPref, 'on');
    await DesktopShell.configure(prefs, release: true);
    expect(window.last.arguments, {
      'keepInTray': true,
      'startWithWindows': true,
      'startNotifier': false,
    });
  });

  test('a new key only for another sign-in or sound; started if it isn’t '
      'running', () async {
    final c = app();
    await apply(c);
    await apply(c);
    expect(_Online.asked, hasLength(1));
    program = {...program, 'running': false};
    await apply(c);
    expect(_Online.asked, hasLength(1));
    expect(methods(), contains('start'));
    c.read(uiPrefProvider).set(alertSoundPref, 'bell');
    await apply(c);
    expect(_Online.asked, hasLength(2));
    expect(jsonDecode(calls.last.arguments as String)['sound'], 'bell');
    // To-do reminders off on this computer: with the app closed too.
    c.read(uiPrefProvider).set(todoRemindersPref, 'off');
    await apply(c);
    expect(_Online.asked, hasLength(3));
    expect(jsonDecode(calls.last.arguments as String)['todos'], isFalse);
    await apply(c);
    expect(_Online.asked, hasLength(3));
    await apply(c, again: true);
    expect(_Online.asked, hasLength(4));
    // What is kept to tell them apart isn't the sign-in itself.
    expect(
      c.read(uiPrefProvider).get('notify.background.for'),
      isNot(contains('token')),
    );
  });

  test('not for someone who isn’t kept signed in', () async {
    final c = app(remember: false);
    await apply(c);
    expect(_Online.asked, isEmpty);
    expect(methods(), isNot(contains('keep')));
    expect(methods(), contains('forget'));
    expect(keepInTrayOn(c.read(uiPrefProvider)), isTrue);
  });

  test('offline, or a copy without it: the tray, as before', () async {
    _Online.offline = true;
    final c = app();
    await apply(c);
    expect(methods(), isNot(contains('keep')));
    expect(keepInTrayOn(c.read(uiPrefProvider)), isTrue);
    _Online.offline = false;
    program = {'here': false};
    await apply(c);
    expect(methods(), isNot(contains('keep')));
    expect(keepInTrayOn(c.read(uiPrefProvider)), isTrue);
  });

  test('switched off: its key is gone, here and online', () async {
    final c = app();
    await apply(c);
    c.read(uiPrefProvider).set(backgroundNotifyPref, 'off');
    await apply(c);
    expect(_Online.asked.last, 'agent_remove');
    expect(program['kept'], isFalse);
    expect(keepInTrayOn(c.read(uiPrefProvider)), isTrue);
    // And with all Windows notifications off.
    c.read(uiPrefProvider)
      ..remove(backgroundNotifyPref)
      ..set(desktopAlertsPref, 'off');
    expect(backgroundNotifyOn(c.read(uiPrefProvider)), isFalse);
  });

  test('what it showed with the app closed isn’t said again, and it is told '
      'what the app said', () async {
    var notes = <Map<String, Object?>>[];
    Map<String, Object?> note(int id) => {
      'id': id,
      'kind': 'assigned',
      'created_at': '2026-12-07T08:00:00Z',
      'actor_name': 'Jem',
      'task': 'Visa file $id',
    };
    final c = app(notes: () => notes);
    await apply(c);
    Future<void> look() async {
      await c.read(desktopAlertsProvider.notifier).checkReports();
      await pumpEventQueue();
    }

    notes = [note(3)];
    await look();
    expect(program['last'], 3);
    // 4 and 5 came while the app was closed; 6 since.
    program = {...program, 'last': 5};
    notes = [note(6), note(5), note(4), note(3)];
    await look();
    expect(c.read(appAlertProvider)?.items.map((n) => n.id), [6]);
    expect(program['last'], 6);
  });

  test('closing waits, out of sight, for what is being sent', () async {
    expect(await DesktopShell.finishSending(), isTrue);
    expect(window, isEmpty);
    addTearDown(() => DesktopShell.sending = null);
    DesktopShell.sending = () => Uploads.busy;
    final upload = Uploads.track(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    expect(await DesktopShell.finishSending(), isTrue);
    expect(Uploads.busy, isFalse);
    expect(window.map((c) => c.method), ['hide', 'isHidden']);
    await upload;
    // Never longer than it may.
    DesktopShell.sending = () => true;
    expect(await DesktopShell.finishSending(longest: Duration.zero), isTrue);
  });

  testWidgets('Settings says how it is, and starts it again', (tester) async {
    tester.view.physicalSize = const Size(900, 260);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = app();
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          key: ValueKey(brightness),
          container: c,
          child: MaterialApp(
            theme: buildAppTheme(brightness),
            home: const Scaffold(
              body: Padding(
                padding: EdgeInsets.all(20),
                child: BackgroundNotifyTile(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (reviewCapture) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            '../tool/shots/review/notifier-tile-${brightness.name}.png',
          ),
        );
      }
    }
    Finder state() => find.byKey(const ValueKey('notify-background-state'));
    expect(
      find.descendant(of: state(), matching: find.textContaining('Ready')),
      findsOneWidget,
    );
    program = {...program, 'running': false};
    await tester.tap(find.byKey(const ValueKey('notify-background-restart')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(methods(), contains('restart'));
    await tester.tap(find.byKey(const ValueKey('notify-background')));
    await tester.pumpAndSettle();
    expect(state(), findsNothing);
    expect(program['kept'], isFalse);
    expect(tester.takeException(), isNull);
  });
}
