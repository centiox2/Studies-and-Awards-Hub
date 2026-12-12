import 'dart:io';

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/daily_reports/report_style.dart';
import 'package:client_tracker/widgets/app_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Notices are a card that slides in at the top left, with a ✕.
void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';

  setUpAll(() async {
    if (!capture) return;
    final inter = FontLoader('Inter');
    for (final weight in [400, 500, 600, 700]) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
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

  Future<void> pump(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    Size size = const Size(1200, 800),
    VoidCallback? onUndo,
    Duration duration = const Duration(seconds: 4),
    Widget content = const AppNotice(
      text: 'Joyner approved your task',
      detail: 'Update GS for Amon Kiprotich',
      icon: Icons.check_circle_outline_rounded,
      tone: Tone.green,
    ),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness),
        builder: (context, child) => AppToastMessenger(child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const ValueKey('show'),
                onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    duration: duration,
                    content: content,
                    action: onUndo == null
                        ? null
                        : SnackBarAction(label: 'View', onPressed: onUndo),
                  ),
                ),
                child: const Text('Show'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('slides in at the top left, as a card, and goes by itself', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('show')));
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('app-toast'));
    expect(card, findsOneWidget);
    final box = tester.getRect(card);
    expect(box.left, 12);
    expect(box.top, lessThan(40));
    expect(box.width, lessThanOrEqualTo(400));
    // The title in bold, what it's about under it.
    expect(find.text('Joyner approved your task'), findsOneWidget);
    expect(find.text('Update GS for Amon Kiprotich'), findsOneWidget);
    // Nothing is left at the foot of the page.
    expect(find.byType(SnackBar), findsNothing);
    if (capture) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/app-toast.png'),
      );
    }
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
  });

  testWidgets('✕ closes it; its button does what it says and closes it', (
    tester,
  ) async {
    var viewed = 0;
    await pump(
      tester,
      onUndo: () => viewed++,
      brightness: Brightness.dark,
      duration: const Duration(minutes: 1),
    );
    await tester.tap(find.byKey(const ValueKey('show')));
    await tester.pumpAndSettle();
    if (capture) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/dark-app-toast.png'),
      );
    }
    await tester.tap(find.byKey(const ValueKey('app-toast-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-toast')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('show')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(viewed, 1);
    expect(find.byKey(const ValueKey('app-toast')), findsNothing);
  });

  testWidgets('a phone: across the top, under the status bar', (tester) async {
    await pump(tester, size: const Size(390, 844));
    await tester.tap(find.byKey(const ValueKey('show')));
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byKey(const ValueKey('app-toast')));
    expect(box.width, 366);
    if (capture) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/phone-app-toast.png'),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('plain text: one line, its icon from what it says', (
    tester,
  ) async {
    IconData iconFor(String text) => AppNotice.kindOf(text).$1;
    expect(
      iconFor('Couldn’t save: no connection'),
      Icons.error_outline_rounded,
    );
    expect(iconFor('Saved'), Icons.check_circle_outline_rounded);
    expect(iconFor('Grace mentioned you'), Icons.alternate_email_rounded);
    expect(iconFor('Task removed'), Icons.delete_outline_rounded);
    expect(iconFor('Sync runs at 8 am'), Icons.info_outline_rounded);

    await pump(
      tester,
      content: const Text('Couldn’t save: the connection dropped. Try again.'),
      brightness: Brightness.dark,
    );
    await tester.tap(find.byKey(const ValueKey('show')));
    await tester.pumpAndSettle();
    // The whole text, as written.
    expect(
      find.text('Couldn’t save: the connection dropped. Try again.'),
      findsOneWidget,
    );
    final icon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('app-toast-icon')),
        matching: find.byType(Icon),
      ),
    );
    expect(icon.icon, Icons.error_outline_rounded);
    if (capture) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/dark-app-toast-error.png'),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Samsung tablet held upright, dark, bigger text', (tester) async {
    await pump(
      tester,
      size: const Size(720, 1152),
      brightness: Brightness.dark,
      onUndo: () {},
      duration: const Duration(minutes: 1),
    );
    tester.platformDispatcher.textScaleFactorTestValue = 1.15;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.tap(find.byKey(const ValueKey('show')));
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byKey(const ValueKey('app-toast')));
    expect(box.width, 400);
    expect(find.text('View'), findsOneWidget);
    if (capture) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          '../tool/shots/review/tablet-portrait-dark-app-toast.png',
        ),
      );
    }
    expect(tester.takeException(), isNull);
  });
}
