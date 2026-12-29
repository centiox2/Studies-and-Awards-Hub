import 'dart:math' as math;
import 'dart:typed_data';

import '../jpeg.dart';
import 'page_finder.dart';

/// How a scanned page comes out.
enum PageLook {
  asIs('As photographed', 'Only cut and straightened'),
  colour('Clear, in colour', 'White paper, colours kept: stamps and photos'),
  grey('Clear, grey', 'White paper, no colour: smaller'),
  ink('Black and white', 'The sharpest for faint or crumpled text');

  const PageLook(this.label, this.detail);
  final String label;
  final String detail;
}

/// How big the page inside [corners] is really, in the photo's pixels: its
/// own shape is worked out from the slant it's seen at.
(int, int) pageSize(int w, int h, PageCorners corners, {int most = 3600}) {
  if (corners.isWhole) {
    final fit = math.min(1.0, most / math.max(w, h));
    return (math.max(8, (w * fit).round()), math.max(8, (h * fit).round()));
  }
  final p = [for (final (x, y) in corners.points) (x * w, y * h)];
  double length(int a, int b) => math.sqrt(
    math.pow(p[a].$1 - p[b].$1, 2) + math.pow(p[a].$2 - p[b].$2, 2),
  );
  var wide = math.max(length(0, 1), length(3, 2));
  var tall = math.max(length(0, 3), length(1, 2));
  final shape = _shape(p, w / 2, h / 2) ?? wide / tall;
  // Never fewer dots than the photo has, along either side.
  if (shape > wide / tall) {
    wide = tall * shape;
  } else {
    tall = wide / shape;
  }
  // Close to a paper or card everybody uses: exactly that. A4 is likeliest.
  for (final (s, near) in const [
    (1.2941, .012),
    (1.5858, .03),
    (1.4142, .07),
  ]) {
    final now = math.max(wide, tall) / math.min(wide, tall);
    if ((now / s - 1).abs() < near) {
      wide > tall ? wide = tall * s : tall = wide * s;
      break;
    }
  }
  final fit = math.min(1.0, most / math.max(wide, tall));
  return (math.max(8, (wide * fit).round()), math.max(8, (tall * fit).round()));
}

/// Width by height of the flat page seen as [p] by a camera whose middle is
/// at [cx], [cy] (Zhang and He, 2007). Null when it's seen straight on, or
/// the numbers make no sense.
double? _shape(List<(double, double)> p, double cx, double cy) {
  // Their order: top left, top right, bottom left, bottom right.
  List<double> v((double, double) q) => [q.$1 - cx, q.$2 - cy, 1];
  final m1 = v(p[0]), m2 = v(p[1]), m4 = v(p[2]), m3 = v(p[3]);
  List<double> cross(List<double> a, List<double> b) => [
    a[1] * b[2] - a[2] * b[1],
    a[2] * b[0] - a[0] * b[2],
    a[0] * b[1] - a[1] * b[0],
  ];
  double dot(List<double> a, List<double> b) =>
      a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  final d2 = dot(cross(m2, m4), m3), d3 = dot(cross(m3, m4), m2);
  if (d2.abs() < 1e-6 || d3.abs() < 1e-6) return null;
  final k2 = dot(cross(m1, m4), m3) / d2, k3 = dot(cross(m1, m4), m2) / d3;
  final n2 = [for (var i = 0; i < 3; i++) k2 * m2[i] - m1[i]];
  final n3 = [for (var i = 0; i < 3; i++) k3 * m3[i] - m1[i]];
  final straight = n2[2].abs() < .02 || n3[2].abs() < .02;
  double? shape;
  if (straight) {
    shape = math.sqrt(
      (n2[0] * n2[0] + n2[1] * n2[1]) / (n3[0] * n3[0] + n3[1] * n3[1]),
    );
  } else {
    final f2 = -(n2[0] * n3[0] + n2[1] * n3[1]) / (n2[2] * n3[2]);
    final size = cx * cx + cy * cy;
    // A lens nobody's phone has: the corners are a little off.
    if (f2 < size * .5 || f2 > size * 40) return null;
    double long(List<double> n) =>
        (n[0] * n[0] + n[1] * n[1]) / f2 + n[2] * n[2];
    shape = math.sqrt(long(n2) / long(n3));
  }
  return shape.isFinite && shape > .15 && shape < 7 ? shape : null;
}

