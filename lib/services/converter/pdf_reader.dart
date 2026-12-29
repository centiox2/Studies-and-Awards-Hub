import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'converter_problem.dart';
import 'deflate.dart';
import 'pdf_crypt.dart';
import 'pdf_objects.dart';

/// One page of a [PdfReader]: its dictionary with what it inherits.
class PdfPageInfo {
  PdfPageInfo(this.ref, this.dict, this.box, this.rotate);

  final PdfRef? ref;
  final PdfDictMap dict;

  /// The part of the page that shows: left, bottom, right, top.
  final List<double> box;

  /// 0, 90, 180 or 270, clockwise.
  final int rotate;

  /// As it's looked at, in points (1/72 inch).
  double get width => rotate % 180 == 0 ? box[2] - box[0] : box[3] - box[1];
  double get height => rotate % 180 == 0 ? box[3] - box[1] : box[2] - box[0];
}

/// Reads a PDF: its objects, its pages, and unpacked data. A file whose
/// table of contents is broken is read by looking through all of it.
class PdfReader {
  /// [password] opens a locked one; without it that's a [PdfLockedProblem].
  PdfReader(this.data, {String? password}) {
    if (_find(data, '%PDF-', 0, math.min(data.length, 2048)) < 0) {
      throw const ConverterProblem(
        'This isn’t a PDF, or it’s damaged. Download it again and retry.',
      );
    }
    var ok = false;
    try {
      _readTables();
      if (password != null) _unlock(password);
      ok = _pagesNode() != null;
    } on ConverterProblem {
      rethrow;
    } catch (_) {}
    bool shut() => trailer['Encrypt'] != null && _key == null;
    if (shut() && password == null) throw const PdfLockedProblem();
    if (!ok) _rebuild();
    if (shut()) throw const PdfLockedProblem();
    if (_pagesNode() == null) {
      throw const ConverterProblem(
        'This PDF is damaged and its pages can’t be found.',
      );
    }
  }

  final Uint8List data;
  PdfDictMap trailer = {};
  PdfKey? _key;

  /// Whether it has a password (which opened it).
  bool get locked => _key != null;

  void _unlock(String password) {
    Object? whole(Object? o, [int depth = 0]) {
      final r = resolve(o);
      if (depth > 6) return null;
      return switch (r) {
        Map() => <String, Object?>{
          for (final MapEntry(:key, :value) in r.entries)
            key as String: whole(value, depth + 1),
        },
        _ => r,
      };
    }

    final lock = whole(trailer['Encrypt']);
    if (lock is! Map) return;
    final ids = resolve(trailer['ID']);
    final id = ids is List && ids.isNotEmpty ? resolve(ids.first) : null;
    try {
      _key = PdfKey.open(
        lock as PdfDictMap,
        id is PdfText ? id.bytes : Uint8List(0),
        password,
      );
    } on WrongPassword {
      throw const PdfPasswordProblem();
    } on FormatException {
      throw const ConverterProblem(
        'This PDF is locked in a way that can’t be opened here. Open it in '
        'the app it was made for, and print it to a PDF there.',
      );
    }
    // Read before it could be opened.
    _loaded.clear();
    _groups.clear();
  }

  /// Where each object is: at an offset, or in a packed group.
  final _places = <int, ({int offset, int group, int index})>{};
  final _loaded = <int, Object?>{};
  final _groups = <int, List<(int, Object?)>>{};
  final _loading = <int>{};
  bool _rebuilt = false;

  static int _find(Uint8List d, String what, int from, [int? to]) {
    final first = what.codeUnitAt(0);
    final end = (to ?? d.length) - what.length;
    outer:
    for (var i = from; i <= end; i++) {
      if (d[i] != first) continue;
      for (var k = 1; k < what.length; k++) {
        if (d[i + k] != what.codeUnitAt(k)) continue outer;
      }
      return i;
    }
    return -1;
  }

