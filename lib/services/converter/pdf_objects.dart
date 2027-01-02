import 'dart:convert';
import 'dart:typed_data';

import 'deflate.dart';
import 'pdf_crypt.dart';

/// The pieces a PDF is made of, as plain Dart values: null, bool, num,
/// [PdfName], [PdfText], lists, maps (dictionaries, keys without the
/// slash), [PdfRef] and [PdfStreamObject].
class PdfName {
  const PdfName(this.value);
  final String value;

  @override
  bool operator ==(Object other) => other is PdfName && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => '/$value';
}

/// A string, as its bytes.
class PdfText {
  const PdfText(this.bytes);

  /// [text] as a PDF text string (UTF-16 when it needs it).
  factory PdfText.of(String text) {
    if (text.codeUnits.every((c) => c >= 32 && c < 127)) {
      return PdfText(ascii.encode(text));
    }
    final out = BytesBuilder()..add(const [0xfe, 0xff]);
    for (final u in text.codeUnits) {
      out
        ..addByte(u >> 8)
        ..addByte(u & 0xff);
    }
    return PdfText(out.toBytes());
  }

  final Uint8List bytes;

  String get text {
    if (bytes.length >= 2 && bytes[0] == 0xfe && bytes[1] == 0xff) {
      return String.fromCharCodes([
        for (var i = 2; i + 1 < bytes.length; i += 2)
          (bytes[i] << 8) | bytes[i + 1],
      ]);
    }
    return latin1.decode(bytes);
  }
}

/// A pointer to another object.
class PdfRef {
  const PdfRef(this.number, [this.generation = 0]);
  final int number;
  final int generation;

  @override
  bool operator ==(Object other) => other is PdfRef && other.number == number;

  @override
  int get hashCode => number;

  @override
  String toString() => '$number $generation R';
}

typedef PdfDictMap = Map<String, Object?>;

/// A dictionary with data after it, packed as [dict]'s Filter says.
class PdfStreamObject {
  PdfStreamObject(this.dict, this.raw);

  /// [data] packed, with [dict]'s other entries.
  factory PdfStreamObject.packed(PdfDictMap dict, Uint8List data) {
    final small = deflate(data);
    return small.length < data.length
        ? PdfStreamObject({
            ...dict,
            'Filter': const PdfName('FlateDecode'),
          }, small)
        : PdfStreamObject(dict, data);
  }

  final PdfDictMap dict;
  final Uint8List raw;
}

/// Reads objects out of PDF bytes.
class PdfLexer {
  PdfLexer(this.data, [this.pos = 0]);

  final Uint8List data;
  int pos;

  static bool isSpace(int c) =>
      c == 32 || c == 10 || c == 13 || c == 9 || c == 12 || c == 0;

  static bool isDelimiter(int c) =>
      c == 0x28 ||
      c == 0x29 ||
      c == 0x3c ||
      c == 0x3e ||
      c == 0x5b || //
      c == 0x5d ||
      c == 0x7b ||
      c == 0x7d ||
      c == 0x2f ||
      c == 0x25;

  bool get atEnd => pos >= data.length;

  void skipSpace() {
    while (pos < data.length) {
      final c = data[pos];
      if (isSpace(c)) {
        pos++;
      } else if (c == 0x25) {
        while (pos < data.length && data[pos] != 10 && data[pos] != 13) {
          pos++;
        }
      } else {
        return;
      }
    }
  }

  /// The next word (a keyword or number), without moving on when [peek].
  String word({bool peek = false}) {
    skipSpace();
    final start = pos;
    var end = pos;
    while (end < data.length &&
        !isSpace(data[end]) &&
        !isDelimiter(data[end])) {
      end++;
    }
    if (!peek) pos = end;
    return String.fromCharCodes(data, start, end);
  }

  bool takeWord(String expected) {
    skipSpace();
    if (pos + expected.length > data.length) return false;
    for (var i = 0; i < expected.length; i++) {
      if (data[pos + i] != expected.codeUnitAt(i)) return false;
    }
    pos += expected.length;
    return true;
  }

