// What everyone meets first: the sign-in page on each screen, and the
// drawings that float behind it.
import 'dart:ui' as ui;

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/design/logo_shapes.dart';
import 'package:client_tracker/widgets/drifting_drawings.dart';
import 'package:client_tracker/screens/auth/front_door.dart';
import 'package:client_tracker/screens/auth/login_screen.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/office_drawings.dart' show softBeside;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;
import 'test_helpers.dart';

const _tenth = Duration(milliseconds: 100);

void main() {
  setUpAll(loadShotFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => DriftingDrawings.moves = false);

  Future<void> pump(
    WidgetTester tester, {
    Widget home = const LoginScreen(),
    Size size = const Size(375, 812),
    double text = 1,
    double ratio = 1,
    Brightness brightness = Brightness.light,
    bool still = false,
  }) async {
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness, touch: size.width / ratio < 800),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
  }

  testWidgets('a phone: the form is at the bottom, navy to the top', (
    tester,
  ) async {
    await pump(tester);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final button = tester.getRect(find.byKey(const ValueKey('login-submit')));
    expect(button.bottom, greaterThan(640));
    expect(button.bottom, lessThan(812));
    // No keyboard over it before anyone has looked.
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('a small phone with its keyboard open scrolls', (tester) async {
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await pump(tester, size: const Size(320, 568), text: 1.3);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('login-submit')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the drawings move, and stand still when asked to', (
    tester,
  ) async {
    DriftingDrawings.moves = true;
    const door = FrontDoor(child: SizedBox(height: 200));
    Future<void> ready() async {
      // (The picture of them is made outside the test's own time.)
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump(const Duration(seconds: 1));
      }
    }

    await pump(tester, home: door);
    await ready();
    expect(tester.hasRunningAnimations, isTrue);
    // Another app is used: nothing is drawn for nobody.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    // Nobody is there for a minute: they come to rest, till one comes back.
    for (var i = 0; i < 640; i++) {
      await tester.pump(_tenth);
    }
    expect(tester.hasRunningAnimations, isFalse);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(5, 5));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(const Offset(20, 20));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(const SizedBox());

    await pump(tester, home: door, still: true);
    await ready();
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on a page that stays open they come to rest, and set off '
      'again when pointed at', (tester) async {
    DriftingDrawings.moves = true;
    await pump(
      tester,
      home: const Center(
        child: DriftingDrawings.panel(
          Color(0xFF001844),
          line: Color(0x12FFFFFF),
          gold: Color(0x38F5B301),
          child: SizedBox(width: 300, height: 120),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.hasRunningAnimations, isTrue);
    // (Each tick counts for a tenth of a second at most.)
    Future<void> wait(Duration time) async {
      for (var t = Duration.zero; t < time; t += _tenth) {
        await tester.pump(_tenth);
      }
    }

    await wait(DriftingDrawings.restsAfter + const Duration(seconds: 4));
    expect(tester.hasRunningAnimations, isFalse);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(DriftingDrawings)));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await wait(DriftingDrawings.restsAfter + const Duration(seconds: 4));
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.takeException(), isNull);
  });

  test('a panel’s drawings are fainter behind its words', () {
    expect(softBeside(0, 800), closeTo(.3, .001));
    expect(softBeside(790, 800), 1);
    expect(softBeside(400, 800), inInclusiveRange(.4, .9));
  });

  testWidgets('can be left before the drawings are there', (tester) async {
    DriftingDrawings.moves = true;
    await pump(tester, home: const FrontDoor(child: SizedBox(height: 200)));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  test('a drawing starts in its place and never goes far', () {
    for (final kind in ['jet', 'star', 'cap']) {
      final (off, turn, strong) = drawingSway(kind, 42, 0);
      expect((off, turn, strong), (Offset.zero, 0.0, 1.0));
      for (var t = 0.0; t < 60; t += .7) {
        final (off, turn, strong) = drawingSway(kind, 42, t);
        expect(off.dx.abs(), lessThanOrEqualTo(12));
        expect(off.dy.abs(), lessThanOrEqualTo(12));
        expect(turn.abs(), lessThan(.4));
        expect(strong, greaterThanOrEqualTo(.9));
      }
    }
  });

  testWidgets('the logo’s line follows its bends', (tester) async {
    await tester.runAsync(() async {
      Future<bool Function(double x, double y)> drawn(double to) async {
        final recorder = ui.PictureRecorder();
        paintLogoLine(Canvas(recorder), const Color(0xFFFFFFFF), to: to);
        final picture = recorder.endRecording();
        final image = await picture.toImage(
          logoWidth.round(),
          logoHeight.round(),
        );
        final bytes = (await image.toByteData())!;
        image.dispose();
        picture.dispose();
        return (x, y) =>
            bytes.getUint8(
              (y.round() * logoWidth.round() + x.round()) * 4 + 3,
            ) >
            128;
      }

      final none = await drawn(0);
      expect(none(14, 124), isFalse);
      // Part of the way up the slope: cut across it, not straight down. Of
      // two places on one upright, the lower one is there and the upper
      // one isn't yet.
      var slanted = false;
      for (var to = .55; to < .75; to += .01) {
        final at = await drawn(to);
        expect(at(68, 172), isTrue);
        expect(at(200, 32), isFalse);
        slanted |= at(142, 122) && !at(142, 96);
      }
      expect(slanted, isTrue);
      final all = await drawn(1);
      for (final (x, y) in [(14, 124), (68, 172), (142, 108), (208, 30)]) {
        expect(all(x.toDouble(), y.toDouble()), isTrue);
      }
    });
  });

  // UI_REVIEW_CAPTURE=1: pictures of it on each screen.
  for (final (mode, size, text, ratio, brightness) in [
    ...shotModes,
    ('phone-dark', const Size(412, 915), 1.0, 1.0, Brightness.dark),
    ('phone-large', const Size(375, 812), 1.6, 1.0, Brightness.light),
  ]) {
    testWidgets('fits and pictures $mode', (tester) async {
      DriftingDrawings.moves = true;
      await pump(
        tester,
        size: size,
        text: text,
        ratio: ratio,
        brightness: brightness,
      );
      Future<void> shot(String name) async {
        expect(tester.takeException(), isNull);
        if (!captureShots) return;
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-sign-in$name.png'),
        );
      }

      await tester.pump(const Duration(milliseconds: 1500));
      await shot('');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await shot('-later');
      await tester.pumpWidget(const SizedBox());
      // (What it asked the internet gives up.)
      await tester.pump(const Duration(seconds: 20));
    });
  }
}