  static int _findLast(Uint8List d, String what) {
    outer:
    for (var i = d.length - what.length; i >= 0; i--) {
      for (var k = 0; k < what.length; k++) {
        if (d[i + k] != what.codeUnitAt(k)) continue outer;
      }
      return i;
    }
    return -1;
  }

  void _readTables() {
    final at = _findLast(data, 'startxref');
    if (at < 0) throw const FormatException();
    final start = PdfLexer(data, at + 9).object();
    if (start is! int) throw const FormatException();
    // Some files have rubbish before the header: every offset shifts.
    final shift = _find(data, '%PDF-', 0, math.min(data.length, 2048));
    final seen = <int>{};
    final queue = [start];
    while (queue.isNotEmpty) {
      final offset = queue.removeAt(0) + (shift > 0 ? shift : 0);
      if (offset < 0 || offset >= data.length || !seen.add(offset)) continue;
      final lexer = PdfLexer(data, offset);
      final PdfDictMap dict;
      if (lexer.takeWord('xref')) {
        dict = _oldTable(lexer, shift > 0 ? shift : 0);
        final hybrid = dict['XRefStm'];
        if (hybrid is int) queue.add(hybrid);
      } else {
        final o = _indirectAt(offset);
        if (o is! PdfStreamObject) throw const FormatException();
        dict = o.dict;
        _streamTable(o, shift > 0 ? shift : 0);
      }
      dict.forEach((k, v) => trailer.putIfAbsent(k, () => v));
      final prev = dict['Prev'];
      if (prev is int) queue.add(prev);
      if (seen.length > 2000) break;
    }
  }

  PdfDictMap _oldTable(PdfLexer lexer, int shift) {
    while (true) {
      final w = lexer.word(peek: true);
      if (w == 'trailer') {
        lexer.word();
        final d = lexer.object();
        if (d is! Map) throw const FormatException();
        return d as PdfDictMap;
      }
      final first = int.parse(lexer.word());
      final count = int.parse(lexer.word());
      if (count > 10000000) throw const FormatException();
      for (var i = 0; i < count; i++) {
        final offset = int.parse(lexer.word());
        lexer.word();
        final kind = lexer.word();
        if (kind == 'n' && offset > 0) {
          _places.putIfAbsent(
            first + i,
            () => (offset: offset + shift, group: 0, index: 0),
          );
        } else if (kind != 'n' && kind != 'f') {
          throw const FormatException();
        }
      }
    }
  }

  void _streamTable(PdfStreamObject o, int shift) {
    final rows = unpack(o);
    final w = [for (final x in resolve(o.dict['W'])! as List) x! as int];
    if (rows == null || w.length < 3) throw const FormatException();
    final index = switch (resolve(o.dict['Index'])) {
      final List l => l.cast<int>(),
      _ => [0, resolve(o.dict['Size'])! as int],
    };
    final width = w[0] + w[1] + w[2];
    if (width <= 0) throw const FormatException();
    var at = 0;
    int field(int n, int missing) {
      if (n == 0) return missing;
      var v = 0;
      for (var i = 0; i < n; i++) {
        v = v * 256 + rows[at++];
      }
      return v;
    }

    for (var s = 0; s + 1 < index.length; s += 2) {
      for (var i = 0; i < index[s + 1]; i++) {
        if (at + width > rows.length) return;
        final kind = field(w[0], 1);
        final a = field(w[1], 0);
        final b = field(w[2], 0);
        final number = index[s] + i;
        if (kind == 1) {
          _places.putIfAbsent(
            number,
            () => (offset: a + shift, group: 0, index: 0),
          );
        } else if (kind == 2) {
          _places.putIfAbsent(number, () => (offset: 0, group: a, index: b));
        }
      }
    }
  }

