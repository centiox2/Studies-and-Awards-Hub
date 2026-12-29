import 'dart:math' as math;
import 'dart:typed_data';

import '../jpeg.dart';

/// The four corners of a page in a photo, 0 to 1 across and down: top left,
/// top right, bottom right, bottom left.
class PageCorners {
  const PageCorners(this.points);

  static const whole = PageCorners([(0, 0), (1, 0), (1, 1), (0, 1)]);

  final List<(double, double)> points;

  bool get isWhole {
    for (var i = 0; i < 4; i++) {
      final (x, y) = points[i];
      final (a, b) = whole.points[i];
      if ((x - a).abs() > .004 || (y - b).abs() > .004) return false;
    }
    return true;
  }

  PageCorners moved(int corner, double x, double y) {
    final next = [...points];
    next[corner] = (x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
    final made = PageCorners(next);
    // A corner dragged over another side would fold the page.
    return made.sound ? made : this;
  }

  /// Turned with the picture, clockwise by a quarter.
  PageCorners get turned {
    final t = [for (final (x, y) in points) (1 - y, x)];
    // The one that was at the bottom left is at the top left now.
    return PageCorners([t[3], t[0], t[1], t[2]]);
  }

  /// Whether the sides don't cross and it has some size.
  bool get sound {
    for (var i = 0; i < 4; i++) {
      final (ax, ay) = points[i];
      final (bx, by) = points[(i + 1) % 4];
      final (cx, cy) = points[(i + 2) % 4];
      if ((bx - ax) * (cy - by) - (by - ay) * (cx - bx) < .002) return false;
    }
    return true;
  }
}

/// Finds the sheet of paper (or card) in a photo; null when there's no clear
/// one, or it fills the picture.
///
/// The page is looked for as the four straight edges, all round something,
/// that stand out most from what's beside them.
PageCorners? findPage(Pixels photo) {
  const side = 256;
  final scale = side / math.max(photo.width, photo.height);
  if (scale > 1) return null;
  final w = math.max(16, (photo.width * scale).round());
  final h = math.max(16, (photo.height * scale).round());
  final small = photo.resized(w, h).rgba;
  // Three ways of seeing it: how light, and two of colour (a white page on
  // a yellow table differs in colour more than in light).
  final planes = [for (var i = 0; i < 3; i++) Float32List(w * h)];
  for (var i = 0; i < w * h; i++) {
    final r = small[4 * i], g = small[4 * i + 1], b = small[4 * i + 2];
    planes[0][i] = .3 * r + .59 * g + .11 * b;
    planes[1][i] = (r - b) * .7;
    planes[2][i] = (g - (r + b) / 2) * .7;
  }
  final gx = Float32List(w * h), gy = Float32List(w * h);
  for (final p in planes) {
    // Letters are blurred away; a page's edge stays.
    final soft = _blur(_blur(p, w, h, 2), w, h, 2);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final i = y * w + x;
        final dx =
            (soft[i - w + 1] - soft[i - w - 1]) +
            2 * (soft[i + 1] - soft[i - 1]) +
            (soft[i + w + 1] - soft[i + w - 1]);
        final dy =
            (soft[i + w - 1] - soft[i - w - 1]) +
            2 * (soft[i + w] - soft[i - w]) +
            (soft[i + w + 1] - soft[i - w + 1]);
        if (dx * dx + dy * dy > gx[i] * gx[i] + gy[i] * gy[i]) {
          gx[i] = dx;
          gy[i] = dy;
        }
      }
    }
  }
  final strong = Float32List(w * h);
  final sorted = <double>[];
  for (var i = 0; i < w * h; i++) {
    final m = strong[i] = math.sqrt(gx[i] * gx[i] + gy[i] * gy[i]);
    if (i % 7 == 0) sorted.add(m);
  }
  sorted.sort();
  final floor = math.max(10.0, sorted[(sorted.length * .8).floor()]);

  // Every line through the picture, scored by the edges along it.
  const angles = 180;
  final reach = math.sqrt(w * w + h * h).ceil();
  final votes = Float32List(angles * (2 * reach + 1));
  final cos = [for (var a = 0; a < angles; a++) math.cos(a * math.pi / angles)];
  final sin = [for (var a = 0; a < angles; a++) math.sin(a * math.pi / angles)];
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final i = y * w + x;
      final m = strong[i];
      if (m < floor) continue;
      final angle = math.atan2(gy[i], gx[i]);
      final middle = (angle * angles / math.pi).round();
      final vote = math.min(m, 120.0);
      for (var d = -4; d <= 4; d++) {
        final a = ((middle + d) % angles + angles) % angles;
        final rho = (x * cos[a] + y * sin[a]).round() + reach;
        votes[a * (2 * reach + 1) + rho] += vote;
      }
    }
  }
  final across = <_Line>[], down = <_Line>[];
  final width = 2 * reach + 1;
  final taken = Uint8List(votes.length);
  for (var n = 0; n < 60 && (across.length < 9 || down.length < 9); n++) {
    var best = -1;
    var most = 0.0;
    for (var i = 0; i < votes.length; i++) {
      if (taken[i] == 0 && votes[i] > most) {
        most = votes[i];
        best = i;
      }
    }
    if (best < 0 || most < math.min(w, h) * .15 * math.min(floor, 120)) break;
    final a = best ~/ width, rho = best % width - reach;
    final upright = a < angles / 4 || a >= angles * 3 / 4;
    final list = upright ? down : across;
    if (list.length < 9) list.add(_Line(a, rho.toDouble(), cos[a], sin[a]));
    // Others next to it say the same.
    for (var da = -6; da <= 6; da++) {
      var na = a + da, nr = rho;
      if (na < 0 || na >= angles) {
        na = (na + angles) % angles;
        nr = -rho;
      }
      for (var dr = -6; dr <= 6; dr++) {
        final r = nr + dr + reach;
        if (r >= 0 && r < width) taken[na * width + r] = 1;
      }
    }
  }
  // The picture's own sides, for a page that goes past them.
  final sides = [
    _Line(0, 1, 1, 0, edge: true),
    _Line(0, w - 2.0, 1, 0, edge: true),
    _Line(90, 1, 0, 1, edge: true),
    _Line(90, h - 2.0, 0, 1, edge: true),
  ];
  down.addAll(sides.take(2));
  across.addAll(sides.skip(2));

  /// How much of the side from [a] to [b] lies on an edge of that way.
  double along((double, double) a, (double, double) b, _Line line) {
    if (line.edge) return .32;
    final n = math.max(
      8,
      math.sqrt(math.pow(a.$1 - b.$1, 2) + math.pow(a.$2 - b.$2, 2)).round(),
    );
    var on = 0.0;
    for (var i = 0; i < n; i++) {
      final t = (i + .5) / n;
      final x = a.$1 + (b.$1 - a.$1) * t, y = a.$2 + (b.$2 - a.$2) * t;
      var here = 0.0;
      for (var d = -2; d <= 2; d++) {
        final px = (x + d * line.cos).round(), py = (y + d * line.sin).round();
        if (px < 1 || py < 1 || px >= w - 1 || py >= h - 1) continue;
        final k = py * w + px;
        final s = (gx[k] * line.cos + gy[k] * line.sin).abs();
        if (s > here) here = s;
      }
      if (here >= floor * .6) on += .6 + .4 * math.min(1, here / 80);
    }
    return on / n;
  }

  final good = <(double, List<_Line>)>[];
  for (var i = 0; i < across.length; i++) {
    for (var j = 0; j < across.length; j++) {
      if (i == j) continue;
      final top = across[i], foot = across[j];
      if (top.at(w / 2, h / 2) <= foot.at(w / 2, h / 2)) continue;
      for (var k = 0; k < down.length; k++) {
        for (var l = 0; l < down.length; l++) {
          if (k == l) continue;
          final left = down[k], right = down[l];
          if (left.at(w / 2, h / 2) <= right.at(w / 2, h / 2)) continue;
          final p = [
            top.meets(left),
            top.meets(right),
            foot.meets(right),
            foot.meets(left),
          ];
          if (p.any(
            (q) =>
                q == null ||
                q.$1 < -w * .03 ||
                q.$2 < -h * .03 ||
                q.$1 > w * 1.03 ||
                q.$2 > h * 1.03,
          )) {
            continue;
          }
          final c = [for (final q in p) q!];
          final corners = PageCorners([
            for (final (x, y) in c)
              ((x / w).clamp(0.0, 1.0), (y / h).clamp(0.0, 1.0)),
          ]);
          if (!corners.sound || !_likely(c)) continue;
          var area = 0.0;
          for (var n = 0; n < 4; n++) {
            final (ax, ay) = c[n];
            final (bx, by) = c[(n + 1) % 4];
            area += ax * by - bx * ay;
          }
          area = area.abs() / 2 / (w * h);
          if (area < .08) continue;
          final parts = [
            along(c[0], c[1], top),
            along(c[1], c[2], right),
            along(c[2], c[3], foot),
            along(c[3], c[0], left),
          ];
          final least = parts.reduce(math.min);
          if (least < .3) continue;
          final edges = [top, right, foot, left].where((x) => x.edge).length;
          if (edges > 2) continue;
          final s =
              parts.fold(0.0, (a, b) => a + b) / 4 * .7 +
              least * .3 +
              math.sqrt(area) * .45 -
              edges * .04;
          if (s > .72) good.add((s, [top, right, foot, left]));
        }
      }
    }
  }
  good.sort((a, b) => b.$1.compareTo(a.$1));
  if (good.isEmpty) return null;
  // The best ones looked at closely: a shadow has no sharp edge, and the
  // small picture doesn't say exactly where a real one is.
  final close = _Close(photo, w, h);
  for (final (_, lines) in good.take(24)) {
    final fine = [for (var n = 0; n < 4; n++) close.line(lines, n)];
    if (fine.contains(null)) continue;
    final p = [for (var n = 0; n < 4; n++) fine[n]!.meets(fine[(n + 3) % 4]!)];
    if (p.contains(null)) continue;
    final corners = PageCorners([
      for (final q in p)
        ((q!.$1 / w).clamp(0.0, 1.0), (q.$2 / h).clamp(0.0, 1.0)),
    ]);
    if (corners.sound) return corners.isWhole ? null : corners;
  }
  return null;
}

