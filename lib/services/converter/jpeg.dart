import 'dart:math' as math;
import 'dart:typed_data';

/// A decoded picture: 4 bytes a pixel (red, green, blue, see-through).
class Pixels {
  const Pixels(this.width, this.height, this.rgba);
  final int width;
  final int height;
  final Uint8List rgba;

  /// See-through parts on white, as on paper.
  void onWhite() {
    final d = rgba;
    for (var i = 3; i < d.length; i += 4) {
      final a = d[i];
      if (a == 255) continue;
      for (var k = i - 3; k < i; k++) {
        d[k] = (d[k] * a + 255 * (255 - a) + 127) ~/ 255;
      }
      d[i] = 255;
    }
  }

  bool get seeThrough {
    for (var i = 3; i < rgba.length; i += 4) {
      if (rgba[i] != 255) return true;
    }
    return false;
  }

  /// No colour in it (a black and white scan).
  bool get gray {
    final d = rgba;
    for (var i = 0; i < d.length; i += 4) {
      final r = d[i], g = d[i + 1], b = d[i + 2];
      if ((r - g).abs() > 6 || (g - b).abs() > 6) return false;
    }
    return true;
  }

  /// Turned clockwise by [degrees] (a multiple of 90).
  Pixels turned(int degrees) {
    final t = degrees % 360;
    if (t == 0) return this;
    final from = Uint32List.sublistView(rgba);
    final to = Uint32List(from.length);
    final w = width, h = height;
    final nw = t == 180 ? w : h, nh = t == 180 ? h : w;
    var i = 0;
    for (var y = 0; y < nh; y++) {
      for (var x = 0; x < nw; x++) {
        to[i++] = switch (t) {
          90 => from[(h - 1 - x) * w + y],
          180 => from[(h - 1 - y) * w + (w - 1 - x)],
          _ => from[x * w + (w - 1 - y)],
        };
      }
    }
    return Pixels(nw, nh, Uint8List.sublistView(to));
  }

  /// [resized], keeping what's see-through see-through.
  Pixels resizedClear(int w, int h) {
    // Colours weighed by how solid they are, so nothing hidden bleeds in.
    final solid = Uint8List(rgba.length), shade = Uint8List(rgba.length);
    for (var i = 0; i < rgba.length; i += 4) {
      final a = rgba[i + 3];
      for (var k = 0; k < 3; k++) {
        solid[i + k] = (rgba[i + k] * a + 127) ~/ 255;
        shade[i + k] = a;
      }
    }
    final colour = Pixels(width, height, solid).resized(w, h).rgba;
    final clear = Pixels(width, height, shade).resized(w, h).rgba;
    final out = Uint8List(w * h * 4);
    for (var i = 0; i < out.length; i += 4) {
      final a = out[i + 3] = clear[i];
      if (a == 0) continue;
      for (var k = 0; k < 3; k++) {
        out[i + k] = math.min(255, (colour[i + k] * 255 + a ~/ 2) ~/ a);
      }
    }
    return Pixels(w, h, out);
  }