  /// Looks through the whole file for objects (the table is broken).
  void _rebuild() {
    _rebuilt = true;
    _places.clear();
    _loaded.clear();
    _groups.clear();
    final old = trailer;
    trailer = {};
    final groups = <int>[];
    // The newest list of what's in the file has the say.
    var newest = -1;
    var i = 0;
    while (true) {
      i = _find(data, 'obj', i);
      if (i < 0) break;
      final at = i;
      i += 3;
      if (at > 2 && data[at - 1] == 0x64 && data[at - 2] == 0x6e) continue;
      // Back over "12 0 ".
      var p = at - 1;
      while (p >= 0 && PdfLexer.isSpace(data[p])) {
        p--;
      }
      final genEnd = p;
      while (p >= 0 && data[p] >= 48 && data[p] <= 57) {
        p--;
      }
      if (p == genEnd || p < 0 || !PdfLexer.isSpace(data[p])) continue;
      while (p >= 0 && PdfLexer.isSpace(data[p])) {
        p--;
      }
      final numEnd = p;
      while (p >= 0 && data[p] >= 48 && data[p] <= 57) {
        p--;
      }
      if (p == numEnd || numEnd - p > 9) continue;
      final number = int.parse(String.fromCharCodes(data, p + 1, numEnd + 1));
      _places[number] = (offset: p + 1, group: 0, index: 0);
    }
    for (final MapEntry(key: number, value: place)
        in _places.entries.toList()) {
      Object? o;
      try {
        o = _indirectAt(place.offset);
      } catch (_) {
        continue;
      }
      final d = o is PdfStreamObject ? o.dict : o;
      if (d is! Map) continue;
      final type = d['Type'];
      if (type == const PdfName('ObjStm')) {
        groups.add(number);
      } else if (type == const PdfName('XRef')) {
        if (d['Encrypt'] != null) trailer['Encrypt'] = d['Encrypt'];
        if (place.offset > newest && d['Root'] != null) {
          newest = place.offset;
          trailer['Root'] = d['Root'];
        }
      }
    }
    // What was saved last is last in the file, packed in a group or not.
    final at = {
      for (final MapEntry(key: n, value: p) in _places.entries) n: p.offset,
    };
    final packed = <int, ({int offset, int group, int index})>{};
    for (final g in groups) {
      try {
        final from = at[g]!;
        final inside = _group(g);
        for (var k = 0; k < inside.length; k++) {
          final n = inside[k].$1;
          if ((at[n] ?? -1) > from) continue;
          at[n] = from;
          packed[n] = (offset: 0, group: g, index: k);
        }
      } catch (_) {}
    }
    _places.addAll(packed);
    _loaded.clear();
    var t = 0;
    while ((t = _find(data, 'trailer', t)) >= 0) {
      t += 7;
      try {
        final d = PdfLexer(data, t).object();
        if (d is Map) (d as PdfDictMap).forEach((k, v) => trailer[k] = v);
      } catch (_) {}
    }
    if (old['Encrypt'] != null) trailer['Encrypt'] ??= old['Encrypt'];
    if (_pagesNode() == null) {
      for (final number in _places.keys) {
        final d = load(number);
        if (d is Map && d['Type'] == const PdfName('Catalog')) {
          trailer['Root'] = PdfRef(number);
          if (_pagesNode() != null) break;
        }
      }
    }
  }

  Object? _pagesNode() {
    final root = resolve(trailer['Root']);
    if (root is! Map) return null;
    final pages = resolve(root['Pages']);
    return pages is Map && resolve(pages['Kids']) is List ? pages : null;
  }

  PdfDictMap get catalog => resolve(trailer['Root'])! as PdfDictMap;

  /// "12 0 obj ... endobj" at [offset]; [number] must match when given.
  Object? _indirectAt(int offset, [int? number]) {
    final (o, n, g) = _asWritten(offset, number);
    return _key == null ? o : _key!.object(o, n, g);
  }