  /// Any object; a word that isn't one (an operator) comes as [PdfWord].
  Object? object({int depth = 0}) {
    if (depth > 200) throw const FormatException('nested too deep');
    skipSpace();
    if (atEnd) throw const FormatException('end of data');
    final c = data[pos];
    switch (c) {
      case 0x2f:
        return _name();
      case 0x28:
        return _string();
      case 0x5b:
        pos++;
        final list = <Object?>[];
        while (true) {
          skipSpace();
          if (atEnd) return list;
          if (data[pos] == 0x5d) {
            pos++;
            return list;
          }
          _push(list, object(depth: depth + 1));
        }
      case 0x3c:
        if (pos + 1 < data.length && data[pos + 1] == 0x3c) {
          pos += 2;
          return _dict(depth);
        }
        return _hex();
    }
    if (isDelimiter(c)) {
      pos++;
      return PdfWord(String.fromCharCode(c));
    }
    final w = word();
    if (w.isEmpty) {
      pos++;
      return null;
    }
    final first = w.codeUnitAt(0);
    if ((first >= 48 && first <= 57) ||
        first == 43 ||
        first == 45 ||
        first == 46) {
      final n = num.tryParse(w) ?? _looseNumber(w);
      if (n != null) {
        if (n is int && n >= 0 && first >= 48) return _maybeRef(n);
        return n;
      }
    }
    return switch (w) {
      'true' => true,
      'false' => false,
      'null' => null,
      _ => PdfWord(w),
    };
  }

  static num? _looseNumber(String w) {
    final m = RegExp(r'^[+-]*\d*\.?\d*').stringMatch(w) ?? '';
    final clean = m.replaceFirst(RegExp(r'^[+-]*(?=[+-])'), '');
    return num.tryParse(clean) ??
        num.tryParse('${clean}0') ??
        (clean == '-' || clean == '.' || clean == '-.' ? 0 : null);
  }

  Object _maybeRef(int n) {
    final back = pos;
    var i = pos;
    while (i < data.length && isSpace(data[i])) {
      i++;
    }
    final start = i;
    while (i < data.length && data[i] >= 48 && data[i] <= 57 && i - start < 6) {
      i++;
    }
    if (i == start) return n;
    final g = int.parse(String.fromCharCodes(data, start, i));
    final gap = i;
    while (i < data.length && isSpace(data[i])) {
      i++;
    }
    if (i > gap &&
        i < data.length &&
        data[i] == 0x52 &&
        (i + 1 >= data.length ||
            isSpace(data[i + 1]) ||
            isDelimiter(data[i + 1]))) {
      pos = i + 1;
      return PdfRef(n, g);
    }
    pos = back;
    return n;
  }

  void _push(List<Object?> list, Object? value) {
    if (value is PdfWord) return; // Stray words in an array: skipped.
    list.add(value);
  }

  PdfDictMap _dict(int depth) {
    final out = <String, Object?>{};
    while (true) {
      skipSpace();
      if (atEnd) return out;
      final c = data[pos];
      if (c == 0x3e) {
        pos++;
        if (!atEnd && data[pos] == 0x3e) pos++;
        return out;
      }
      if (c != 0x2f) {
        // Damaged: stop at the end of the object, skip anything else.
        final w = word(peek: true);
        if (w == 'endobj' || w == 'stream') return out;
        object(depth: depth + 1);
        continue;
      }
      final key = _name().value;
      skipSpace();
      if (!atEnd && data[pos] == 0x3e) continue;
      final value = object(depth: depth + 1);
      if (value is! PdfWord) out[key] = value;
    }
  }

  static int _hexDigit(int c) => c >= 48 && c <= 57
      ? c - 48
      : c >= 65 && c <= 70
      ? c - 55
      : c >= 97 && c <= 102
      ? c - 87
      : -1;

  PdfName _name() {
    pos++;
    final out = <int>[];
    while (pos < data.length &&
        !isSpace(data[pos]) &&
        !isDelimiter(data[pos])) {
      if (data[pos] == 0x23 && pos + 2 < data.length) {
        final a = _hexDigit(data[pos + 1]), b = _hexDigit(data[pos + 2]);
        if (a >= 0 && b >= 0) {
          out.add(a * 16 + b);
          pos += 3;
          continue;
        }
      }
      out.add(data[pos++]);
    }
    return PdfName(String.fromCharCodes(out));
  }

  PdfText _hex() {
    pos++;
    final out = BytesBuilder();
    var high = -1;
    while (pos < data.length) {
      final c = data[pos++];
      if (c == 0x3e) break;
      final d = _hexDigit(c);
      if (d < 0) continue;
      if (high < 0) {
        high = d;
      } else {
        out.addByte(high * 16 + d);
        high = -1;
      }
    }
    if (high >= 0) out.addByte(high * 16);
    return PdfText(out.toBytes());
  }

