import 'dart:typed_data';

import '../ink.dart';
import '../pdf_objects.dart';
import '../pdf_reader.dart';
import '../word/ttf.dart';
import 'letters.dart';

/// A letter as a page shows it: its code, what it stands for (null when
/// nothing says), and how far it goes, as a part of the size.
typedef Shown = ({int code, String? text, double width, bool space});

/// A font of a PDF, read for what its codes say.
class PdfFont {
  PdfFont(this._pdf, PdfDictMap dict, this._ink) {
    final kind = _name(dict['Subtype']);
    _two = kind == 'Type0';
    final kids = _pdf.resolve(dict['DescendantFonts']);
    final own = _two && kids is List && kids.isNotEmpty
        ? _pdf.dictOf(kids.first) ?? const <String, Object?>{}
        : dict;
    final about = _pdf.dictOf(own['FontDescriptor']);
    var name = _name(about?['FontName']) ?? _name(dict['BaseFont']) ?? '';
    if (name.length > 7 && name[6] == '+') name = name.substring(7);
    final flags = _pdf.resolve(about?['Flags']);
    final f = flags is int ? flags : 0;
    final low = name.toLowerCase();
    final weight = _number(about?['FontWeight']) ?? 400;
    bold =
        weight >= 600 ||
        f & 0x40000 != 0 ||
        RegExp('bold|black|heavy|semibold|demi').hasMatch(low) ||
        RegExp(r'[-,]bd|bdmt$').hasMatch(low);
    italic = f & 0x40 != 0 || RegExp('italic|oblique').hasMatch(low);
    family = _family(name, serif: f & 2 != 0, mono: f & 1 != 0);
    if (_pdf.resolve(dict['ToUnicode']) case final PdfStreamObject s) {
      _says = _CMap.read(_pdf.unpack(s) ?? Uint8List(0));
    }
    if (_two) {
      _wide(dict, own, about);
    } else {
      _simple(kind, dict, about, name);
    }
  }

  final PdfReader _pdf;
  final Ink _ink;

  late final bool _two;
  late final bool bold;
  late final bool italic;

  /// "Times New Roman".
  late final String family;

  _CMap? _says;

  /// How codes become letters of the font (Type 0).
  _CMap? _cids;
  bool _unicodeCodes = false;
  final _widths = <int, double>{};
  double _other = 1;
  double _unit = .001;
  String _base = 'StandardEncoding';
  final _named = <int, String>{};
  Map<int, int>? _byGlyph;
  Uint8List? _toGlyph;
  bool _measured = false;

  String? _name(Object? o) => switch (_pdf.resolve(o)) {
    PdfName(:final value) => value,
    _ => null,
  };

  double? _number(Object? o) => switch (_pdf.resolve(o)) {
    final num n => n.toDouble(),
    _ => null,
  };

  static String _family(String name, {required bool serif, required bool mono}) {
    final plain = name
        .replaceAll(RegExp(r'(PS)?MT(?=$|[-,])'), '')
        .split(RegExp('[-,]'))
        .first
        .replaceAll(
          RegExp('(Bold|Italic|Oblique|Regular|Semibold|SemiBold|Light)+\$'),
          '',
        );
    const known = {
      'TimesNewRoman': 'Times New Roman',
      'TimesNewRomanPS': 'Times New Roman',
      'Times': 'Times New Roman',
      'LiberationSerif': 'Times New Roman',
      'Tinos': 'Times New Roman',
      'Helvetica': 'Arial',
      'HelveticaNeue': 'Arial',
      'LiberationSans': 'Arial',
      'Arimo': 'Arial',
      'Carlito': 'Calibri',
      'Caladea': 'Cambria',
      'Courier': 'Courier New',
      'CourierNew': 'Courier New',
      'LiberationMono': 'Courier New',
    };
    final k = known[plain];
    if (k != null) return k;
    // "BookAntiqua" is "Book Antiqua"; made-up names ("F1") say nothing.
    if (plain.length < 4 || RegExp('[0-9_]').hasMatch(plain)) {
      return mono
          ? 'Courier New'
          : serif
          ? 'Times New Roman'
          : 'Arial';
    }
    return plain.replaceAllMapped(
      RegExp('(?<=[a-z])(?=[A-Z])'),
      (_) => ' ',
    );
  }