  (Object?, int, int) _asWritten(int offset, int? number) {
    final lexer = PdfLexer(data, offset);
    final n = int.tryParse(lexer.word());
    final g = int.tryParse(lexer.word());
    if (n == null || g == null || !lexer.takeWord('obj')) {
      throw const FormatException();
    }
    if (number != null && n != number) throw const FormatException();
    final o = lexer.object();
    if (o is PdfWord) return (null, n, g);
    if (o is! Map) return (o, n, g);
    final dict = o as PdfDictMap;
    final after = lexer.pos;
    if (!lexer.takeWord('stream')) {
      lexer.pos = after;
      return (dict, n, g);
    }
    var start = lexer.pos;
    if (start < data.length && data[start] == 13) start++;
    if (start < data.length && data[start] == 10) start++;
    var length = -1;
    final l = dict['Length'];
    if (l is int) {
      length = l;
    } else if (l is PdfRef && l.number != n) {
      final r = resolve(l);
      if (r is int) length = r;
    }
    if (length >= 0 && start + length <= data.length) {
      final end = PdfLexer(data, start + length);
      if (end.takeWord('endstream') || end.takeWord('endobj')) {
        return (
          PdfStreamObject(
            dict,
            Uint8List.sublistView(data, start, start + length),
          ),
          n,
          g,
        );
      }
    }
    var end = _find(data, 'endstream', start);
    if (end < 0) end = data.length;
    if (end > start && data[end - 1] == 10) end--;
    if (end > start && data[end - 1] == 13) end--;
    return (
      PdfStreamObject(dict, Uint8List.sublistView(data, start, end)),
      n,
      g,
    );
  }

  List<(int, Object?)> _group(int number) => _groups.putIfAbsent(number, () {
    final o = load(number);
    if (o is! PdfStreamObject) return const [];
    final body = unpack(o);
    final n = resolve(o.dict['N']), first = resolve(o.dict['First']);
    if (body == null || n is! int || first is! int) return const [];
    final lexer = PdfLexer(body);
    final heads = <(int, int)>[];
    for (var i = 0; i < n; i++) {
      final a = int.tryParse(lexer.word()), b = int.tryParse(lexer.word());
      if (a == null || b == null) break;
      heads.add((a, b));
    }
    return [
      for (final (a, b) in heads)
        (a, _quiet(() => PdfLexer(body, first + b).object())),
    ];
  });

  static Object? _quiet(Object? Function() f) {
    try {
      return f();
    } catch (_) {
      return null;
    }
  }

  /// Object [number], or null when it's missing or broken.
  Object? load(int number) {
    if (_loaded.containsKey(number)) return _loaded[number];
    final place = _places[number];
    if (place == null || !_loading.add(number)) return null;
    Object? o;
    try {
      if (place.group != 0) {
        final g = _group(place.group);
        o = place.index < g.length && g[place.index].$1 == number
            ? g[place.index].$2
            : g.where((x) => x.$1 == number).firstOrNull?.$2;
      } else {
        o = _indirectAt(place.offset, number);
      }
    } on ConverterProblem {
      rethrow;
    } catch (_) {
      if (!_rebuilt) {
        // The table points at the wrong place: find everything instead.
        _loading.clear();
        _rebuild();
        return load(number);
      }
    } finally {
      _loading.remove(number);
    }
    _loaded[number] = o;
    return o;
  }

  /// [o], or what it points at.
  Object? resolve(Object? o) {
    for (var i = 0; o is PdfRef && i < 32; i++) {
      o = load(o.number);
    }
    return o is PdfRef ? null : o;
  }

  PdfDictMap? dictOf(Object? o) {
    final r = resolve(o);
    return r is PdfStreamObject
        ? r.dict
        : r is Map
        ? r as PdfDictMap
        : null;
  }

  /// Every page, in order.
  late final List<PdfPageInfo> pages = _readPages();