  /// Made [w] x [h], each new pixel the average of those under it (or a
  /// smooth blend when it's bigger), from the part [left],[top] with size
  /// [fromW] x [fromH]. Outside the picture is white.
  Pixels resized(
    int w,
    int h, {
    double left = 0,
    double top = 0,
    double? fromW,
    double? fromH,
  }) {
    fromW ??= width.toDouble();
    fromH ??= height.toDouble();
    if (w == width &&
        h == height &&
        left == 0 &&
        top == 0 &&
        fromW == width &&
        fromH == height) {
      return this;
    }
    final xs = _weights(w, left, fromW / w, width);
    final ys = _weights(h, top, fromH / h, height);
    // Sideways first, only the rows that are needed.
    var first = height, last = -1;
    for (final (from, weights) in ys) {
      if (weights.isEmpty) continue;
      first = math.min(first, from);
      last = math.max(last, from + weights.length - 1);
    }
    final rows = math.max(0, last - first + 1);
    final mid = Float32List(rows * w * 3);
    for (var y = 0; y < rows; y++) {
      final row = (first + y) * width * 4;
      var o = y * w * 3;
      for (var x = 0; x < w; x++) {
        final (from, weights) = xs[x];
        var r = 0.0, g = 0.0, b = 0.0, sum = 0.0;
        var i = row + from * 4;
        for (final k in weights) {
          r += rgba[i] * k;
          g += rgba[i + 1] * k;
          b += rgba[i + 2] * k;
          sum += k;
          i += 4;
        }
        final rest = 255 * (1 - sum);
        mid[o++] = r + rest;
        mid[o++] = g + rest;
        mid[o++] = b + rest;
      }
    }
    final out = Uint8List(w * h * 4);
    final line = Float32List(w * 3);
    for (var y = 0; y < h; y++) {
      final (from, weights) = ys[y];
      line.fillRange(0, line.length, 0);
      var sum = 0.0;
      for (var k = 0; k < weights.length; k++) {
        final at = (from - first + k) * w * 3;
        final f = weights[k];
        sum += f;
        for (var i = 0; i < line.length; i++) {
          line[i] += mid[at + i] * f;
        }
      }
      final rest = 255 * (1 - sum);
      var o = y * w * 4;
      for (var i = 0; i < line.length; i += 3) {
        out[o] = (line[i] + rest).round().clamp(0, 255);
        out[o + 1] = (line[i + 1] + rest).round().clamp(0, 255);
        out[o + 2] = (line[i + 2] + rest).round().clamp(0, 255);
        out[o + 3] = 255;
        o += 4;
      }
    }
    return Pixels(w, h, out);
  }

  /// For each of [n] new pixels: the first old one and how much of each.
  static List<(int, Float32List)> _weights(
    int n,
    double start,
    double step,
    int size,
  ) {
    final reach = math.max(1.0, step);
    return [
      for (var i = 0; i < n; i++)
        () {
          final centre = start + (i + .5) * step;
          final from = (centre - reach).ceil();
          final to = (centre + reach).floor();
          final all = <double>[];
          var total = 0.0;
          int? first;
          for (var p = from; p <= to; p++) {
            final k = math.max(0.0, 1 - (p + .5 - centre).abs() / reach);
            if (k == 0) continue;
            total += k;
            if (centre < 0 || centre > size) continue;
            // At the very edge, the last pixel goes on.
            if (p < 0 || p >= size) {
              total -= k;
              continue;
            }
            first ??= p;
            all.add(k);
          }
          if (all.isEmpty || total <= 0) return (0, Float32List(0));
          return (
            first!,
            Float32List.fromList([for (final k in all) k / total]),
          );
        }(),
    ];
  }
}

/// What a JPEG file says about itself.
class JpegFacts {
  const JpegFacts(
    this.width,
    this.height,
    this.channels,
    this.orientation,
    this.adobe,
  );

  final int width;
  final int height;
  final int channels;

  /// How the camera was held (1 to 8, as in EXIF).
  final int orientation;
  final bool adobe;

  /// Degrees clockwise to turn it upright; null when it's mirrored too.
  int? get turn => switch (orientation) {
    1 => 0,
    3 => 180,
    6 => 90,
    8 => 270,
    _ => null,
  };

  static JpegFacts? read(Uint8List d) {
    if (d.length < 4 || d[0] != 0xff || d[1] != 0xd8) return null;
    var orientation = 1;
    var adobe = false;
    for (final (marker, from, to) in _parts(d)) {
      if (marker == 0xe1 && orientation == 1) {
        orientation = _orientation(Uint8List.sublistView(d, from, to)) ?? 1;
      } else if (marker == 0xee && to - from >= 12 && d[from] == 0x41) {
        adobe = true;
      } else if (marker >= 0xc0 &&
          marker <= 0xcf &&
          marker != 0xc4 &&
          marker != 0xc8 &&
          marker != 0xcc) {
        if (to - from < 6) return null;
        return JpegFacts(
          d[from + 3] << 8 | d[from + 4],
          d[from + 1] << 8 | d[from + 2],
          d[from + 5],
          orientation,
          adobe,
        );
      }
    }
    return null;
  }