/// The photo with more detail, to say exactly where an edge is.
class _Close {
  _Close(Pixels photo, this.w, this.h) {
    const side = 1100;
    final fit = math.min(1.0, side / math.max(photo.width, photo.height));
    pw = math.max(16, (photo.width * fit).round());
    ph = math.max(16, (photo.height * fit).round());
    rgba = photo.resized(pw, ph).rgba;
  }

  /// The size the lines were found at.
  final int w;
  final int h;
  late final int pw;
  late final int ph;
  late final Uint8List rgba;

  /// Side [n] of [lines] where its edge really is; null when there's no
  /// sharp edge along it.
  _Line? line(List<_Line> lines, int n) {
    final line = lines[n];
    if (line.edge) return line;
    final a = line.meets(lines[(n + 3) % 4])!;
    final b = line.meets(lines[(n + 1) % 4])!;
    final k = pw / w, m = ph / h;
    // Points along it, and how far off the edge is at each.
    const count = 60, reach = 16;
    final off = <(double, double)>[];
    var sharp = 0, seen = 0;
    for (var i = 0; i < count; i++) {
      final t = .04 + .92 * (i + .5) / count;
      final x = (a.$1 + (b.$1 - a.$1) * t) * k;
      final y = (a.$2 + (b.$2 - a.$2) * t) * m;
      final values = [
        for (var d = -reach - 2; d <= reach + 2; d++) _at(x, y, line, d),
      ];
      if (values.contains(null)) continue;
      seen++;
      double step(int d, int half) {
        var most = 0.0;
        for (var c = 0; c < 3; c++) {
          final u = values[d + reach + 2 - half]!,
              v = values[d + reach + 2 + half]!;
          most = math.max(most, (u[c] - v[c]).abs());
        }
        return most;
      }

      var best = 0, most = 0.0;
      for (var d = -reach; d <= reach; d++) {
        final v = step(d, 2);
        if (v > most) {
          most = v;
          best = d;
        }
      }
      // Across a few dots nearly all of the change, as a shadow never has.
      var all = 0.0;
      for (var c = 0; c < 3; c++) {
        all = math.max(all, (values.first![c] - values.last![c]).abs());
      }
      if (most < 12 || most < all * .4) continue;
      sharp++;
      off.add((x + best * line.cos, y + best * line.sin));
    }
    if (seen < 8) return line;
    if (sharp < seen * .4) return null;
    // The line most of the points agree on.
    var from = (x: 0.0, y: 0.0), way = (x: 0.0, y: 0.0);
    var most = 0;
    for (var i = 0; i < off.length; i += 2) {
      for (var j = off.length - 1; j > i + off.length ~/ 4; j -= 3) {
        final dx = off[j].$1 - off[i].$1, dy = off[j].$2 - off[i].$2;
        final long = math.sqrt(dx * dx + dy * dy);
        if (long < 10) continue;
        var near = 0;
        for (final p in off) {
          final d =
              ((p.$1 - off[i].$1) * dy - (p.$2 - off[i].$2) * dx).abs() / long;
          if (d < 1.6) near++;
        }
        if (near > most) {
          most = near;
          from = (x: off[i].$1, y: off[i].$2);
          way = (x: dx / long, y: dy / long);
        }
      }
    }
    if (most < math.max(6, seen * .25)) return null;
    // Their average, for less than a dot off.
    var sx = 0.0, sy = 0.0;
    final on = [
      for (final p in off)
        if (((p.$1 - from.x) * way.y - (p.$2 - from.y) * way.x).abs() < 1.6) p,
    ];
    for (final p in on) {
      sx += p.$1;
      sy += p.$2;
    }
    final mx = sx / on.length, my = sy / on.length;
    var xx = 0.0, xy = 0.0, yy = 0.0;
    for (final p in on) {
      final dx = p.$1 - mx, dy = p.$2 - my;
      xx += dx * dx;
      xy += dx * dy;
      yy += dy * dy;
    }
    final angle = .5 * math.atan2(2 * xy, xx - yy);
    // Back at the size the lines are in.
    var nx = -math.sin(angle) * k, ny = math.cos(angle) * m;
    final long = math.sqrt(nx * nx + ny * ny);
    nx /= long;
    ny /= long;
    if (nx * line.cos + ny * line.sin < 0) {
      nx = -nx;
      ny = -ny;
    }
    return _Line(line.angle, mx / k * nx + my / m * ny, nx, ny);
  }