  List<PdfPageInfo> _readPages() {
    final out = <PdfPageInfo>[];
    final seen = <int>{};
    const inherited = ['Resources', 'MediaBox', 'CropBox', 'Rotate'];
    // Depth first without recursion: the next to visit is last.
    final stack = <(Object?, PdfDictMap)>[(catalog['Pages'], const {})];
    while (stack.isNotEmpty) {
      final (node, above) = stack.removeLast();
      final d = resolve(node);
      if (d is! Map) continue;
      final dict = d as PdfDictMap;
      final passed = {
        ...above,
        for (final k in inherited)
          if (dict[k] != null) k: dict[k],
      };
      final kids = resolve(dict['Kids']);
      if (kids is List && dict['Type'] != const PdfName('Page')) {
        // One page may be there twice; a part of the tree that holds itself
        // would never end.
        if (node is PdfRef && !seen.add(node.number)) continue;
        for (final k in kids.reversed) {
          stack.add((k, passed));
        }
        continue;
      }
      if (out.length >= ConverterLimits.pages) {
        throw const ConverterProblem(
          'This PDF has more than ${ConverterLimits.pages} pages: too many to '
          'do here.',
        );
      }
      final media =
          rectangle(passed['MediaBox']) ?? const [0.0, 0.0, 612.0, 792.0];
      final crop = rectangle(passed['CropBox']);
      var box = media;
      if (crop != null) {
        final both = [
          math.max(media[0], crop[0]),
          math.max(media[1], crop[1]),
          math.min(media[2], crop[2]),
          math.min(media[3], crop[3]),
        ];
        if (both[2] - both[0] > 1 && both[3] - both[1] > 1) box = both;
      }
      final r = resolve(passed['Rotate']);
      final turn = r is num ? ((r.round() ~/ 90) * 90 % 360 + 360) % 360 : 0;
      out.add(
        PdfPageInfo(
          node is PdfRef ? node : null,
          {...dict, ...passed},
          box,
          turn,
        ),
      );
    }
    if (out.isEmpty) {
      throw const ConverterProblem('This PDF has no pages.');
    }
    return out;
  }

  /// A rectangle: left, bottom, right, top.
  List<double>? rectangle(Object? o) {
    final l = resolve(o);
    if (l is! List || l.length < 4) return null;
    final v = <double>[];
    for (var i = 0; i < 4; i++) {
      final n = resolve(l[i]);
      if (n is! num || !n.isFinite) return null;
      v.add(n.toDouble());
    }
    final r = [
      math.min(v[0], v[2]),
      math.min(v[1], v[3]),
      math.max(v[0], v[2]),
      math.max(v[1], v[3]),
    ];
    return r[2] - r[0] < 1 || r[3] - r[1] < 1 ? null : r;
  }

  /// The filters on [s] and their settings, first to last.
  List<(String, PdfDictMap)> filters(PdfStreamObject s) {
    final f = resolve(s.dict['Filter'] ?? s.dict['F']);
    final p = resolve(s.dict['DecodeParms'] ?? s.dict['DP']);
    final names = f is List ? f : [?f];
    final params = p is List ? p : [p];
    return [
      for (var i = 0; i < names.length; i++)
        (
          switch (resolve(names[i])) {
            PdfName(:final value) => _shortFilters[value] ?? value,
            _ => '?',
          },
          i < params.length ? dictOf(params[i]) ?? const {} : const {},
        ),
    ];
  }

  static const _shortFilters = {
    'Fl': 'FlateDecode',
    'LZW': 'LZWDecode',
    'AHx': 'ASCIIHexDecode',
    'A85': 'ASCII85Decode',
    'RL': 'RunLengthDecode',
    'DCT': 'DCTDecode',
    'CCF': 'CCITTFaxDecode',
  };

  /// The data of [s] with every filter undone, or null when one of them is
  /// a picture format (see [unpackTo]).
  Uint8List? unpack(PdfStreamObject s) {
    final (bytes, rest) = unpackTo(s);
    return rest.isEmpty ? bytes : null;
  }

