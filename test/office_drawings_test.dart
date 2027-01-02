import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:client_tracker/widgets/office_drawings.dart';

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
}