/// The page inside [corners] of [photo], flat and [w] x [h].
Pixels flatten(Pixels photo, PageCorners corners, int w, int h) {
  final p = [
    for (final (x, y) in corners.points) (x * photo.width, y * photo.height),
  ];
  // From the flat page (0 to 1 each way) to the photo.
  final (x0, y0) = p[0];
  final (x1, y1) = p[1];
  final (x2, y2) = p[2];
  final (x3, y3) = p[3];
  final sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3;
  final dx1 = x1 - x2, dy1 = y1 - y2, dx2 = x3 - x2, dy2 = y3 - y2;
  final d = dx1 * dy2 - dx2 * dy1;
  final g = d == 0 ? 0.0 : (sx * dy2 - dx2 * sy) / d;
  final k = d == 0 ? 0.0 : (dx1 * sy - sx * dy1) / d;
  final a = x1 - x0 + g * x1, b = x3 - x0 + k * x3;
  final c = y1 - y0 + g * y1, e = y3 - y0 + k * y3;
  final from = photo.rgba;
  final pw = photo.width, ph = photo.height;
  final out = Uint8List(w * h * 4);
  // Many photo dots to one of the page: the average of a few of them.
  final step = math.max(
    math.sqrt(math.pow(x1 - x0, 2) + math.pow(y1 - y0, 2)) / w,
    math.sqrt(math.pow(x3 - x0, 2) + math.pow(y3 - y0, 2)) / h,
  );
  final n = step > 1.4 ? 2 : 1;
  // A hair inside the edge, so no line of the table shows.
  final inset = corners.isWhole ? 0.0 : .0018;
  var o = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var r = 0.0, gr = 0.0, bl = 0.0;
      for (var i = 0; i < n * n; i++) {
        final u = inset + (1 - 2 * inset) * (x + (i % n + .5) / n) / w;
        final v = inset + (1 - 2 * inset) * (y + (i ~/ n + .5) / n) / h;
        final z = g * u + k * v + 1;
        final px = (((a * u + b * v + x0) / z) - .5).clamp(0.0, pw - 1.001);
        final py = (((c * u + e * v + y0) / z) - .5).clamp(0.0, ph - 1.001);
        final ix = px.floor(), iy = py.floor();
        final fx = px - ix, fy = py - iy;
        final at = (iy * pw + ix) * 4;
        final right = ix + 1 < pw ? 4 : 0, under = iy + 1 < ph ? pw * 4 : 0;
        final ka = (1 - fx) * (1 - fy), kb = fx * (1 - fy);
        final kc = (1 - fx) * fy, kd = fx * fy;
        final s = at + right, t = at + under, q = t + right;
        r += from[at] * ka + from[s] * kb + from[t] * kc + from[q] * kd;
        gr +=
            from[at + 1] * ka +
            from[s + 1] * kb +
            from[t + 1] * kc +
            from[q + 1] * kd;
        bl +=
            from[at + 2] * ka +
            from[s + 2] * kb +
            from[t + 2] * kc +
            from[q + 2] * kd;
      }
      final all = n * n;
      out[o] = (r / all).round();
      out[o + 1] = (gr / all).round();
      out[o + 2] = (bl / all).round();
      out[o + 3] = 255;
      o += 4;
    }
  }
  return Pixels(w, h, out);
}