  List<double>? _at(double x, double y, _Line line, int d) {
    final px = (x + d * line.cos).round(), py = (y + d * line.sin).round();
    if (px < 1 || py < 1 || px >= pw - 1 || py >= ph - 1) return null;
    // Three along the edge, so a speck doesn't count.
    final out = [0.0, 0.0, 0.0];
    for (var i = -1; i <= 1; i++) {
      final qx = (px - i * line.sin).round(), qy = (py + i * line.cos).round();
      final o = (qy * pw + qx) * 4;
      for (var c = 0; c < 3; c++) {
        out[c] += rgba[o + c] / 3;
      }
    }
    return out;
  }
}

/// Whether four corners could be a sheet seen at a slant.
bool _likely(List<(double, double)> c) {
  double length(int a, int b) => math.sqrt(
    math.pow(c[a].$1 - c[b].$1, 2) + math.pow(c[a].$2 - c[b].$2, 2),
  );
  final top = length(0, 1), foot = length(3, 2);
  final left = length(0, 3), right = length(1, 2);
  if (math.min(top, foot) / math.max(top, foot) < .5) return false;
  if (math.min(left, right) / math.max(left, right) < .5) return false;
  final shape = (top + foot) / (left + right);
  if (shape < .2 || shape > 5) return false;
  for (var i = 0; i < 4; i++) {
    final a = c[(i + 3) % 4], b = c[i], d = c[(i + 1) % 4];
    final ux = a.$1 - b.$1, uy = a.$2 - b.$2;
    final vx = d.$1 - b.$1, vy = d.$2 - b.$2;
    final cos =
        (ux * vx + uy * vy) /
        math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy));
    if (cos.abs() > .6) return false;
  }
  return true;
}

