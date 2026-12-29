import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'deflate.dart';
import 'jpeg.dart';

/// What a file is, by looking inside it (its name can be wrong).
enum FileKind {
  jpeg,
  png,
  webp,
  gif,
  bmp,
  heic,
  tiff,
  pdf,
  word,
  oldWord,

  /// Excel (.xlsx), or a table as plain text (.csv).
  sheet,
  csv,
  oldSheet,
  other;

  bool get table => this == sheet || this == csv;

  bool get picture =>
      this == jpeg ||
      this == png ||
      this == webp ||
      this == gif ||
      this == bmp ||
      this == heic ||
      this == tiff;
}

/// What [d] is. A zip file counts as Word or Excel by its name.
FileKind kindOfFile(Uint8List d, String name) {
  bool at(int i, List<int> b) {
    if (d.length < i + b.length) return false;
    for (var k = 0; k < b.length; k++) {
      if (d[i + k] != b[k]) return false;
    }
    return true;
  }

  if (at(0, const [0xff, 0xd8, 0xff])) return FileKind.jpeg;
  if (at(0, const [0x89, 0x50, 0x4e, 0x47])) return FileKind.png;
  if (at(0, const [0x47, 0x49, 0x46, 0x38])) return FileKind.gif;
  if (at(0, const [0x52, 0x49, 0x46, 0x46]) &&
      at(8, const [0x57, 0x45, 0x42, 0x50])) {
    return FileKind.webp;
  }
  if (at(4, const [0x66, 0x74, 0x79, 0x70])) {
    const brands = [
      'heic', 'heix', 'hevc', 'heim', 'heis', 'mif1', 'msf1', 'avif', //
    ];
    if (d.length >= 12 &&
        brands.contains(String.fromCharCodes(d.sublist(8, 12)))) {
      return FileKind.heic;
    }
  }
  if (at(0, const [0x49, 0x49, 0x2a, 0]) ||
      at(0, const [0x4d, 0x4d, 0, 0x2a])) {
    return FileKind.tiff;
  }
  final lower = name.toLowerCase();
  if (at(0, const [0x50, 0x4b])) {
    return lower.endsWith('.docx') ||
            lower.endsWith('.docm') ||
            lower.endsWith('.dotx')
        ? FileKind.word
        : const ['.xlsx', '.xlsm', '.xltx'].any(lower.endsWith)
        ? FileKind.sheet
        : FileKind.other;
  }
  if (at(0, const [0xd0, 0xcf, 0x11, 0xe0])) {
    // A .docx with a password is wrapped like an old .doc.
    return lower.endsWith('.docx')
        ? FileKind.word
        : lower.endsWith('.doc') || lower.endsWith('.dot')
        ? FileKind.oldWord
        : lower.endsWith('.xls') || lower.endsWith('.xlsx')
        ? FileKind.oldSheet
        : FileKind.other;
  }
  if (at(0, const [0x42, 0x4d]) && d.length > 26) return FileKind.bmp;
  for (var i = 0; i < math.min(d.length, 1024); i++) {
    if (at(i, const [0x25, 0x50, 0x44, 0x46, 0x2d])) return FileKind.pdf;
  }
  if (lower.endsWith('.doc') && at(0, const [0x7b, 0x5c, 0x72, 0x74, 0x66])) {
    return FileKind.oldWord;
  }
  if (lower.endsWith('.csv') || lower.endsWith('.tsv')) return FileKind.csv;
  return FileKind.other;
}

/// Writes a PNG; see-through parts stay so when [alpha].
Uint8List encodePng(Pixels p, {bool alpha = false, int? dpi}) {
  final gray = !alpha && p.gray && _exactGray(p);
  final step = alpha
      ? 4
      : gray
      ? 1
      : 3;
  final row = p.width * step;
  final lines = Uint8List((row + 1) * p.height);
  var before = Uint8List(row), now = Uint8List(row);
  final tries = [for (var i = 0; i < 5; i++) Uint8List(row)];
  for (var y = 0; y < p.height; y++) {
    var s = y * p.width * 4;
    for (var o = 0; o < row; o += step) {
      now[o] = p.rgba[s];
      if (!gray) {
        now[o + 1] = p.rgba[s + 1];
        now[o + 2] = p.rgba[s + 2];
        if (alpha) now[o + 3] = p.rgba[s + 3];
      }
      s += 4;
    }
    // The way of writing the line with the smallest numbers packs best.
    var best = 0, bestSum = 1 << 62;
    for (final f in const [0, 1, 2, 4]) {
      final t = tries[f];
      var sum = 0;
      for (var i = 0; i < row; i++) {
        final a = i >= step ? now[i - step] : 0;
        final b = before[i];
        final int guess;
        switch (f) {
          case 0:
            guess = 0;
          case 1:
            guess = a;
          case 2:
            guess = b;
          default:
            final c = i >= step ? before[i - step] : 0;
            final pa = (b - c).abs(), pb = (a - c).abs();
            final pc = (a + b - 2 * c).abs();
            guess = pa <= pb && pa <= pc
                ? a
                : pb <= pc
                ? b
                : c;
        }
        final v = (now[i] - guess) & 255;
        t[i] = v;
        sum += v < 128 ? v : 256 - v;
      }
      if (sum < bestSum) {
        bestSum = sum;
        best = f;
      }
    }
    final at = y * (row + 1);
    lines[at] = best;
    lines.setRange(at + 1, at + 1 + row, tries[best]);
    final swap = before;
    before = now;
    now = swap;
  }
  final out = BytesBuilder(copy: false)
    ..add(const [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]);
  void part(String name, Uint8List body) {
    final b = Uint8List(body.length + 12);
    final v = ByteData.sublistView(b)..setUint32(0, body.length);
    b.setAll(4, name.codeUnits);
    b.setAll(8, body);
    v.setUint32(
      body.length + 8,
      crc32(Uint8List.sublistView(b, 4, body.length + 8)),
    );
    out.add(b);
  }

  final head = Uint8List(13);
  ByteData.sublistView(head)
    ..setUint32(0, p.width)
    ..setUint32(4, p.height);
  head[8] = 8;
  head[9] = alpha
      ? 6
      : gray
      ? 0
      : 2;
  part('IHDR', head);
  if (dpi != null) {
    final perMetre = (dpi / .0254).round();
    final size = Uint8List(9)..[8] = 1;
    ByteData.sublistView(size)
      ..setUint32(0, perMetre)
      ..setUint32(4, perMetre);
    part('pHYs', size);
  }
  part('IDAT', deflate(lines));
  part('IEND', Uint8List(0));
  return out.takeBytes();
}

