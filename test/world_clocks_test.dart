// The time around the world on Home: the summer-time rules, whether to ring,
// and the strip that moves on only while it's looked at.
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/home/home_clocks.dart';
import 'package:client_tracker/screens/home/home_data.dart';
import 'package:client_tracker/services/world_clocks.dart';
import 'package:client_tracker/widgets/app_used.dart';
import 'package:client_tracker/widgets/kept_pages.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Clock extends HomeClock {
  @override
  DateTime build() => DateTime(2027, 1, 5, 10);
}

void main() {
  String at(String city, DateTime utc) {
    final t = worldClocks.firstWhere((w) => w.city == city).at(utc);
    String two(int n) => '$n'.padLeft(2, '0');
    return '${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  test('winter and summer, to the minute they change', () {
    final january = DateTime.utc(2027, 1, 5, 7);
    expect(at('Nairobi', january), '05 10:00');
    expect(at('Sydney', january), '05 18:00');
    expect(at('Perth', january), '05 15:00');
    expect(at('London', january), '05 07:00');
    expect(at('Berlin', january), '05 08:00');
    expect(at('Toronto', january), '05 02:00');
    expect(at('Auckland', january), '05 20:00');
    final july = DateTime.utc(2027, 7, 5, 7);
    expect(at('Nairobi', july), '05 10:00');
    expect(at('Sydney', july), '05 17:00');
    expect(at('London', july), '05 08:00');
    expect(at('Berlin', july), '05 09:00');
    expect(at('New York', july), '05 03:00');
    expect(at('Auckland', july), '05 19:00');

    // Europe: 28 March and 31 October 2027, at 01:00 UTC.
    expect(at('London', DateTime.utc(2027, 3, 28, 0, 59)), '28 00:59');
    expect(at('London', DateTime.utc(2027, 3, 28, 1)), '28 02:00');
    expect(at('Berlin', DateTime.utc(2027, 10, 31, 0, 59)), '31 02:59');
    expect(at('Berlin', DateTime.utc(2027, 10, 31, 1)), '31 02:00');
    // North America: 14 March and 7 November 2027, at 02:00 there.
    expect(at('Toronto', DateTime.utc(2027, 3, 14, 6, 59)), '14 01:59');
    expect(at('Toronto', DateTime.utc(2027, 3, 14, 7)), '14 03:00');
    expect(at('New York', DateTime.utc(2027, 11, 7, 5, 59)), '07 01:59');
    expect(at('New York', DateTime.utc(2027, 11, 7, 6)), '07 01:00');
    // Sydney: 4 April and 3 October 2027.
    expect(at('Sydney', DateTime.utc(2027, 4, 3, 15, 59)), '04 02:59');
    expect(at('Sydney', DateTime.utc(2027, 4, 3, 16)), '04 02:00');
    expect(at('Sydney', DateTime.utc(2027, 10, 2, 15, 59)), '03 01:59');
    expect(at('Sydney', DateTime.utc(2027, 10, 2, 16)), '03 03:00');
    // Auckland: 4 April and 26 September 2027.
    expect(at('Auckland', DateTime.utc(2027, 4, 3, 13, 59)), '04 02:59');
    expect(at('Auckland', DateTime.utc(2027, 4, 3, 14)), '04 02:00');
    expect(at('Auckland', DateTime.utc(2027, 9, 25, 14)), '26 03:00');
  });

  test('when to ring', () {
    CallTime on(int day, int hour, [int minute = 0]) =>
        callTime(DateTime(2027, 1, day, hour, minute));
    // The 5th is a Tuesday, the 9th a Saturday.
    expect(on(5, 6, 59), CallTime.asleep);
    expect(on(5, 7), CallTime.closed);
    expect(on(5, 9), CallTime.good);
    expect(on(5, 16, 59), CallTime.good);
    expect(on(5, 17), CallTime.closed);
    expect(on(5, 22), CallTime.asleep);
    expect(on(9, 11), CallTime.weekend);
    expect(on(9, 23), CallTime.asleep);
  });

  group('The strip', () {
    Future<void> pump(
      WidgetTester tester, {
      bool active = true,
      bool still = false,
    }) async {
      tester.view.physicalSize = const Size(1000, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [homeClockProvider.overrideWith(_Clock.new)],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light, touch: false),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: still),
              child: child!,
            ),
            home: Scaffold(
              body: PageActivity(
                active: active,
                child: const Column(children: [HomeClocks()]),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    double place(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;

    Future<double> wait(WidgetTester tester) async {
      final from = place(tester);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return place(tester) - from;
    }

    testWidgets('says each place and whether to ring', (tester) async {
      await pump(tester);
      expect(find.text('Nairobi'), findsOne);
      expect(find.text('10:00'), findsOne);
      expect(find.text('18:00'), findsOne);
      expect(find.text('Good time to call'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('goes on by one place, and rests under the mouse', (
      tester,
    ) async {
      await pump(tester);
      expect(await wait(tester), 206);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(HomeClocks)));
      await tester.pump();
      expect(await wait(tester), 0);
      await mouse.moveTo(const Offset(500, 390));
      await tester.pump();
      expect(await wait(tester), 206);
    });

    testWidgets('is still once nobody has touched the app for a minute', (
      tester,
    ) async {
      await pump(tester);
      expect(await wait(tester), 206);
      await tester.pump(AppUsed.after);
      await tester.pumpAndSettle();
      expect(await wait(tester), 0);
      // The mouse moves, anywhere over the window.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(const Offset(500, 390));
      await tester.pump();
      expect(await wait(tester), 206);
      // Used now and then, it goes on.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 40));
        await mouse.moveTo(Offset(500 + i * 9, 390));
      }
      await tester.pumpAndSettle();
      expect(await wait(tester), 206);
    });

    testWidgets('is still while Home isn’t shown, or for less motion', (
      tester,
    ) async {
      await pump(tester, active: false);
      expect(await wait(tester), 0);
      await pump(tester);
      expect(await wait(tester), 206);
      await pump(tester, still: true);
      expect(await wait(tester), 0);
    });
  });
}