class _Line {
  const _Line(this.angle, this.rho, this.cos, this.sin, {this.edge = false});
  final int angle;
  final double rho;
  final double cos;
  final double sin;

  /// The picture's own side.
  final bool edge;

  /// Which side of it a point is on, more the farther (up and left of the
  /// point: more than 0).
  double at(double x, double y) {
    final d = x * cos + y * sin - rho;
    // Past 135 degrees it's kept pointing the other way.
    return angle < 135 ? d : -d;
  }

  (double, double)? meets(_Line o) {
    final d = cos * o.sin - sin * o.cos;
    if (d.abs() < .2) return null;
    return ((rho * o.sin - sin * o.rho) / d, (cos * o.rho - rho * o.cos) / d);
  }
}

/// Each value the average of those up to [r] away.
Float32List _blur(Float32List p, int w, int h, int r) {
  final mid = Float32List(p.length), out = Float32List(p.length);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sum = 0.0;
      for (var d = -r; d <= r; d++) {
        sum += p[y * w + (x + d).clamp(0, w - 1)];
      }
      mid[y * w + x] = sum / (2 * r + 1);
    }
  }
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sum = 0.0;
      for (var d = -r; d <= r; d++) {
        sum += mid[(y + d).clamp(0, h - 1) * w + x];
      }
      out[y * w + x] = sum / (2 * r + 1);
    }
  }
  return out;
}