  PdfText _string() {
    pos++;
    final out = BytesBuilder();
    var level = 1;
    while (pos < data.length) {
      var c = data[pos++];
      if (c == 0x28) {
        level++;
      } else if (c == 0x29) {
        if (--level == 0) break;
      } else if (c == 0x5c && pos < data.length) {
        c = data[pos++];
        switch (c) {
          case 0x6e:
            c = 10;
          case 0x72:
            c = 13;
          case 0x74:
            c = 9;
          case 0x62:
            c = 8;
          case 0x66:
            c = 12;
          case 13:
            if (pos < data.length && data[pos] == 10) pos++;
            continue;
          case 10:
            continue;
          default:
            if (c >= 48 && c <= 55) {
              var v = c - 48;
              for (
                var i = 0;
                i < 2 &&
                    pos < data.length &&
                    data[pos] >= 48 &&
                    data[pos] <= 55;
                i++
              ) {
                v = v * 8 + data[pos++] - 48;
              }
              c = v & 0xff;
            }
        }
      }
      out.addByte(c);
    }
    return PdfText(out.toBytes());
  }
}

/// A word that isn't an object: "obj", "stream", a drawing operator.
class PdfWord {
  const PdfWord(this.word);
  final String word;
}

/// Writes objects as PDF bytes.
class PdfOut {
  final _out = BytesBuilder(copy: false);

  int get length => _out.length;
  void bytes(List<int> b) => _out.add(b);
  void text(String s) => _out.add(latin1.encode(s));
  Uint8List take() => _out.takeBytes();

  static String number(num n) {
    if (n is int) return '$n';
    if (!n.isFinite) return '0';
    if (n == n.roundToDouble() && n.abs() < 1e15) return '${n.toInt()}';
    // Small ones matter: a font's letters are drawn 1/2048 their size.
    var s = n.toStringAsFixed(n.abs() < 1 ? 10 : 6);
    s = s.replaceFirst(RegExp(r'0+$'), '');
    if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    return s == '-0' ? '0' : s;
  }

  static final _plainName = RegExp(
    r'^[A-Za-z0-9_+\-.*,:;=@!$&|~^`?"'
    "']*\$",
  );

  static String name(String v) {
    if (_plainName.hasMatch(v)) return '/$v';
    final b = StringBuffer('/');
    for (final c in v.codeUnits) {
      if (c > 32 && c < 127 && c != 0x23 && !PdfLexer.isDelimiter(c)) {
        b.writeCharCode(c);
      } else {
        b.write('#${(c & 0xff).toRadixString(16).padLeft(2, '0')}');
      }
    }
    return b.toString();
  }

  /// Writes [o]; [ref] says what number each pointer has in the new file.
  void object(Object? o, {int depth = 0}) {
    if (depth > 220) return text('null');
    switch (o) {
      case null:
        text('null');
      case bool():
        text(o ? 'true' : 'false');
      case num():
        text(number(o));
      case PdfName():
        text(name(o.value));
      case PdfRef():
        text('${o.number} ${o.generation} R');
      case PdfText():
        _string(o.bytes);
      case List():
        text('[');
        for (var i = 0; i < o.length; i++) {
          if (i > 0) text(' ');
          object(o[i], depth: depth + 1);
        }
        text(']');
      case Map():
        text('<<');
        o.forEach((k, v) {
          if (v == null) return;
          text('${name(k as String)} ');
          object(v, depth: depth + 1);
        });
        text('>>');
      case PdfStreamObject():
        object({...o.dict, 'Length': o.raw.length}, depth: depth + 1);
        text('\nstream\n');
        bytes(o.raw);
        text('\nendstream');
      default:
        text('null');
    }
  }

  void _string(Uint8List b) {
    if (b.any((c) => c < 32 || c > 126)) {
      final s = StringBuffer('<');
      for (final c in b) {
        s.write(c.toRadixString(16).padLeft(2, '0'));
      }
      s.write('>');
      return text(s.toString());
    }
    text('(');
    for (final c in b) {
      if (c == 0x28 || c == 0x29 || c == 0x5c) _out.addByte(0x5c);
      _out.addByte(c);
    }
    text(')');
  }
}

/// A new PDF: numbered objects, then [save].
class PdfDocumentWriter {
  final _objects = <Object?>[];

  /// Keeps a number for an object that comes later.
  PdfRef reserve() {
    _objects.add(null);
    return PdfRef(_objects.length);
  }

  PdfRef add(Object? object) {
    _objects.add(object);
    return PdfRef(_objects.length);
  }

  void set(PdfRef ref, Object? object) => _objects[ref.number - 1] = object;
  Object? get(PdfRef ref) => _objects[ref.number - 1];
  int get count => _objects.length;

