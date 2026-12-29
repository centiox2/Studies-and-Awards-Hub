import 'dart:math' as math;
import 'dart:typed_data';

/// A TrueType font: how wide its letters are, and a small copy with only
/// the letters used, for a PDF.
class Ttf {
  Ttf._(this._d, this._tables, this.family, this.bold, this.italic);

  /// The font in [bytes] (the [index]th of a collection), or null when it
  /// isn't one this can use: damaged, without TrueType outlines, or not
  /// allowed in documents by its maker.
  static Ttf? read(Uint8List bytes, {int index = 0}) {
    try {
      final d = ByteData.sublistView(bytes);
      var at = 0;
      if (d.getUint32(0) == 0x74746366) {
        if (index >= d.getUint32(8)) return null;
        at = d.getUint32(12 + 4 * index);
      } else if (index > 0) {
        return null;
      }
      final tables = _tablesAt(d, at);
      for (final t in [
        'head',
        'hhea',
        'hmtx',
        'maxp',
        'cmap',
        'glyf',
        'loca',
      ]) {
        if (!tables.containsKey(t)) return null;
      }
      final f = Ttf._(
        d,
        tables,
        nameIn(d, tables) ?? 'Font',
        _style(d, tables) & 1 != 0,
        _style(d, tables) & 2 != 0,
      );
      f._measure();
      return f.mayEmbed ? f : null;
    } on RangeError {
      return null;
    }
  }

  static Map<String, (int, int)> _tablesAt(ByteData d, int at) {
    final n = d.getUint16(at + 4);
    final out = <String, (int, int)>{};
    for (var i = 0; i < n && i < 100; i++) {
      final o = at + 12 + 16 * i;
      out[String.fromCharCodes([
        for (var k = 0; k < 4; k++) d.getUint8(o + k),
      ])] = (
        d.getUint32(o + 8),
        d.getUint32(o + 12),
      );
    }
    return out;
  }

  static int _style(ByteData d, Map<String, (int, int)> t) {
    final head = t['head'];
    return head == null ? 0 : d.getUint16(head.$1 + 44);
  }

  /// The family name ("Times New Roman").
  static String? nameIn(ByteData d, Map<String, (int, int)> tables) {
    final t = tables['name'];
    if (t == null) return null;
    final at = t.$1;
    final n = d.getUint16(at + 2);
    final text = at + d.getUint16(at + 4);
    String? best;
    for (var i = 0; i < n; i++) {
      final o = at + 6 + 12 * i;
      final platform = d.getUint16(o), language = d.getUint16(o + 4);
      if (d.getUint16(o + 6) != 1) continue;
      final length = d.getUint16(o + 8), from = text + d.getUint16(o + 10);
      if (platform == 3 && (language == 0x409 || best == null)) {
        best = String.fromCharCodes([
          for (var k = 0; k + 1 < length; k += 2) d.getUint16(from + k),
        ]);
        if (language == 0x409) return best;
      }
    }
    return best;
  }

  final ByteData _d;
  final Map<String, (int, int)> _tables;
  final String family;
  final bool bold;
  final bool italic;

  late final int unitsPerEm;
  late final int glyphs;
  late final int _wideCount;
  late final bool _longLoca;
  late final List<double> box;

  /// Heights over and under the line, as parts of the size, the way Word
  /// reckons a line.
  late final double ascent;
  late final double descent;
  late final double gap;

  /// Real top and bottom, for the PDF.
  late final double hheaAscent;
  late final double hheaDescent;
  late final double underlinePosition;
  late final double underlineThickness;
  late final int weight;
  late final int _fsType;
  late final CharMap letters;
  double capHeight = .7;

  bool get mayEmbed => _fsType & 0xf != 2 && _fsType & 0x200 == 0;

  int _at(String table) => _tables[table]!.$1;