  void _simple(
    String? kind,
    PdfDictMap dict,
    PdfDictMap? about,
    String name,
  ) {
    if (kind == 'Type3') {
      final m = _pdf.resolve(dict['FontMatrix']);
      if (m is List && m.isNotEmpty) _unit = _number(m.first)?.abs() ?? .001;
    }
    final first = _number(dict['FirstChar'])?.toInt() ?? 0;
    final widths = _pdf.resolve(dict['Widths']);
    if (widths is List) {
      for (final (i, w) in widths.indexed) {
        final n = _number(w);
        if (n != null) _widths[first + i] = n * _unit;
      }
      _other = (_number(about?['MissingWidth']) ?? 0) * _unit;
    } else {
      _measured = true;
    }
    final how = _pdf.resolve(dict['Encoding']);
    if (kind == 'TrueType') _base = 'WinAnsiEncoding';
    if (how is PdfName) _base = how.value;
    if (how is Map) {
      _base = _name(how['BaseEncoding']) ?? _base;
      final off = _pdf.resolve(how['Differences']);
      if (off is List) {
        var code = 0;
        for (final o in off) {
          switch (_pdf.resolve(o)) {
            case final num n:
              code = n.toInt();
            case PdfName(:final value):
              final l = letterNamed(value);
              // A name that says nothing (g12): better none than a guess.
              _named[code++] = l ?? '';
          }
        }
      }
    }
    if (name == 'ZapfDingbats') {
      _base = '';
      _named.addAll(const {
        0x33: '✓', 0x34: '✔', 0x35: '✕', 0x36: '✖', 0x37: '✗', 0x38: '✘', //
        0x6c: '●', 0x6e: '■', 0x6f: '❏', 0x71: '❑', 0x75: '◆', 0x48: '★',
      });
    } else if (name.startsWith('Symbol')) {
      _named[0xb7] = '•';
      _named[0xa7] = '▪';
    } else if (name.startsWith('Wingdings')) {
      _base = '';
      _named.addAll(const {
        0xa7: '▪', 0xa8: '□', 0xfc: '✓', 0xfb: '✗', 0xfe: '☑', 0x6c: '●', //
        0x6e: '■', 0x6f: '□', 0x76: '❖', 0xd8: '➢', 0xfd: '☒',
      });
    }
  }

  void _wide(PdfDictMap dict, PdfDictMap own, PdfDictMap? about) {
    final how = _pdf.resolve(dict['Encoding']);
    if (how is PdfStreamObject) {
      _cids = _CMap.read(_pdf.unpack(how) ?? Uint8List(0));
    } else if (how is PdfName && RegExp('^Uni.*(UCS2|UTF16)').hasMatch(how.value)) {
      _unicodeCodes = true;
    }
    _other = (_number(own['DW']) ?? 1000) * .001;
    final w = _pdf.resolve(own['W']);
    if (w is List) {
      for (var i = 0; i + 1 < w.length;) {
        final from = _number(w[i])?.toInt();
        if (from == null) break;
        final next = _pdf.resolve(w[i + 1]);
        if (next is List) {
          for (final (k, v) in next.indexed) {
            final n = _number(v);
            if (n != null) _widths[from + k] = n * .001;
          }
          i += 2;
        } else {
          final to = _number(next)?.toInt();
          final n = i + 2 < w.length ? _number(w[i + 2]) : null;
          if (to == null || n == null) break;
          for (var c = from; c <= to && c - from < 70000; c++) {
            _widths[c] = n * .001;
          }
          i += 3;
        }
      }
    }
    // Nothing says what the codes are: the font itself may.
    if (_says == null) {
      final file = _pdf.resolve(about?['FontFile2']);
      if (file is PdfStreamObject) {
        final bytes = _pdf.unpack(file);
        final letters = bytes == null ? null : CharMap.of(bytes);
        _byGlyph = letters?.backwards();
      }
      final map = _pdf.resolve(own['CIDToGIDMap']);
      if (map is PdfStreamObject) _toGlyph = _pdf.unpack(map);
    }
  }

  /// The letters of [s].
  Iterable<Shown> read(Uint8List s) sync* {
    if (!_two) {
      for (final code in s) {
        var text = _says?.text(code, 1);
        text ??= switch (_named[code]) {
          null => letterOf(_base, code),
          '' => null,
          final t => t,
        };
        yield (
          code: code,
          text: _fine(text),
          width: _measured ? _measure(text) : _widths[code] ?? _other,
          space: code == 32,
        );
      }
      return;
    }
    final spaces = _cids?.lengths ?? _says?.lengths;
    var i = 0;
    while (i < s.length) {
      final n = _cids == null && !_unicodeCodes
          ? 2
          : _length(s, i, spaces) ?? 2;
      var code = 0;
      for (var k = 0; k < n && i + k < s.length; k++) {
        code = code << 8 | s[i + k];
      }
      i += n;
      final cid = _cids?.number(code, n) ?? code;
      String? text = _says?.text(code, n);
      if (text == null && _unicodeCodes) text = String.fromCharCode(code);
      if (text == null && _byGlyph != null) {
        final map = _toGlyph;
        final glyph = map != null && 2 * cid + 1 < map.length
            ? map[2 * cid] << 8 | map[2 * cid + 1]
            : cid;
        final u = _byGlyph![glyph];
        if (u != null) text = String.fromCharCode(u);
      }
      yield (
        code: code,
        text: _fine(text),
        width: _widths[cid] ?? _other,
        space: n == 1 && code == 32,
      );
    }
  }