  /// The data of [s] with filters undone up to the first that can't be
  /// (a picture format), and the names of those left.
  (Uint8List, List<String>) unpackTo(PdfStreamObject s) {
    var bytes = s.raw;
    final all = filters(s);
    for (var i = 0; i < all.length; i++) {
      final (name, params) = all[i];
      // A way of packing (TIFF's, not a byte a colour) that's left as it is.
      if (resolve(params['Predictor']) == 2 &&
          (resolve(params['BitsPerComponent']) ?? 8) != 8) {
        return (bytes, [for (final (n, _) in all.skip(i)) n]);
      }
      switch (name) {
        case 'FlateDecode':
          bytes = _predict(inflate(bytes), params);
        case 'LZWDecode':
          bytes = _predict(
            _lzw(bytes, resolve(params['EarlyChange']) != 0),
            params,
          );
        case 'ASCIIHexDecode':
          final ended = Uint8List(bytes.length + 2)
            ..[0] = 0x3c
            ..setRange(1, bytes.length + 1, bytes)
            ..[bytes.length + 1] = 0x3e;
          bytes = (PdfLexer(ended).object()! as PdfText).bytes;
        case 'ASCII85Decode':
          bytes = _ascii85(bytes);
        case 'RunLengthDecode':
          bytes = _runLength(bytes);
        default:
          return (bytes, [for (final (n, _) in all.skip(i)) n]);
      }
    }
    return (bytes, const []);
  }

  static void _room(int n) {
    if (n > ConverterLimits.unpackedPart) {
      throw const ConverterProblem(
        'This file unpacks to far more than it should, so it was stopped.',
      );
    }
  }

  static Uint8List _ascii85(Uint8List d) {
    final out = BytesBuilder();
    var v = 0, n = 0;
    for (final c in d) {
      if (c == 0x7e) break;
      if (c == 0x7a && n == 0) {
        out.add(const [0, 0, 0, 0]);
        continue;
      }
      if (c < 33 || c > 117) continue;
      v = v * 85 + c - 33;
      if (++n == 5) {
        out.add([v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255]);
        v = 0;
        n = 0;
      }
    }
    if (n > 1) {
      for (var i = n; i < 5; i++) {
        v = v * 85 + 84;
      }
      out.add([for (var i = 0; i < n - 1; i++) (v >> (24 - 8 * i)) & 255]);
    }
    return out.toBytes();
  }

  static Uint8List _runLength(Uint8List d) {
    final out = BytesBuilder();
    var i = 0;
    while (i < d.length) {
      final n = d[i++];
      if (n == 128) break;
      if (n < 128) {
        final end = math.min(d.length, i + n + 1);
        out.add(Uint8List.sublistView(d, i, end));
        i = end;
      } else if (i < d.length) {
        out.add(Uint8List(257 - n)..fillRange(0, 257 - n, d[i++]));
      }
      _room(out.length);
    }
    return out.toBytes();
  }

  static Uint8List _lzw(Uint8List d, bool early) {
    final out = BytesBuilder();
    var table = <Uint8List?>[];
    void reset() => table = [
      for (var i = 0; i < 256; i++) Uint8List.fromList([i]),
      null,
      null,
    ];
    reset();
    Uint8List? last;
    var bits = 0, count = 0, width = 9;
    for (final b in d) {
      bits = (bits << 8) | b;
      count += 8;
      if (count < width) continue;
      final code = (bits >> (count - width)) & ((1 << width) - 1);
      count -= width;
      bits &= (1 << count) - 1;
      if (code == 257) break;
      if (code == 256) {
        reset();
        width = 9;
        last = null;
        continue;
      }
      Uint8List piece;
      if (code < table.length && table[code] != null) {
        piece = table[code]!;
      } else if (last != null) {
        piece = Uint8List(last.length + 1)
          ..setAll(0, last)
          ..[last.length] = last[0];
      } else {
        break;
      }
      out.add(piece);
      _room(out.length);
      if (last != null && table.length < 4096) {
        table.add(
          Uint8List(last.length + 1)
            ..setAll(0, last)
            ..[last.length] = piece[0],
        );
      }
      last = piece;
      final size = table.length + (early ? 1 : 0);
      width = size >= 2048
          ? 12
          : size >= 1024
          ? 11
          : size >= 512
          ? 10
          : 9;
    }
    return out.toBytes();
  }