  void _measure() {
    final d = _d;
    final head = _at('head'), hhea = _at('hhea');
    unitsPerEm = math.max(16, d.getUint16(head + 18));
    box = [
      for (var i = 0; i < 4; i++) d.getInt16(head + 36 + 2 * i) / unitsPerEm,
    ];
    _longLoca = d.getInt16(head + 50) != 0;
    glyphs = d.getUint16(_at('maxp') + 4);
    _wideCount = math.max(1, d.getUint16(hhea + 34));
    hheaAscent = d.getInt16(hhea + 4) / unitsPerEm;
    hheaDescent = -d.getInt16(hhea + 6) / unitsPerEm;
    final hheaGap = d.getInt16(hhea + 8) / unitsPerEm;
    var up = hheaAscent, down = hheaDescent, space = math.max(0.0, hheaGap);
    var heavy = bold ? 700 : 400, type = 0;
    if (_tables['OS/2'] case (final o, final size)?) {
      heavy = d.getUint16(o + 4);
      type = d.getUint16(o + 8);
      if (size >= 78) {
        final winUp = d.getUint16(o + 74) / unitsPerEm;
        final winDown = d.getUint16(o + 76) / unitsPerEm;
        if (d.getUint16(o + 62) & 0x80 != 0) {
          up = d.getInt16(o + 68) / unitsPerEm;
          down = -d.getInt16(o + 70) / unitsPerEm;
          space = math.max(0, d.getInt16(o + 72) / unitsPerEm);
        } else if (winUp + winDown > 0) {
          space = math.max(
            0,
            hheaGap - ((winUp + winDown) - (hheaAscent + hheaDescent)),
          );
          up = winUp;
          down = winDown;
        }
        if (size >= 90 && d.getUint16(o) >= 2) {
          final cap = d.getInt16(o + 88) / unitsPerEm;
          if (cap > .3 && cap < 1.2) capHeight = cap;
        }
      }
    }
    ascent = up;
    descent = down;
    gap = space;
    weight = heavy;
    _fsType = type;
    var under = -.1, thick = .05;
    if (_tables['post'] case (final p, final size)? when size >= 12) {
      under = d.getInt16(p + 8) / unitsPerEm;
      thick = d.getInt16(p + 10) / unitsPerEm;
    }
    underlinePosition = under == 0 ? -.1 : under;
    underlineThickness = thick <= 0 ? .05 : thick;
    letters = CharMap(d, _at('cmap'), glyphs);
  }

  /// The glyph for [char]; 0 when the font has none.
  int glyph(int char) => letters.glyph(char);

  /// How wide glyph [g] is, as a part of the size.
  double width(int g) {
    final at = _at('hmtx');
    return _d.getUint16(at + 4 * math.min(g, _wideCount - 1)) / unitsPerEm;
  }

  (int, int) _outline(int g) {
    final loca = _at('loca');
    return _longLoca
        ? (_d.getUint32(loca + 4 * g), _d.getUint32(loca + 4 * g + 4))
        : (_d.getUint16(loca + 2 * g) * 2, _d.getUint16(loca + 2 * g + 2) * 2);
  }

  /// A copy with only the [used] glyphs, which keep their numbers.
  Uint8List subset(Set<int> used) {
    final keep = {0, ...used.where((g) => g < glyphs)};
    final glyf = _at('glyf'), end = glyf + _tables['glyf']!.$2;
    // Letters like é point at e and the accent.
    final queue = keep.toList();
    while (queue.isNotEmpty) {
      final (from, to) = _outline(queue.removeLast());
      if (to <= from || glyf + to > end) continue;
      var o = glyf + from;
      if (_d.getInt16(o) >= 0) continue;
      o += 10;
      while (true) {
        final flags = _d.getUint16(o), part = _d.getUint16(o + 2);
        if (part < glyphs && keep.add(part)) queue.add(part);
        if (flags & 0x20 == 0) break;
        o += 4 + (flags & 1 != 0 ? 4 : 2);
        if (flags & 8 != 0) o += 2;
        if (flags & 0x40 != 0) o += 4;
        if (flags & 0x80 != 0) o += 8;
      }
    }
    final outlines = BytesBuilder(copy: false);
    final loca = ByteData(4 * (glyphs + 1));
    for (var g = 0; g < glyphs; g++) {
      loca.setUint32(4 * g, outlines.length);
      if (!keep.contains(g)) continue;
      final (from, to) = _outline(g);
      if (to <= from || glyf + to > end) continue;
      outlines.add(_bytes(glyf + from, to - from));
      while (outlines.length % 4 != 0) {
        outlines.addByte(0);
      }
    }
    loca.setUint32(4 * glyphs, outlines.length);
    final head = Uint8List.fromList(
      _bytes(_at('head'), math.max(54, _tables['head']!.$2)),
    );
    ByteData.sublistView(head)
      ..setUint32(8, 0)
      ..setInt16(50, 1);
    return _write({
      for (final t in ['cvt ', 'fpgm', 'prep', 'hhea', 'hmtx', 'maxp'])
        if (_tables[t] case (final at, final n)?) t: _bytes(at, n),
      'head': head,
      'loca': loca.buffer.asUint8List(),
      'glyf': outlines.takeBytes(),
    });
  }

  Uint8List _bytes(int at, int n) => Uint8List.sublistView(_d, at, at + n);