  static int? _length(Uint8List s, int at, List<(int, int, int)>? spaces) {
    if (spaces == null) return null;
    var code = 0;
    for (var n = 1; n <= 4 && at + n <= s.length; n++) {
      code = code << 8 | s[at + n - 1];
      if (spaces.any((r) => r.$1 == n && code >= r.$2 && code <= r.$3)) {
        return n;
      }
    }
    return null;
  }

  static String? _fine(String? t) {
    if (t == null || t.isEmpty) return null;
    final c = t.codeUnitAt(0);
    // Nothing, "not a letter", or the font's own private signs.
    if (c == 0 || c == 0xfffd || (c >= 0xe000 && c < 0xf8ff)) {
      return const {0xf0b7: '•', 0xf0a7: '▪', 0xf0fc: '✓', 0xf0d8: '➢'}[c];
    }
    return const {
          'ﬁ': 'fi', 'ﬂ': 'fl', 'ﬀ': 'ff', 'ﬃ': 'ffi', 'ﬄ': 'ffl', //
        }[t] ??
        t;
  }

  /// One of the fonts every reader has, which files don't say the widths
  /// of: the app's own are as wide.
  double _measure(String? text) {
    if (text == null) return .5;
    if (family == 'Courier New') return .6;
    return _known['$text$bold$italic$family'] ??= _ink
        .line(text, 1, bold: bold, italic: italic, font: family)
        .width;
  }

  final _known = <String, double>{};
}

/// A table in a font from codes to letters, or to numbers.
class _CMap {
  final _text = <int, String>{};
  final _ranges = <(int, int, int)>[];
  final _numbers = <int, int>{};

  /// How many bytes codes have: bytes, from, to.
  final lengths = <(int, int, int)>[];

  static int _value(PdfText t) {
    var v = 0;
    for (final b in t.bytes.take(4)) {
      v = v << 8 | b;
    }
    return v;
  }

  static String _utf16(Uint8List b) => String.fromCharCodes([
    for (var i = 0; i + 1 < b.length; i += 2) b[i] << 8 | b[i + 1],
  ]);

  static _CMap read(Uint8List d) {
    final out = _CMap();
    final lexer = PdfLexer(d);
    var args = <Object?>[];
    var steps = 0;
    try {
      while (steps++ < 500000) {
        lexer.skipSpace();
        if (lexer.atEnd) break;
        final o = lexer.object();
        if (o is! PdfWord) {
          args.add(o);
          continue;
        }
        switch (o.word) {
          case 'endcodespacerange':
            for (var i = 0; i + 1 < args.length; i += 2) {
              final a = args[i], b = args[i + 1];
              if (a is PdfText && b is PdfText) {
                out.lengths.add((a.bytes.length, _value(a), _value(b)));
              }
            }
          case 'endbfchar':
            for (var i = 0; i + 1 < args.length; i += 2) {
              final a = args[i], b = args[i + 1];
              if (a is PdfText && b is PdfText) {
                out._text[_value(a)] = b.bytes.length == 1
                    ? String.fromCharCode(b.bytes[0])
                    : _utf16(b.bytes);
              }
            }
          case 'endbfrange':
            for (var i = 0; i + 2 < args.length; i += 3) {
              final a = args[i], b = args[i + 1], to = args[i + 2];
              if (a is! PdfText || b is! PdfText) continue;
              final from = _value(a), last = _value(b);
              if (last < from || last - from > 70000) continue;
              if (to is List) {
                for (var k = 0; k <= last - from && k < to.length; k++) {
                  final t = to[k];
                  if (t is PdfText) out._text[from + k] = _utf16(t.bytes);
                }
              } else if (to is PdfText && to.bytes.isNotEmpty) {
                final units = [
                  if (to.bytes.length == 1)
                    to.bytes[0]
                  else
                    ..._utf16(to.bytes).codeUnits,
                ];
                for (var k = 0; k <= last - from; k++) {
                  out._text[from + k] = String.fromCharCodes([
                    ...units.take(units.length - 1),
                    (units.last + k) & 0xffff,
                  ]);
                }
              }
            }
          case 'endcidrange':
            for (var i = 0; i + 2 < args.length; i += 3) {
              final a = args[i], b = args[i + 1], to = args[i + 2];
              if (a is PdfText && b is PdfText && to is num) {
                out._ranges.add((_value(a), _value(b), to.toInt()));
              }
            }
          case 'endcidchar':
            for (var i = 0; i + 1 < args.length; i += 2) {
              final a = args[i], b = args[i + 1];
              if (a is PdfText && b is num) out._numbers[_value(a)] = b.toInt();
            }
        }
        args = [];
      }
    } catch (_) {
      // Damaged further on: what was read counts.
    }
    return out;
  }

  String? text(int code, int length) => _text[code];

  int? number(int code, int length) {
    final one = _numbers[code];
    if (one != null) return one;
    for (final (from, to, n) in _ranges) {
      if (code >= from && code <= to) return n + code - from;
    }
    return null;
  }
}