bool _exactGray(Pixels p) {
  final d = p.rgba;
  for (var i = 0; i < d.length; i += 4) {
    if (d[i] != d[i + 1] || d[i] != d[i + 2]) return false;
  }
  return true;
}

final _crcTable = Uint32List.fromList([
  for (var n = 0; n < 256; n++)
    () {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = c & 1 != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1;
      }
      return c;
    }(),
]);

int crc32(Uint8List d) {
  var c = 0xffffffff;
  for (final b in d) {
    c = _crcTable[(c ^ b) & 255] ^ (c >> 8);
  }
  return c ^ 0xffffffff;
}

/// Files put together in one .zip (not packed further: pictures and PDFs
/// already are), unless [pack] says to.
Uint8List zipOf(
  List<(String name, Uint8List bytes)> files, {
  bool Function(String name)? pack,
}) {
  final out = BytesBuilder(copy: false);
  final list = BytesBuilder(copy: false);
  final taken = <String>{};
  for (final (name, bytes) in files) {
    // Two of the same name: unpacking would keep only one.
    var own = name;
    final dot = name.lastIndexOf('.');
    for (var i = 2; !taken.add(own.toLowerCase()); i++) {
      own = dot > 0
          ? '${name.substring(0, dot)} ($i)${name.substring(dot)}'
          : '$name ($i)';
    }
    final n = utf8.encode(own);
    final crc = crc32(bytes);
    var kept = bytes;
    if (pack?.call(name) ?? false) {
      // As a zip has it: without zlib's own start and end.
      final small = deflate(bytes);
      kept = Uint8List.sublistView(small, 2, small.length - 4);
    }
    final way = identical(kept, bytes) ? 0 : 8;
    final at = out.length;
    final h = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 0x0800, Endian.little)
      ..setUint16(8, way, Endian.little)
      ..setUint16(12, 0x21, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, kept.length, Endian.little)
      ..setUint32(22, bytes.length, Endian.little)
      ..setUint16(26, n.length, Endian.little);
    out
      ..add(h.buffer.asUint8List())
      ..add(n)
      ..add(kept);
    final c = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, 0x0800, Endian.little)
      ..setUint16(10, way, Endian.little)
      ..setUint16(14, 0x21, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, kept.length, Endian.little)
      ..setUint32(24, bytes.length, Endian.little)
      ..setUint16(28, n.length, Endian.little)
      ..setUint32(42, at, Endian.little);
    list
      ..add(c.buffer.asUint8List())
      ..add(n);
  }
  final at = out.length, size = list.length;
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, files.length, Endian.little)
    ..setUint16(10, files.length, Endian.little)
    ..setUint32(12, size, Endian.little)
    ..setUint32(16, at, Endian.little);
  out
    ..add(list.takeBytes())
    ..add(end.buffer.asUint8List());
  return out.takeBytes();
}

/// A picture size portals and embassies ask for. The app sets the size; it
/// doesn't check the face or the background.
class PhotoSize {
  const PhotoSize(
    this.id,
    this.label,
    this.detail,
    this.width,
    this.height, {
    this.dpi = 300,
  });

  final String id;
  final String label;
  final String detail;
  final int width;
  final int height;
  final int dpi;
}

const photoSizes = [
  PhotoSize(
    '35x45',
    '35 × 45 mm',
    'UK, Schengen, Australia, New Zealand',
    413,
    531,
  ),
  PhotoSize('us', '2 × 2 inch', 'United States, India', 600, 600),
  PhotoSize('50x70', '50 × 70 mm', 'Canada passport and residence', 591, 827),
  PhotoSize('33x48', '33 × 48 mm', 'China', 390, 567),
];