  /// The parts before the picture data: marker, start and end of contents.
  static Iterable<(int, int, int)> _parts(Uint8List d) sync* {
    var i = 2;
    while (i + 3 < d.length) {
      if (d[i] != 0xff) return;
      final m = d[i + 1];
      if (m == 0xff) {
        i++;
        continue;
      }
      if (m == 0xda || m == 0xd9) return;
      final n = d[i + 2] << 8 | d[i + 3];
      if (n < 2 || i + 2 + n > d.length) return;
      yield (m, i + 4, i + 2 + n);
      i += 2 + n;
    }
  }

  static int? _orientation(Uint8List e) {
    if (e.length < 14 || e[0] != 0x45 || e[1] != 0x78 || e[2] != 0x69) {
      return null;
    }
    final t = ByteData.sublistView(e, 6);
    final order = t.getUint16(0) == 0x4949 ? Endian.little : Endian.big;
    final at = t.getUint32(4, order);
    if (at + 2 > t.lengthInBytes) return null;
    final n = t.getUint16(at, order);
    for (var i = 0; i < n; i++) {
      final p = at + 2 + i * 12;
      if (p + 12 > t.lengthInBytes) return null;
      if (t.getUint16(p, order) == 0x0112) {
        final v = t.getUint16(p + 8, order);
        return v >= 1 && v <= 8 ? v : null;
      }
    }
    return null;
  }

  /// [d] without what the camera wrote about it (place, time, thumbnail,
  /// make): the picture itself isn't touched. Colour information stays; so does
  /// which way up it was [held] (its [orientation]), when that's given.
  static Uint8List stripped(Uint8List d, {int held = 1}) {
    final out = BytesBuilder(copy: false)..add(const [0xff, 0xd8]);
    if (held > 1) {
      out.add([
        0xff, 0xe1, 0, 34, 0x45, 0x78, 0x69, 0x66, 0, 0, // Exif
        0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1, //
        1, 0x12, 0, 3, 0, 0, 0, 1, 0, held, 0, 0, 0, 0, 0, 0,
      ]);
    }
    var rest = 2;
    for (final (m, from, to) in _parts(d)) {
      final keep =
          !(m == 0xe1 || (m >= 0xe3 && m <= 0xed) || m == 0xef || m == 0xfe);
      // The colour profile is in APP2; other APP2 (previews) goes.
      final profile = m != 0xe2 || (to - from > 11 && d[from] == 0x49);
      if (keep && profile) out.add(Uint8List.sublistView(d, from - 4, to));
      rest = to;
    }
    var end = d.length;
    // Anything glued on after the picture (a "live" photo's film) goes too.
    final last = _pictureEnd(d, rest);
    if (last > 0) end = last;
    out.add(Uint8List.sublistView(d, rest, end));
    return out.takeBytes();
  }

  static int _pictureEnd(Uint8List d, int from) {
    var i = from;
    while (i + 1 < d.length) {
      if (d[i] != 0xff) {
        i++;
        continue;
      }
      final m = d[i + 1];
      if (m == 0xd9) return i + 2;
      if (m == 0 || m == 0xff || (m >= 0xd0 && m <= 0xd7)) {
        i += m == 0xff ? 1 : 2;
        continue;
      }
      if (i + 3 >= d.length) return -1;
      i += 2 + (d[i + 2] << 8 | d[i + 3]);
    }
    return -1;
  }
}

/// Writes a JPEG. [quality] 1 to 100; colour is stored at half detail below
/// 90, as cameras do; [gray] leaves the colour out; [dpi] is written in it.
/// Two passes, so the codes fit the picture (some 5 to 10% smaller).
Uint8List encodeJpeg(
  Pixels p, {
  int quality = 85,
  bool gray = false,
  int? dpi,
}) => _JpegWriter(p, quality, gray, dpi).write();

