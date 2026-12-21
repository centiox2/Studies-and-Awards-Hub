import 'dart:math' as math;
import 'dart:typed_data';

/// A small baseline JPEG encoder (8-bit, YCbCr 4:4:4, the standard
/// Huffman tables) for profile photos: Flutter itself only writes PNG, and
/// a PNG photo is several times bigger. Made for small pictures (a few
/// hundred pixels across); it's plain, not fast.
///
/// [rgba] is [width] × [height] pixels, 4 bytes each (alpha is ignored:
/// draw on a background first). [quality] is 1–100.
Uint8List encodeJpeg(
  Uint8List rgba,
  int width,
  int height, {
  int quality = 85,
}) {
  if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
    throw ArgumentError('rgba must hold width × height × 4 bytes');
  }
  return _JpegWriter(quality.clamp(1, 100)).encode(rgba, width, height);
}

const _zigZag = <int>[
  0, 1, 5, 6, 14, 15, 27, 28, 2, 4, 7, 13, 16, 26, 29, 42, //
  3, 8, 12, 17, 25, 30, 41, 43, 9, 11, 18, 24, 31, 40, 44, 53,
  10, 19, 23, 32, 39, 45, 52, 54, 20, 22, 33, 38, 46, 51, 55, 60,
  21, 34, 37, 47, 50, 56, 59, 61, 35, 36, 48, 49, 57, 58, 62, 63,
];

// The example tables of the JPEG standard (Annex K), in row order.
const _lumaQuant = <int>[
  16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, //
  14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62,
  18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92,
  49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99,
];
const _chromaQuant = <int>[
  17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, //
  24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99,
  99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
  99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
];

