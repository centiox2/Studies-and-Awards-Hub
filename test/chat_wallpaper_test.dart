import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/screens/daily_reports/chat/chat_style.dart';
import 'package:client_tracker/screens/daily_reports/chat/chat_wallpaper.dart';

void main() {
  test('every drawing is used, and stays on its sheet', () {
    final placed = {for (final p in wallpaperPlaces) p.$1};
    expect(placed.union({'swoosh'}), wallpaperDrawings.keys.toSet());
    for (final MapEntry(:key, :value) in wallpaperDrawings.entries) {
      final box = wallpaperPath(value).getBounds();
      expect(box.isEmpty, isFalse, reason: key);
      expect(
        const Rect.fromLTRB(-7, 0, 55, 48).expandToInclude(box),
        const Rect.fromLTRB(-7, 0, 55, 48),
        reason: key,
      );
    }
  });

  test('no two drawings are over each other, across the edges too', () {
    double apart(double a, double b, double all) {
      final d = (a - b).abs();
      return d < all / 2 ? d : all - d;
    }

    for (var i = 0; i < wallpaperPlaces.length; i++) {
      for (var j = 0; j < i; j++) {
        final (a, b) = (wallpaperPlaces[i], wallpaperPlaces[j]);
        final far = Offset(
          apart(a.$2, b.$2, wallpaperTile.width),
          apart(a.$3, b.$3, wallpaperTile.height),
        ).distance;
        expect(far, greaterThan(18), reason: '${a.$1} and ${b.$1}');
      }
    }
  });

  testWidgets('drawn once it’s there, in light and dark, and let go', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    // Sharper than twice isn't worth its memory.
    tester.view.devicePixelRatio = 3;
    Future<ui.Image> tileIn(Brightness brightness) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          themeAnimationDuration: Duration.zero,
          home: const ChatWallpaper(child: SizedBox.expand()),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      return wallpaperTileOf(tester.state(find.byType(ChatWallpaper)))!;
    }

    Future<bool> has(ui.Image image, Color color) async {
      final bytes = (await tester.runAsync(image.toByteData))!;
      final want = [
        for (final v in [color.r, color.g, color.b]) (v * 255).round(),
      ];
      for (var i = 0; i < bytes.lengthInBytes; i += 4) {
        if (bytes.getUint8(i + 3) == 255 &&
            bytes.getUint8(i) == want[0] &&
            bytes.getUint8(i + 1) == want[1] &&
            bytes.getUint8(i + 2) == want[2]) {
          return true;
        }
      }
      return false;
    }

    final light = await tileIn(Brightness.light);
    expect((light.width, light.height), (640, 840));
    final day = ChatColors.of(tester.element(find.byType(SizedBox).last));
    expect(await has(light, day.wallLine), isTrue);
    expect(await has(light, day.wallGold), isTrue);

    final dark = await tileIn(Brightness.dark);
    final night = ChatColors.of(tester.element(find.byType(SizedBox).last));
    expect(night.wallLine, isNot(day.wallLine));
    expect(await has(dark, night.wallLine), isTrue);
    expect(light.debugDisposed, isTrue);

    await tester.pumpWidget(const SizedBox());
    expect(dark.debugDisposed, isTrue);
    expect(tester.takeException(), isNull);
  });
}