class _JpegWriter {
  _JpegWriter(this.p, int quality, this.gray, this.dpi)
    : half = !gray && quality < 90 {
    final q = quality.clamp(1, 100);
    final s = q < 50 ? 5000 ~/ q : 200 - q * 2;
    for (var i = 0; i < 64; i++) {
      lum[i] = ((_lumBase[i] * s + 50) ~/ 100).clamp(1, 255);
      chr[i] = ((_chrBase[i] * s + 50) ~/ 100).clamp(1, 255);
    }
    lumScale = _scale(lum);
    chrScale = _scale(chr);
  }

  final Pixels p;
  final bool gray;
  final bool half;
  final int? dpi;
  final lum = Uint8List(64), chr = Uint8List(64);
  late final Float64List lumScale, chrScale;

  static const _lumBase = [
    16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, //
    14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62,
    18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92,
    49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99,
  ];
  static const _chrBase = [
    17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, //
    24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
  ];
  static const _zigzag = [
    0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, //
    12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
  ];

  /// What the fast transform's results are divided by, per place.
  static Float64List _scale(Uint8List table) {
    const f = [
      1.0, 1.387039845, 1.306562965, 1.175875602, //
      1.0, 0.785694958, 0.541196100, 0.275899379,
    ];
    return Float64List.fromList([
      for (var i = 0; i < 64; i++) 1 / (table[i] * f[i >> 3] * f[i & 7] * 8),
    ]);
  }

  /// Codes and values, in order: (symbol, extra bits, how many), one int
  /// each: symbol << 20 | count << 16 | bits.
  var _codes = Int32List(1 << 16);
  int _used = 0;

  void _put(int table, int symbol, int size, int bits) {
    if (_used == _codes.length) {
      _codes = Int32List(_codes.length * 2)..setAll(0, _codes);
    }
    _codes[_used++] = table << 28 | symbol << 20 | size << 16 | bits;
    _counts[table][symbol]++;
  }

  final _counts = [for (var i = 0; i < 4; i++) Int32List(257)];
  final _block = Float64List(64);

  Uint8List write() {
    final w = p.width, h = p.height, d = p.rgba;
    final step = half ? 16 : 8;
    // The colours of one square, 16 x 16 at most.
    final y = Float64List(256), cb = Float64List(256), cr = Float64List(256);
    var lastY = 0, lastB = 0, lastR = 0;
    for (var top = 0; top < h; top += step) {
      for (var left = 0; left < w; left += step) {
        for (var j = 0; j < step; j++) {
          final row = math.min(top + j, h - 1) * w;
          for (var i = 0; i < step; i++) {
            final column = math.min(left + i, w - 1);
            final s = (row + column) * 4;
            final r = d[s], g = d[s + 1], b = d[s + 2];
            final o = j * 16 + i;
            y[o] = .299 * r + .587 * g + .114 * b - 128;
            if (gray) continue;
            cb[o] = -.168736 * r - .331264 * g + .5 * b;
            cr[o] = .5 * r - .418688 * g - .081312 * b;
          }
        }
        if (half) {
          for (final o in const [0, 8, 128, 136]) {
            _copy(y, o);
            lastY = _one(lumScale, 0, lastY);
          }
          _copyHalf(cb);
          lastB = _one(chrScale, 2, lastB);
          _copyHalf(cr);
          lastR = _one(chrScale, 2, lastR);
        } else {
          _copy(y, 0);
          lastY = _one(lumScale, 0, lastY);
          if (gray) continue;
          _copy(cb, 0);
          lastB = _one(chrScale, 2, lastB);
          _copy(cr, 0);
          lastR = _one(chrScale, 2, lastR);
        }
      }
    }
    return _file();
  }

  void _copy(Float64List from, int o) {
    for (var j = 0; j < 8; j++) {
      for (var i = 0; i < 8; i++) {
        _block[j * 8 + i] = from[o + j * 16 + i];
      }
    }
  }