/// [page] with its paper made white and shadows gone, in [look]. Changes it
/// where it stands.
Pixels cleaned(Pixels page, PageLook look) {
  if (look == PageLook.asIs) return page;
  final w = page.width, h = page.height;
  final d = page.rgba;
  final paper = _paper(page);
  final gw = paper.$1, gh = paper.$2, light = paper.$3;
  final cell = paper.$4;
  // How much darker than the paper beside it, for every dot.
  final cols = Int32List(w);
  final part = Float32List(w);
  for (var x = 0; x < w; x++) {
    final gx = ((x + .5) / cell - .5).clamp(0.0, gw - 1.0);
    cols[x] = math.min(gx.floor(), math.max(0, gw - 2));
    part[x] = gw == 1 ? 0 : gx - cols[x];
  }
  final next = gw > 1 ? 3 : 0;
  final gray = look == PageLook.colour ? null : Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final gy = ((y + .5) / cell - .5).clamp(0.0, gh - 1.0);
    final row = math.min(gy.floor(), math.max(0, gh - 2));
    final fy = gh == 1 ? 0.0 : gy - row;
    final down = gh > 1 ? gw * 3 : 0;
    var i = y * w * 4;
    for (var x = 0; x < w; x++, i += 4) {
      final at = (row * gw + cols[x]) * 3;
      final fx = part[x];
      double white(int c) {
        final a = light[at + c], b = light[at + c + next];
        final e = light[at + c + down], f = light[at + c + down + next];
        final up = a + (b - a) * fx, low = e + (f - e) * fx;
        return up + (low - up) * fy;
      }

      final r = d[i] * 255 / white(0);
      final g = d[i + 1] * 255 / white(1);
      final b = d[i + 2] * 255 / white(2);
      if (gray != null) {
        final v = .3 * r + .59 * g + .11 * b;
        // Black and white looks at the faintest line itself.
        gray[y * w + x] = (look == PageLook.ink ? v : _firm(v)).round().clamp(
          0,
          255,
        );
      } else {
        // The same for all three, so colours stay what they are.
        final v = math.max(1.0, .3 * r + .59 * g + .11 * b);
        final f = _firm(v) / v;
        d[i] = (r * f).round().clamp(0, 255);
        d[i + 1] = (g * f).round().clamp(0, 255);
        d[i + 2] = (b * f).round().clamp(0, 255);
      }
    }
  }
  if (look != PageLook.ink) _darker(d, gray);
  if (gray == null) return page;
  if (look == PageLook.ink) _inkOnly(gray, w, h);
  for (var i = 0; i < gray.length; i++) {
    d[4 * i] = d[4 * i + 1] = d[4 * i + 2] = gray[i];
  }
  return page;
}

/// Faint writing made darker; a page written well stays as it is.
void _darker(Uint8List rgba, Uint8List? gray) {
  final many = Int32List(256);
  var all = 0;
  final step = gray == null ? 4 : 1;
  final from = gray ?? rgba;
  for (var i = 0; i < from.length; i += step) {
    final v = gray == null
        ? (from[i] * 77 + from[i + 1] * 151 + from[i + 2] * 28) >> 8
        : from[i];
    if (v > 225) continue;
    many[v]++;
    all++;
  }
  if (all < from.length / step * .002) return;
  var middle = 0;
  for (var left = all ~/ 2; middle < 225 && left > 0; middle++) {
    left -= many[middle];
  }
  final more = ((255 - 115) / (255 - middle)).clamp(1.0, 2.2);
  if (more < 1.08) return;
  final to = Uint8List.fromList([
    for (var v = 0; v < 256; v++)
      (255 - (255 - v) * more).round().clamp(0, 255),
  ]);
  for (var i = 0; i < from.length; i++) {
    if (gray == null && i % 4 == 3) continue;
    from[i] = to[from[i]];
  }
}

/// Near white becomes white, and what's written a little darker.
double _firm(double v) {
  if (v >= 232) return 255;
  final t = v / 232;
  // Dark parts darker, a photo's middle greys left nearly as they are.
  return 255 * (t * t * (3 - 2 * t) * .45 + math.pow(t, 1.15) * .55);
}