  Uint8List _predict(Uint8List d, PdfDictMap params) {
    int value(String k, int missing) {
      final v = resolve(params[k]);
      return v is int ? v : missing;
    }

    final kind = value('Predictor', 1);
    if (kind < 2) return d;
    final colors = value('Colors', 1).clamp(1, 32);
    final depth = value('BitsPerComponent', 8);
    final columns = value('Columns', 1).clamp(1, 1 << 24);
    final step = math.max(1, colors * depth ~/ 8);
    final row = (colors * depth * columns + 7) ~/ 8;
    if (row <= 0) return d;
    if (kind == 2) {
      if (depth != 8) return d;
      final out = Uint8List.fromList(d);
      for (var r = 0; r < out.length; r += row) {
        final end = math.min(out.length, r + row);
        for (var i = r + step; i < end; i++) {
          out[i] = (out[i] + out[i - step]) & 255;
        }
      }
      return out;
    }
    final rows = (d.length + row) ~/ (row + 1);
    final out = Uint8List(rows * row);
    for (var r = 0; r < rows; r++) {
      final from = r * (row + 1);
      final to = r * row;
      final n = math.min(row, d.length - from - 1);
      final type = d[from];
      for (var i = 0; i < n; i++) {
        final a = i >= step ? out[to + i - step] : 0;
        final b = r > 0 ? out[to + i - row] : 0;
        final c = i >= step && r > 0 ? out[to + i - row - step] : 0;
        final add = switch (type) {
          1 => a,
          2 => b,
          3 => (a + b) >> 1,
          4 => _paeth(a, b, c),
          _ => 0,
        };
        out[to + i] = (d[from + 1 + i] + add) & 255;
      }
    }
    return out;
  }

  static int _paeth(int a, int b, int c) {
    final p = a + b - c;
    final pa = (p - a).abs(), pb = (p - b).abs(), pc = (p - c).abs();
    return pa <= pb && pa <= pc
        ? a
        : pb <= pc
        ? b
        : c;
  }

  /// Things a person should know before changing this file.
  late final PdfNotes notes = _readNotes();

  PdfNotes _readNotes() {
    final form = dictOf(catalog['AcroForm']);
    var fields = resolve(form?['Fields']);
    fields = fields is List ? fields : const [];
    final flags = resolve(form?['SigFlags']);
    return PdfNotes(
      adobeOnly:
          form?['XFA'] != null &&
          (resolve(catalog['NeedsRendering']) == true || fields.isEmpty),
      signed: flags is int && flags & 1 != 0,
      form: fields.isNotEmpty,
      lost: switch (resolve((_pagesNode()! as Map)['Count'])) {
        final int n when n > pages.length => n - pages.length,
        _ => 0,
      },
      drawnOver: pages.any(_drawnOver),
    );
  }

  bool _drawnOver(PdfPageInfo page) {
    final all = resolve(page.dict['Annots']);
    return all is List &&
        all.any((a) {
          final kind = dictOf(a)?['Subtype'];
          return kind != null &&
              kind != const PdfName('Link') &&
              kind != const PdfName('Popup');
        });
  }
}

/// What's special about a PDF.
class PdfNotes {
  const PdfNotes({
    this.adobeOnly = false,
    this.signed = false,
    this.form = false,
    this.lost = 0,
    this.drawnOver = false,
  });

  /// A form only Adobe Reader shows ("Please wait..." anywhere else).
  final bool adobeOnly;

  /// Digitally signed: any change breaks the signature.
  final bool signed;

  /// Has fields to fill in.
  final bool form;

  /// Pages it says it has that can't be found.
  final int lost;

  /// Filled-in boxes, stamps or notes lie over its pages.
  final bool drawnOver;
}

/// The PDF needs a password, or its maker locked it against changes.
class PdfLockedProblem extends ConverterProblem {
  const PdfLockedProblem()
    : super(
        'This PDF is locked with a password or against changes. Open it, '
        'choose Print, then “Save as PDF”, and use that copy.',
      );
}

/// The password typed doesn't open the PDF.
class PdfPasswordProblem extends ConverterProblem {
  const PdfPasswordProblem()
    : super('That isn’t its password. Capitals and spaces count.');
}

/// A short name for telling objects apart in tests.
String pdfDebug(Object? o) => latin1.decode((PdfOut()..object(o)).take());