  void _copyHalf(Float64List from) {
    for (var j = 0; j < 8; j++) {
      for (var i = 0; i < 8; i++) {
        final o = j * 32 + i * 2;
        _block[j * 8 + i] =
            (from[o] + from[o + 1] + from[o + 16] + from[o + 17]) / 4;
      }
    }
  }

  static int _size(int v) {
    var a = v.abs(), n = 0;
    while (a > 0) {
      a >>= 1;
      n++;
    }
    return n;
  }

  /// Transforms the block and notes its codes; gives its first value.
  int _one(Float64List scale, int table, int last) {
    final b = _block;
    for (var i = 0; i < 64; i += 8) {
      _dct(b, i, 1);
    }
    for (var i = 0; i < 8; i++) {
      _dct(b, i, 8);
    }
    final dc = (b[0] * scale[0]).round();
    final diff = dc - last;
    var n = _size(diff);
    _put(table, n, n, diff < 0 ? diff + (1 << n) - 1 : diff);
    var zeros = 0;
    for (var k = 1; k < 64; k++) {
      final z = _zigzag[k];
      final v = (b[z] * scale[z]).round();
      if (v == 0) {
        zeros++;
        continue;
      }
      while (zeros > 15) {
        _put(table + 1, 0xf0, 0, 0);
        zeros -= 16;
      }
      n = _size(v);
      _put(table + 1, zeros << 4 | n, n, v < 0 ? v + (1 << n) - 1 : v);
      zeros = 0;
    }
    if (zeros > 0) _put(table + 1, 0, 0, 0);
    return dc;
  }

  /// The AAN fast cosine transform on 8 values, [s] apart.
  static void _dct(Float64List d, int o, int s) {
    final a0 = d[o], a1 = d[o + s], a2 = d[o + 2 * s], a3 = d[o + 3 * s];
    final a4 = d[o + 4 * s], a5 = d[o + 5 * s], a6 = d[o + 6 * s];
    final a7 = d[o + 7 * s];
    final t0 = a0 + a7, t7 = a0 - a7, t1 = a1 + a6, t6 = a1 - a6;
    final t2 = a2 + a5, t5 = a2 - a5, t3 = a3 + a4, t4 = a3 - a4;
    var t10 = t0 + t3, t13 = t0 - t3, t11 = t1 + t2, t12 = t1 - t2;
    d[o] = t10 + t11;
    d[o + 4 * s] = t10 - t11;
    final z1 = (t12 + t13) * 0.707106781;
    d[o + 2 * s] = t13 + z1;
    d[o + 6 * s] = t13 - z1;
    t10 = t4 + t5;
    t11 = t5 + t6;
    t12 = t6 + t7;
    final z5 = (t10 - t12) * 0.382683433;
    final z2 = 0.541196100 * t10 + z5;
    final z4 = 1.306562965 * t12 + z5;
    final z3 = t11 * 0.707106781;
    final z11 = t7 + z3, z13 = t7 - z3;
    d[o + 5 * s] = z13 + z2;
    d[o + 3 * s] = z13 - z2;
    d[o + s] = z11 + z4;
    d[o + 7 * s] = z11 - z4;
  }

