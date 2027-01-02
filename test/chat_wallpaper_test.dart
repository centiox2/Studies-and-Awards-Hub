import 'dart:ui' as ui;

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/daily_reports/chat/chat_style.dart';
import 'package:client_tracker/screens/daily_reports/chat/chat_wallpaper.dart';
import 'package:client_tracker/services/memory_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

Widget page(Brightness brightness, {int conversations = 1, bool high = false}) {
  return MaterialApp(
    theme: ThemeData(brightness: brightness),
    themeAnimationDuration: Duration.zero,
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(highContrast: high),
        child: Column(
          children: [
            for (var i = 0; i < conversations; i++)
              Expanded(
                key: ValueKey(i),
                child: const ChatWallpaper(child: SizedBox.expand()),
              ),
          ],
        ),
      ),
    ),
  );
}

Future<void> drawn(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
  await tester.pump();
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('easy on the eyes, ${brightness.name}', (tester) async {
      await tester.pumpWidget(page(brightness));
      final context = tester.element(find.byType(ChatWallpaper));
      final c = ChatColors.of(context);
      final clarity = brightness == Brightness.dark
          ? Clarity.dark
          : Clarity.light;
      // There, but only just.
      expect(contrast(c.paper, c.drawing), inInclusiveRange(1.05, 1.15));
      // Names, times and days are written straight on it.
      for (final words in [c.muted, clarity.blue.fg, clarity.negativeFg]) {
        expect(contrast(words, c.drawing), greaterThanOrEqualTo(4.5));
        expect(contrast(words, c.paper), greaterThanOrEqualTo(4.5));
      }
    });
  }

  testWidgets('one picture for all conversations, let go with the last', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    // Sharper than one and a half isn't worth its memory.
    tester.view.devicePixelRatio = 3;
    await tester.pumpWidget(page(Brightness.light, conversations: 2));
    await drawn(tester);
    final light = WallpaperSheet.latest!.image!;
    expect((light.width, light.height), (624, 819));
    final line = ChatColors.of(tester.element(find.byType(ChatWallpaper).first))
        .drawing;
    final bytes = (await tester.runAsync(light.toByteData))!;
    final colours = <int>{
      for (var i = 0; i < bytes.lengthInBytes; i += 4)
        if (bytes.getUint8(i + 3) == 255) bytes.getUint32(i) >> 8,
    };
    // All in one grey.
    expect(colours, {line.toARGB32() & 0xffffff});

    await tester.pumpWidget(page(Brightness.light));
    expect(WallpaperSheet.latest!.image, same(light));

    await tester.pumpWidget(page(Brightness.dark));
    await drawn(tester);
    expect(light.debugDisposed, isTrue);
    final ui.Image dark = WallpaperSheet.latest!.image!;

    await tester.pumpWidget(const SizedBox());
    expect(dark.debugDisposed, isTrue);
    expect(WallpaperSheet.latest, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('left before it was drawn', (tester) async {
    await tester.pumpWidget(page(Brightness.light));
    await tester.pumpWidget(const SizedBox());
    await drawn(tester);
    expect(WallpaperSheet.latest, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plain paper with more contrast, or lighter on this device', (
    tester,
  ) async {
    await tester.pumpWidget(page(Brightness.light, high: true));
    expect(WallpaperSheet.latest, isNull);
    await tester.pumpWidget(const SizedBox());
    Lighter.set(true);
    addTearDown(() => Lighter.set(false));
    await tester.pumpWidget(page(Brightness.light));
    expect(WallpaperSheet.latest, isNull);
  });
}