  static Uint8List _write(Map<String, Uint8List> tables) {
    final names = tables.keys.toList()..sort();
    final n = names.length;
    final power = math.pow(2, (math.log(n) / math.ln2).floor()).toInt();
    var size = 12 + 16 * n;
    final starts = <int>[];
    for (final t in names) {
      starts.add(size);
      size += (tables[t]!.length + 3) & ~3;
    }
    final out = Uint8List(size), d = ByteData.sublistView(out);
    d
      ..setUint32(0, 0x00010000)
      ..setUint16(4, n)
      ..setUint16(6, power * 16)
      ..setUint16(8, (math.log(power) / math.ln2).round())
      ..setUint16(10, (n - power) * 16);
    for (var i = 0; i < n; i++) {
      final t = tables[names[i]]!;
      out.setAll(starts[i], t);
      var sum = 0;
      for (var o = starts[i]; o < starts[i] + ((t.length + 3) & ~3); o += 4) {
        sum = (sum + d.getUint32(o)) & 0xffffffff;
      }
      for (var k = 0; k < 4; k++) {
        d.setUint8(12 + 16 * i + k, names[i].codeUnitAt(k));
      }
      d
        ..setUint32(12 + 16 * i + 4, sum)
        ..setUint32(12 + 16 * i + 8, starts[i])
        ..setUint32(12 + 16 * i + 12, t.length);
    }
    return out;
  }
}

/// Which glyph a font has for each letter.
class CharMap {
  CharMap(this._d, int at, this.glyphs) {
    final n = _d.getUint16(at + 2);
    for (var i = 0; i < n; i++) {
      final platform = _d.getUint16(at + 4 + 8 * i);
      final encoding = _d.getUint16(at + 6 + 8 * i);
      final o = at + _d.getUint32(at + 8 + 8 * i);
      final format = _d.getUint16(o);
      if (format == 12) _map12 = o;
      if (format == 4 && (platform == 3 || platform == 0)) {
        if (_map4 < 0 || platform == 3) _map4 = o;
        if (platform == 3 && encoding == 0) _symbol = true;
      }
    }
  }

  /// Only this part of the font in [bytes], so the rest can be let go.
  static CharMap? of(Uint8List bytes) {
    try {
      final d = ByteData.sublistView(bytes);
      final tables = Ttf._tablesAt(d, 0);
      final (at, size) = tables['cmap']!;
      return CharMap(
        ByteData.sublistView(bytes.sublist(at, at + size)),
        0,
        d.getUint16(tables['maxp']!.$1 + 4),
      );
    } on RangeError {
      return null;
    }
  }

  final ByteData _d;
  final int glyphs;
  int _map12 = -1, _map4 = -1;
  bool _symbol = false;

  final _glyphOf = <int, int>{};

  /// The glyph for [char]; 0 when the font has none.
  int glyph(int char) => _glyphOf[char] ??= _lookUp(char);

  /// The letter each glyph is of, as far as the font says.
  Map<int, int> backwards() {
    final out = <int, int>{};
    for (var c = 32; c < 0x10000; c++) {
      final g = _lookUp(c);
      if (g != 0) out.putIfAbsent(g, () => c);
    }
    return out;
  }

  int _lookUp(int char) {
    try {
      var g = _in4(char);
      if (g == 0) g = _in12(char);
      if (g == 0 && _symbol && char < 0x100) g = _in4(0xf000 + char);
      return g < glyphs ? g : 0;
    } on RangeError {
      return 0;
    }
  }

  int _in12(int char) {
    if (_map12 < 0) return 0;
    var from = 0, to = _d.getUint32(_map12 + 12) - 1;
    while (from <= to) {
      final m = (from + to) >> 1, o = _map12 + 16 + 12 * m;
      if (char < _d.getUint32(o)) {
        to = m - 1;
      } else if (char > _d.getUint32(o + 4)) {
        from = m + 1;
      } else {
        return _d.getUint32(o + 8) + char - _d.getUint32(o);
      }
    }
    return 0;
  }

  int _in4(int char) {
    if (_map4 < 0 || char > 0xffff) return 0;
    final o = _map4, twice = _d.getUint16(o + 6), n = twice ~/ 2;
    var from = 0, to = n - 1;
    while (from < to) {
      final m = (from + to) >> 1;
      _d.getUint16(o + 14 + 2 * m) < char ? from = m + 1 : to = m;
    }
    final starts = o + 16 + twice;
    final start = _d.getUint16(starts + 2 * from);
    if (char < start || char > _d.getUint16(o + 14 + 2 * from)) return 0;
    final delta = _d.getUint16(starts + twice + 2 * from);
    final rangeAt = starts + 2 * twice + 2 * from;
    final range = _d.getUint16(rangeAt);
    if (range == 0) return (char + delta) & 0xffff;
    final g = _d.getUint16(rangeAt + range + 2 * (char - start));
    return g == 0 ? 0 : (g + delta) & 0xffff;
  }
}

/// A font of this computer, its file not read yet.
class InstalledFont {
  const InstalledFont({
    required this.index,
    required this.bold,
    required this.italic,
    required this.weight,
    required this.read,
    required this.letters,
  });

  /// Which one of its file.
  final int index;
  final bool bold;
  final bool italic;
  final int weight;

  /// The whole file, or null when it can't be read.
  final Uint8List? Function() read;

  /// Only which letters it has.
  final CharMap? Function() letters;
}