  /// Code lengths that fit [counts] (JPEG annex K.2), then the codes.
  static (List<int>, List<int>, Int32List) _fit(Int32List counts) {
    final freq = Int32List.fromList(counts)..[256] = 1;
    final size = Int32List(257);
    final others = List.filled(257, -1);
    while (true) {
      var c1 = -1, c2 = -1;
      for (var i = 0; i <= 256; i++) {
        if (freq[i] == 0) continue;
        if (c1 < 0 || freq[i] <= freq[c1]) {
          c2 = c1;
          c1 = i;
        } else if (c2 < 0 || freq[i] <= freq[c2]) {
          c2 = i;
        }
      }
      if (c2 < 0) break;
      freq[c1] += freq[c2];
      freq[c2] = 0;
      size[c1]++;
      while (others[c1] >= 0) {
        c1 = others[c1];
        size[c1]++;
      }
      others[c1] = c2;
      size[c2]++;
      while (others[c2] >= 0) {
        c2 = others[c2];
        size[c2]++;
      }
    }
    final bits = List.filled(300, 0);
    for (var i = 0; i <= 256; i++) {
      if (size[i] > 0) bits[size[i]]++;
    }
    for (var i = 299; i > 16; i--) {
      while (bits[i] > 0) {
        var j = i - 2;
        while (bits[j] == 0) {
          j--;
        }
        bits[i] -= 2;
        bits[i - 1]++;
        bits[j + 1] += 2;
        bits[j]--;
      }
    }
    var i = 16;
    while (bits[i] == 0) {
      i--;
    }
    bits[i]--; // The spare code: no code is all ones.
    final symbols = <int>[
      for (var n = 1; n < 300; n++)
        for (var s = 0; s < 256; s++)
          if (size[s] == n) s,
    ];
    final codes = Int32List(256);
    var code = 0, k = 0;
    for (var n = 1; n <= 16; n++) {
      for (var j = 0; j < bits[n]; j++) {
        codes[symbols[k++]] = n << 16 | code++;
      }
      code <<= 1;
    }
    return (bits.sublist(1, 17), symbols, codes);
  }

  Uint8List _file() {
    final out = BytesBuilder(copy: false);
    void part(int marker, List<int> body) => out
      ..add([0xff, marker, (body.length + 2) >> 8, (body.length + 2) & 255])
      ..add(body);
    out.add(const [0xff, 0xd8]);
    final density = dpi ?? 72;
    part(0xe0, [
      0x4a, 0x46, 0x49, 0x46, 0, 1, 1, 1, //
      density >> 8, density & 255, density >> 8, density & 255, 0, 0,
    ]);
    part(0xdb, [
      0, for (final z in _zigzag) lum[z], //
      if (!gray) ...[1, for (final z in _zigzag) chr[z]],
    ]);
    part(0xc0, [
      8, p.height >> 8, p.height & 255, p.width >> 8, p.width & 255, //
      gray ? 1 : 3,
      1, half ? 0x22 : 0x11, 0,
      if (!gray) ...[2, 0x11, 1, 3, 0x11, 1],
    ]);
    final fitted = [for (var i = 0; i < (gray ? 2 : 4); i++) _fit(_counts[i])];
    for (var i = 0; i < fitted.length; i++) {
      part(0xc4, [
        const [0x00, 0x10, 0x01, 0x11][i],
        ...fitted[i].$1,
        ...fitted[i].$2,
      ]);
    }
    part(0xda, [
      gray ? 1 : 3, 1, 0x00, if (!gray) ...[2, 0x11, 3, 0x11], //
      0, 63, 0,
    ]);
    var body = Uint8List(math.max(1024, _used));
    var at = 0, bits = 0, count = 0;
    void push(int v, int n) {
      bits = bits << n | v;
      count += n;
      while (count >= 8) {
        if (at + 2 > body.length) {
          body = Uint8List(body.length * 2)..setAll(0, body);
        }
        final b = (bits >> (count - 8)) & 255;
        body[at++] = b;
        if (b == 255) body[at++] = 0;
        count -= 8;
        bits &= (1 << count) - 1;
      }
    }

    for (var i = 0; i < _used; i++) {
      final c = _codes[i];
      final code = fitted[c >> 28 & 3].$3[c >> 20 & 255];
      push(code & 0xffff, code >> 16);
      final n = c >> 16 & 15;
      if (n > 0) push(c & 0xffff, n);
    }
    if (count > 0) push((1 << (8 - count)) - 1, 8 - count);
    out
      ..add(Uint8List.sublistView(body, 0, at))
      ..add(const [0xff, 0xd9]);
    return out.takeBytes();
  }
}