  /// The file. [compact] packs the small objects together too (PDF 1.5):
  /// smaller, and what Word and Acrobat write.
  /// [lock] puts a password on it.
  Uint8List save(
    PdfRef catalog, {
    PdfRef? info,
    bool compact = false,
    PdfLock? lock,
  }) {
    // Its own entry says how to open the rest, so it stays readable.
    final locked = lock == null ? null : add(lock.dict);
    final out = PdfOut()
      ..text('%PDF-1.7\n%')
      ..bytes(const [0xe2, 0xe3, 0xcf, 0xd3, 10]);
    final n = _objects.length;
    // Per object: 1 at an offset, 2 in a packed group; the rest free.
    final kind = List.filled(n + 2, 0, growable: true);
    final where = List.filled(n + 2, 0, growable: true);
    final index = List.filled(n + 2, 0, growable: true);
    void write(int number, Object? o) {
      kind[number] = 1;
      where[number] = out.length;
      out
        ..text('$number 0 obj\n')
        ..object(
          lock == null ||
                  number == locked?.number ||
                  (o is PdfStreamObject &&
                      o.dict['Type'] == const PdfName('XRef'))
              ? o
              : lock.object(o),
        )
        ..text('\nendobj\n');
    }

    final loose = <int>[];
    for (var i = 0; i < n; i++) {
      final o = _objects[i];
      if (o == null) continue;
      if (compact && o is! PdfStreamObject && i + 1 != locked?.number) {
        loose.add(i + 1);
      } else {
        write(i + 1, o);
      }
    }
    final trailer = <String, Object?>{
      'Root': catalog,
      'Info': info,
      if (lock != null) ...{
        'Encrypt': locked,
        'ID': [PdfText(lock.id), PdfText(lock.id)],
      },
    };
    if (!compact) {
      final at = out.length;
      final table = StringBuffer('xref\n0 ${n + 1}\n0000000000 65535 f \n');
      for (var i = 1; i <= n; i++) {
        table.write(
          kind[i] == 1
              ? '${where[i].toString().padLeft(10, '0')} 00000 n \n'
              : '0000000000 00000 f \n',
        );
      }
      out
        ..text(table.toString())
        ..text('trailer\n')
        ..object({'Size': n + 1, ...trailer})
        ..text('\nstartxref\n$at\n%%EOF\n');
      return out.take();
    }
    var next = n + 1;
    void grow() {
      while (kind.length <= next) {
        kind.add(0);
        where.add(0);
        index.add(0);
      }
    }

    for (var i = 0; i < loose.length; i += 200) {
      final group = loose.sublist(
        i,
        i + 200 < loose.length ? i + 200 : loose.length,
      );
      final head = StringBuffer();
      final body = PdfOut();
      for (var k = 0; k < group.length; k++) {
        head.write('${group[k]} ${body.length} ');
        body
          ..object(_objects[group[k] - 1])
          ..text('\n');
        kind[group[k]] = 2;
        where[group[k]] = next;
        index[group[k]] = k;
      }
      final first = latin1.encode(head.toString());
      grow();
      write(
        next,
        PdfStreamObject.packed(
          {
            'Type': const PdfName('ObjStm'),
            'N': group.length,
            'First': first.length,
          },
          (BytesBuilder(copy: false)
                ..add(first)
                ..add(body.take()))
              .takeBytes(),
        ),
      );
      next++;
    }
    grow();
    final at = out.length;
    kind[next] = 1;
    where[next] = at;
    final rows = Uint8List((next + 1) * 7);
    final view = ByteData.sublistView(rows);
    for (var i = 0; i <= next; i++) {
      rows[i * 7] = kind[i];
      view.setUint32(i * 7 + 1, where[i]);
      view.setUint16(i * 7 + 5, i == 0 ? 65535 : index[i]);
    }
    write(
      next,
      PdfStreamObject.packed({
        'Type': const PdfName('XRef'),
        'Size': next + 1,
        'W': [1, 4, 2],
        ...trailer,
      }, rows),
    );
    out.text('startxref\n$at\n%%EOF\n');
    return out.take();
  }
}

/// One change of place after another (a PDF's "cm").
List<double> timesMatrix(List<double> a, List<double> b) => [
  a[0] * b[0] + a[1] * b[2],
  a[0] * b[1] + a[1] * b[3],
  a[2] * b[0] + a[3] * b[2],
  a[2] * b[1] + a[3] * b[3],
  a[4] * b[0] + a[5] * b[2] + b[4],
  a[4] * b[1] + a[5] * b[3] + b[5],
];