/// How light the paper is all over the page, a few dots to a grid: what's
/// written on it, stamps and photos are looked past.
(int, int, Float32List, double) _paper(Pixels page) {
  final w = page.width, h = page.height;
  final cell = math.max(4.0, math.max(w, h) / 64);
  final gw = math.max(1, (w / cell).ceil()),
      gh = math.max(1, (h / cell).ceil());
  final light = Float32List(gw * gh * 3);
  final sure = Float32List(gw * gh);
  for (var gy = 0; gy < gh; gy++) {
    for (var gx = 0; gx < gw; gx++) {
      final fromX = (gx * cell).floor(),
          toX = math.min(w, ((gx + 1) * cell).ceil());
      final fromY = (gy * cell).floor(),
          toY = math.min(h, ((gy + 1) * cell).ceil());
      final step = math.max(1, cell ~/ 14);
      final many = Int32List(256);
      var all = 0;
      for (var y = fromY; y < toY; y += step) {
        for (var x = fromX; x < toX; x += step) {
          final i = (y * w + x) * 4;
          many[(page.rgba[i] * 77 +
                  page.rgba[i + 1] * 151 +
                  page.rgba[i + 2] * 28) >>
              8]++;
          all++;
        }
      }
      // The lightest fifth of it is paper.
      var left = (all * .2).ceil(), cut = 255;
      while (cut > 0 && left > 0) {
        left -= many[cut--];
      }
      var r = 0.0, g = 0.0, b = 0.0, n = 0;
      for (var y = fromY; y < toY; y += step) {
        for (var x = fromX; x < toX; x += step) {
          final i = (y * w + x) * 4;
          final v =
              (page.rgba[i] * 77 +
                  page.rgba[i + 1] * 151 +
                  page.rgba[i + 2] * 28) >>
              8;
          if (v <= cut) continue;
          r += page.rgba[i];
          g += page.rgba[i + 1];
          b += page.rgba[i + 2];
          n++;
        }
      }
      final o = (gy * gw + gx);
      n = math.max(1, n);
      light[3 * o] = r / n;
      light[3 * o + 1] = g / n;
      light[3 * o + 2] = b / n;
      sure[o] = .3 * r / n + .59 * g / n + .11 * b / n;
    }
  }
  // Paper goes on from the lightest part of the page as long as it changes
  // little by little, as a shadow does. Where it's suddenly much darker or
  // coloured there's a photo or a thick stamp, which is looked past.
  final solid = Uint8List(gw * gh);
  final order = [for (var i = 0; i < sure.length; i++) i]
    ..sort((a, b) => sure[b].compareTo(sure[a]));
  final tint = [0.0, 0.0, 0.0];
  final first = order.take(math.max(1, order.length ~/ 10)).toList();
  for (final o in first) {
    for (var c = 0; c < 3; c++) {
      tint[c] += light[3 * o + c] / first.length;
    }
  }
  bool vivid(int o) {
    final v = [
      for (var c = 0; c < 3; c++) light[3 * o + c] / math.max(1, tint[c]),
    ];
    final hi = v.reduce(math.max), lo = v.reduce(math.min);
    return hi > 0 && (hi - lo) / hi > .3;
  }

  List<int> beside(int o) {
    final x = o % gw, y = o ~/ gw;
    return [
      if (x > 0) o - 1,
      if (x + 1 < gw) o + 1,
      if (y > 0) o - gw,
      if (y + 1 < gh) o + gw,
    ];
  }

  void spread(List<int> from) {
    while (from.isNotEmpty) {
      final o = from.removeLast();
      for (final n in beside(o)) {
        if (solid[n] == 1 || sure[n] < sure[o] * .8 || vivid(n)) continue;
        solid[n] = 1;
        from.add(n);
      }
    }
  }

  for (final o in first) {
    solid[o] = 1;
  }
  spread([...first]);
  // A shadow with a hard edge: large, or in from the side of the page.
  final seen = Uint8List.fromList(solid);
  for (final start in order) {
    if (seen[start] == 1 || vivid(start)) continue;
    seen[start] = 1;
    final part = [start];
    var side = false;
    for (var i = 0; i < part.length; i++) {
      final o = part[i], x = o % gw, y = o ~/ gw;
      side = side || x == 0 || y == 0 || x == gw - 1 || y == gh - 1;
      for (final n in beside(o)) {
        if (seen[n] == 1 || vivid(n)) continue;
        if (sure[n] < sure[o] * .8) continue;
        seen[n] = 1;
        part.add(n);
      }
    }
    final share = part.length / solid.length;
    if (sure[start] > 35 && (share > .14 || side && share > .02)) {
      for (final o in part) {
        solid[o] = 1;
      }
    }
  }
  // Filled in from the nearest paper, step by step.
  var open = true;
  while (open) {
    open = false;
    final was = Uint8List.fromList(solid);
    for (var gy = 0; gy < gh; gy++) {
      for (var gx = 0; gx < gw; gx++) {
        final o = gy * gw + gx;
        if (was[o] == 1) continue;
        var r = 0.0, g = 0.0, b = 0.0, n = 0;
        for (var y = math.max(0, gy - 1); y <= math.min(gh - 1, gy + 1); y++) {
          for (
            var x = math.max(0, gx - 1);
            x <= math.min(gw - 1, gx + 1);
            x++
          ) {
            final k = y * gw + x;
            if (was[k] == 0) continue;
            r += light[3 * k];
            g += light[3 * k + 1];
            b += light[3 * k + 2];
            n++;
          }
        }
        if (n == 0) {
          open = true;
          continue;
        }
        light[3 * o] = r / n;
        light[3 * o + 1] = g / n;
        light[3 * o + 2] = b / n;
        solid[o] = 1;
      }
    }
  }
  // Even from one to the next.
  for (var round = 0; round < 2; round++) {
    final was = Float32List.fromList(light);
    for (var gy = 0; gy < gh; gy++) {
      for (var gx = 0; gx < gw; gx++) {
        for (var c = 0; c < 3; c++) {
          var sum = 0.0;
          var n = 0;
          for (
            var y = math.max(0, gy - 1);
            y <= math.min(gh - 1, gy + 1);
            y++
          ) {
            for (
              var x = math.max(0, gx - 1);
              x <= math.min(gw - 1, gx + 1);
              x++
            ) {
              sum += was[(y * gw + x) * 3 + c];
              n++;
            }
          }
          light[(gy * gw + gx) * 3 + c] = math.max(20, sum / n);
        }
      }
    }
  }
  return (gw, gh, light, cell);
}