// Huffman tables (Annex K.3): how many codes of each length 1–16, then
// the symbols.
const _dcLumaCounts = <int>[0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0];
const _dcChromaCounts = <int>[0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0];
const _dcValues = <int>[0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
const _acLumaCounts = <int>[
  0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7d, //
];
const _acLumaValues = <int>[
  0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, //
  0x13, 0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xa1, 0x08,
  0x23, 0x42, 0xb1, 0xc1, 0x15, 0x52, 0xd1, 0xf0, 0x24, 0x33, 0x62, 0x72,
  0x82, 0x09, 0x0a, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x25, 0x26, 0x27, 0x28,
  0x29, 0x2a, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45,
  0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59,
  0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75,
  0x76, 0x77, 0x78, 0x79, 0x7a, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89,
  0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3,
  0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6,
  0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9,
  0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2,
  0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf1, 0xf2, 0xf3, 0xf4,
  0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa,
];
const _acChromaCounts = <int>[
  0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77, //
];
const _acChromaValues = <int>[
  0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, //
  0x51, 0x07, 0x61, 0x71, 0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91,
  0xa1, 0xb1, 0xc1, 0x09, 0x23, 0x33, 0x52, 0xf0, 0x15, 0x62, 0x72, 0xd1,
  0x0a, 0x16, 0x24, 0x34, 0xe1, 0x25, 0xf1, 0x17, 0x18, 0x19, 0x1a, 0x26,
  0x27, 0x28, 0x29, 0x2a, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44,
  0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
  0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74,
  0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
  0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a,
  0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4,
  0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7,
  0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda,
  0xe2, 0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf2, 0xf3, 0xf4,
  0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa,
];

/// Symbol → (code, length) for a Huffman table.
class _Huffman {
  _Huffman(List<int> counts, List<int> values) {
    var code = 0;
    var at = 0;
    for (var length = 1; length <= 16; length++) {
      for (var i = 0; i < counts[length - 1]; i++) {
        codes[values[at]] = code;
        lengths[values[at]] = length;
        at++;
        code++;
      }
      code <<= 1;
    }
  }

  final codes = Int32List(256);
  final lengths = Int32List(256);
}

/// cos table: C(u)/2 · cos((2x + 1)uπ/16).
final List<Float64List> _cos = [
  for (var u = 0; u < 8; u++)
    Float64List.fromList([
      for (var x = 0; x < 8; x++)
        (u == 0 ? math.sqrt1_2 : 1.0) /
            2 *
            math.cos((2 * x + 1) * u * math.pi / 16),
    ]),
];

class _JpegWriter {
  _JpegWriter(int quality) {
    final scale = quality < 50 ? 5000 ~/ quality : 200 - quality * 2;
    for (var i = 0; i < 64; i++) {
      _lumaQ[i] = ((_lumaQuant[i] * scale + 50) ~/ 100).clamp(1, 255);
      _chromaQ[i] = ((_chromaQuant[i] * scale + 50) ~/ 100).clamp(1, 255);
    }
  }

  final _lumaQ = Int32List(64);
  final _chromaQ = Int32List(64);
  final _dcLuma = _Huffman(_dcLumaCounts, _dcValues);
  final _dcChroma = _Huffman(_dcChromaCounts, _dcValues);
  final _acLuma = _Huffman(_acLumaCounts, _acLumaValues);
  final _acChroma = _Huffman(_acChromaCounts, _acChromaValues);

  final _out = BytesBuilder(copy: false);
  int _bitBuffer = 0;
  int _bitCount = 0;

  void _byte(int b) => _out.addByte(b & 0xff);
  void _word(int w) {
    _byte(w >> 8);
    _byte(w);
  }

  void _bits(int code, int length) {
    for (var i = length - 1; i >= 0; i--) {
      _bitBuffer = (_bitBuffer << 1) | ((code >> i) & 1);
      _bitCount++;
      if (_bitCount == 8) {
        _byte(_bitBuffer);
        // A 0xFF in the data is followed by 0x00.
        if (_bitBuffer == 0xff) _byte(0);
        _bitBuffer = 0;
        _bitCount = 0;
      }
    }
  }

  void _flushBits() {
    if (_bitCount > 0) _bits((1 << (8 - _bitCount)) - 1, 8 - _bitCount);
  }

  void _headers(int width, int height) {
    _word(0xffd8); // start of image
    // JFIF.
    _word(0xffe0);
    _word(16);
    for (final c in 'JFIF'.codeUnits) {
      _byte(c);
    }
    _byte(0);
    _byte(1);
    _byte(1);
    _byte(0);
    _word(1);
    _word(1);
    _byte(0);
    _byte(0);
    // Quantisation tables, in zig-zag order.
    _word(0xffdb);
    _word(132);
    for (final (id, table) in [(0, _lumaQ), (1, _chromaQ)]) {
      _byte(id);
      final zz = Int32List(64);
      for (var i = 0; i < 64; i++) {
        zz[_zigZag[i]] = table[i];
      }
      for (final v in zz) {
        _byte(v);
      }
    }
    // Baseline frame: three components, no subsampling.
    _word(0xffc0);
    _word(17);
    _byte(8);
    _word(height);
    _word(width);
    _byte(3);
    for (final (id, table) in [(1, 0), (2, 1), (3, 1)]) {
      _byte(id);
      _byte(0x11);
      _byte(table);
    }
    // Huffman tables.
    _word(0xffc4);
    _word(418);
    for (final (id, counts, values) in [
      (0x00, _dcLumaCounts, _dcValues),
      (0x10, _acLumaCounts, _acLumaValues),
      (0x01, _dcChromaCounts, _dcValues),
      (0x11, _acChromaCounts, _acChromaValues),
    ]) {
      _byte(id);
      for (final c in counts) {
        _byte(c);
      }
      for (final v in values) {
        _byte(v);
      }
    }
    // Start of scan.
    _word(0xffda);
    _word(12);
    _byte(3);
    for (final (id, tables) in [(1, 0x00), (2, 0x11), (3, 0x11)]) {
      _byte(id);
      _byte(tables);
    }
    _byte(0);
    _byte(63);
    _byte(0);
  }

  static int _category(int v) {
    var a = v.abs();
    var n = 0;
    while (a > 0) {
      n++;
      a >>= 1;
    }
    return n;
  }

  final _block = Float64List(64);
  final _rows = Float64List(64);
  final _coefficients = Int32List(64);

  /// Transforms, quantises and writes one 8 × 8 block; its DC back.
  int _encodeBlock(Int32List q, int previousDc, _Huffman dc, _Huffman ac) {
    // The DCT, along the rows then down the columns.
    for (var y = 0; y < 8; y++) {
      for (var u = 0; u < 8; u++) {
        final c = _cos[u];
        var s = 0.0;
        for (var x = 0; x < 8; x++) {
          s += c[x] * _block[y * 8 + x];
        }
        _rows[y * 8 + u] = s;
      }
    }
    for (var v = 0; v < 8; v++) {
      final c = _cos[v];
      for (var u = 0; u < 8; u++) {
        var s = 0.0;
        for (var y = 0; y < 8; y++) {
          s += c[y] * _rows[y * 8 + u];
        }
        _coefficients[_zigZag[v * 8 + u]] = (s / q[v * 8 + u]).round();
      }
    }
    // DC: the difference from the last block's.
    final diff = _coefficients[0] - previousDc;
    final dcCat = _category(diff);
    _bits(dc.codes[dcCat], dc.lengths[dcCat]);
    if (dcCat > 0) {
      _bits(diff < 0 ? diff + (1 << dcCat) - 1 : diff, dcCat);
    }
    // AC: runs of zeros and the values.
    var last = 63;
    while (last > 0 && _coefficients[last] == 0) {
      last--;
    }
    var run = 0;
    for (var i = 1; i <= last; i++) {
      final v = _coefficients[i];
      if (v == 0) {
        run++;
        continue;
      }
      while (run >= 16) {
        _bits(ac.codes[0xf0], ac.lengths[0xf0]);
        run -= 16;
      }
      final cat = _category(v);
      final symbol = (run << 4) | cat;
      _bits(ac.codes[symbol], ac.lengths[symbol]);
      _bits(v < 0 ? v + (1 << cat) - 1 : v, cat);
      run = 0;
    }
    if (last < 63) _bits(ac.codes[0], ac.lengths[0]); // end of block
    return _coefficients[0];
  }

  Uint8List encode(Uint8List rgba, int width, int height) {
    _headers(width, height);
    var dcY = 0;
    var dcCb = 0;
    var dcCr = 0;
    final ys = Float64List(64);
    final cbs = Float64List(64);
    final crs = Float64List(64);
    for (var by = 0; by < height; by += 8) {
      for (var bx = 0; bx < width; bx += 8) {
        for (var y = 0; y < 8; y++) {
          // Past the edge: the last row or column again.
          final py = math.min(by + y, height - 1);
          for (var x = 0; x < 8; x++) {
            final px = math.min(bx + x, width - 1);
            final p = (py * width + px) * 4;
            final r = rgba[p].toDouble();
            final g = rgba[p + 1].toDouble();
            final b = rgba[p + 2].toDouble();
            final i = y * 8 + x;
            ys[i] = 0.299 * r + 0.587 * g + 0.114 * b - 128;
            cbs[i] = -0.168736 * r - 0.331264 * g + 0.5 * b;
            crs[i] = 0.5 * r - 0.418688 * g - 0.081312 * b;
          }
        }
        _block.setAll(0, ys);
        dcY = _encodeBlock(_lumaQ, dcY, _dcLuma, _acLuma);
        _block.setAll(0, cbs);
        dcCb = _encodeBlock(_chromaQ, dcCb, _dcChroma, _acChroma);
        _block.setAll(0, crs);
        dcCr = _encodeBlock(_chromaQ, dcCr, _dcChroma, _acChroma);
      }
    }
    _flushBits();
    _word(0xffd9); // end of image
    return _out.takeBytes();
  }
}
