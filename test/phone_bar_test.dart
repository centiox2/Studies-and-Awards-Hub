import 'dart:ui' show Tristate;

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/widgets/parts/phone_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'grid_fake.dart' show captureShots, loadShotFonts;

Widget page({
  required int selected,
  ValueChanged<int>? onTap,
  ValueChanged<int>? onHold,
  double text = 1,
  Brightness brightness = Brightness.light,
}) {
  PhoneBarItem item(int i, IconData icon, String label, {int count = 0}) =>
      PhoneBarItem(
        key: ValueKey('bar-$i'),
        icon: count == 0
            ? Icon(icon)
            : Badge.count(count: count, maxCount: 99, child: Icon(icon)),
        label: label,
        onTap: () => onTap?.call(i),
        onHold: () => onHold?.call(i),
      );
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildAppTheme(brightness, touch: true),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(text),
        padding: const EdgeInsets.only(bottom: 20),
      ),
      child: child!,
    ),
    home: Scaffold(
      body: const SizedBox.expand(),
      bottomNavigationBar: PhoneBar(
        selected: selected,
        items: [
          item(0, Icons.home_outlined, 'Home'),
          item(1, Icons.forum_outlined, 'Inbox', count: 3),
          item(2, AppIcons.task, 'Tasks', count: 120),
          item(3, Icons.person_search_outlined, 'Applications'),
          item(4, Icons.menu, 'More'),
        ],
      ),
    ),
  );
}

void main() {
  setUpAll(loadShotFonts);

  Future<void> phone(WidgetTester tester, [Size size = const Size(375, 812)]) {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    return Future.value();
  }

  testWidgets('pressed opens, held has its actions, and it says what is open', (
    tester,
  ) async {
    await phone(tester);
    final done = <String>[];
    await tester.pumpWidget(
      page(
        selected: 1,
        onTap: (i) => done.add('tap $i'),
        onHold: (i) => done.add('hold $i'),
      ),
    );
    await tester.tap(find.text('Tasks'));
    await tester.longPress(find.text('Home'));
    await tester.pumpAndSettle();
    expect(done, ['tap 2', 'hold 0']);
    // How many are waiting shows on the open page too.
    expect(find.text('3'), findsOneWidget);

    final handle = tester.ensureSemantics();
    final open = tester.getSemantics(find.byKey(const ValueKey('bar-1')));
    expect(open.label, contains('Inbox'));
    expect(open.hint, 'Tab 2 of 5');
    expect(open.flagsCollection.isSelected, Tristate.isTrue);
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('bar-0')))
          .flagsCollection
          .isSelected,
      Tristate.isFalse,
    );
    handle.dispose();
  });

  testWidgets('each is big enough for a finger, and moving on is smooth', (
    tester,
  ) async {
    await phone(tester);
    await tester.pumpWidget(page(selected: 0));
    for (var i = 0; i < 5; i++) {
      final size = tester.getSize(find.byKey(ValueKey('bar-$i')));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    final before = tester.getSize(find.byType(PhoneBar));
    await tester.pumpWidget(page(selected: 4));
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    // The page above keeps its height.
    expect(tester.getSize(find.byType(PhoneBar)), before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits a narrow phone with big letters', (tester) async {
    await phone(tester, const Size(320, 568));
    await tester.pumpWidget(page(selected: 3, text: 2));
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    for (final text in [1.0, 1.3]) {
      testWidgets('pictures: ${brightness.name} $text', skip: !captureShots, (
        tester,
      ) async {
        await phone(tester, const Size(375, 200));
        await tester.pumpWidget(
          page(selected: 1, text: text, brightness: brightness),
        );
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            '../tool/shots/review/bar-${brightness.name}-$text.png',
          ),
        );
      });
    }
  }
}
