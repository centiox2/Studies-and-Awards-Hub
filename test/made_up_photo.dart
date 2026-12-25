import 'dart:math' as math;
import 'dart:typed_data';

import 'package:client_tracker/services/converter/jpeg.dart';

/// A made-up picture: soft colours, shapes, and [noise] like a camera's.
Pixels photo(int w, int h, {bool gray = false, int noise = 0}) {
  final d = Uint8List(w * h * 4);
  final rnd = math.Random(5);
  var o = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final u = x / w, v = y / h;
      final inside = (u - .5) * (u - .5) + (v - .45) * (v - .45) < .06;
      final n = noise == 0 ? 0 : rnd.nextInt(noise) - noise ~/ 2;
      final r = ((inside ? 205 : 90 + 110 * u) + n).round().clamp(0, 255);
      final g = ((inside ? 160 : 120 + 60 * v) + n).round().clamp(0, 255);
      final b = ((inside ? 130 : 180 - 70 * u) + n).round().clamp(0, 255);
      d[o] = r;
      d[o + 1] = gray ? r : g;
      d[o + 2] = gray ? r : b;
      d[o + 3] = 255;
      o += 4;
    }
  }
  return Pixels(w, h, d);
}