/// Letters black, the rest white: each dot against those round it, and
/// against how dark this page's darkest is (Wolf and Jolion's way), so a
/// faint page comes out as well as a strong one. Edges stay a little soft.
void _inkOnly(Uint8List g, int w, int h) {
  final r = math.max(6, math.max(w, h) ~/ 120);

  /// Runs over every dot with the average and spread of those round it.
  void each(void Function(int at, double mean, double spread) use) {
    final sums = Int32List(w), squares = Int32List(w);
    void row(int y, int sign) {
      final o = y * w;
      for (var x = 0; x < w; x++) {
        final v = g[o + x];
        sums[x] += sign * v;
        squares[x] += sign * v * v;
      }
    }

    for (var y = 0; y < math.min(r, h); y++) {
      row(y, 1);
    }
    for (var y = 0; y < h; y++) {
      if (y + r < h) row(y + r, 1);
      if (y - r - 1 >= 0) row(y - r - 1, -1);
      final rows = math.min(h, y + r + 1) - math.max(0, y - r);
      var a = 0, b = 0;
      for (var x = 0; x < math.min(r, w); x++) {
        a += sums[x];
        b += squares[x];
      }
      for (var x = 0; x < w; x++) {
        if (x + r < w) {
          a += sums[x + r];
          b += squares[x + r];
        }
        if (x - r - 1 >= 0) {
          a -= sums[x - r - 1];
          b -= squares[x - r - 1];
        }
        final n = rows * (math.min(w, x + r + 1) - math.max(0, x - r));
        final mean = a / n;
        use(y * w + x, mean, math.sqrt(math.max(0, b / n - mean * mean)));
      }
    }
  }

  final many = Int32List(256);
  for (final v in g) {
    many[v]++;
  }
  var dark = 0;
  for (var left = g.length * .002; dark < 200 && left > 0; dark++) {
    left -= many[dark];
  }
  final spreads = Int32List(129);
  each((_, _, s) => spreads[math.min(128, s.floor())]++);
  var most = 128;
  for (var left = g.length * .002; most > 8 && left > 0; most--) {
    left -= spreads[most];
  }
  final out = Uint8List(g.length);
  each((at, mean, spread) {
    final cut = mean - .38 * math.max(0, 1 - spread / most) * (mean - dark);
    out[at] = ((g[at] - cut) * 6 + 128).round().clamp(0, 255);
  });
  g.setAll(0, out);
}
