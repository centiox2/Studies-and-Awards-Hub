// Settings › Your account › Ask who it is: what covers the app, and when.
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/models/app_user.dart';
import 'package:client_tracker/screens/auth/lock_screen.dart';
import 'package:client_tracker/services/device_unlock.dart';
import 'package:client_tracker/state/app_lock.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'review_fonts.dart';

class _Device extends DeviceUnlock {
  UnlockAnswer answer = UnlockAnswer.yes;
  int asked = 0;

  @override
  bool get here => true;

  @override
  Future<bool> available() async => true;

  @override
  Future<UnlockAnswer> ask(String title) async {
    asked++;
    return answer;
  }
}

class _Me extends CurrentUserNotifier {
  _Me(this.user);
  final AppUser? user;
  @override
  AppUser? build() => user;
  void become(AppUser? u) => state = u;
}

const _ellis = AppUser(
  id: 7,
  username: 'ellis',
  fullName: 'Ellis Otieno',
  role: UserRole.team,
);

Finder key(String k) => find.byKey(ValueKey(k));

void main() {
  setUpAll(loadReviewFonts);

  late _Device device;
  late DateTime clock;

  setUp(() {
    device = _Device();
    clock = DateTime(2026, 12, 30, 9);
    AppLock.now = () => clock;
  });
  tearDown(() => AppLock.now = DateTime.now);

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    AppUser? user = _ellis,
    bool on = true,
    bool dark = false,
  }) async {
    final db = openInMemoryDatabase();
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        deviceUnlockProvider.overrideWithValue(device),
        currentUserProvider.overrideWith(() => _Me(user)),
      ],
    );
    addTearDown(container.dispose);
    if (on) container.read(uiPrefProvider).set('app_lock.7', '1');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(dark ? Brightness.dark : Brightness.light),
          builder: (context, child) => AppLockCover(child: child!),
          home: const Scaffold(
            body: Column(children: [Text('Figures of today'), AppLockSwitch()]),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return container;
  }

  Future<void> away(WidgetTester tester, Duration time) async {
    final binding = tester.binding;
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      binding.handleAppLifecycleStateChanged(s);
    }
    clock = clock.add(time);
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    await tester.pump();
  }

  testWidgets('kept signed in: asked when it opens, then it’s open', (
    tester,
  ) async {
    device.answer = UnlockAnswer.no;
    await pump(tester);
    expect(key('app-lock'), findsOneWidget);
    expect(find.text('Figures of today'), findsNothing);
    expect(device.asked, 1);
    // Closed: it waits for the button.
    await tester.pump(const Duration(seconds: 2));
    expect(device.asked, 1);
    device.answer = UnlockAnswer.yes;
    await tester.tap(key('app-lock-open'));
    await tester.pumpAndSettle();
    expect(key('app-lock'), findsNothing);
    expect(find.text('Figures of today'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('off, or nobody signed in: never', (tester) async {
    await pump(tester, on: false);
    expect(key('app-lock'), findsNothing);
    await away(tester, const Duration(hours: 9));
    expect(key('app-lock'), findsNothing);
  });

  testWidgets('just signed in with a password: not asked at once', (
    tester,
  ) async {
    final c = await pump(tester, user: null);
    (c.read(currentUserProvider.notifier) as _Me).become(_ellis);
    await tester.pumpAndSettle();
    expect(c.read(appLockProvider), const AppLockState(on: true));
    expect(key('app-lock'), findsNothing);
  });

  testWidgets('away for a moment is fine; five minutes is asked again', (
    tester,
  ) async {
    final c = await pump(tester);
    await tester.pumpAndSettle();
    device.answer = UnlockAnswer.no;
    await away(tester, const Duration(minutes: 4));
    expect(c.read(appLockProvider).locked, isFalse);
    await away(tester, const Duration(minutes: 5));
    expect(key('app-lock'), findsOneWidget);
  });

  testWidgets('a clock turned back doesn’t let anyone in', (tester) async {
    final c = await pump(tester);
    await tester.pumpAndSettle();
    device.answer = UnlockAnswer.no;
    await away(tester, const Duration(hours: -2));
    expect(c.read(appLockProvider).locked, isTrue);
  });

  testWidgets('the switch asks before it turns on or off', (tester) async {
    final c = await pump(tester, on: false);
    device.answer = UnlockAnswer.no;
    await tester.tap(key('app-lock-switch'));
    await tester.pumpAndSettle();
    expect(c.read(appLockProvider).on, isFalse);
    device.answer = UnlockAnswer.cannot;
    await tester.tap(key('app-lock-switch'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Windows Hello'), findsOneWidget);
    device.answer = UnlockAnswer.yes;
    await tester.tap(key('app-lock-switch'));
    await tester.pumpAndSettle();
    expect(c.read(appLockProvider).on, isTrue);
    expect(c.read(uiPrefProvider).get('app_lock.7'), '1');
  });

  for (final dark in [false, true]) {
    testWidgets('how it looks${dark ? ' in dark' : ''}', (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      device.answer = UnlockAnswer.no;
      await pump(tester, dark: dark);
      expect(tester.takeException(), isNull);
      if (!reviewCapture) return;
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          '../tool/shots/review/lock${dark ? '-dark' : ''}.png',
        ),
      );
    });
  }
}
