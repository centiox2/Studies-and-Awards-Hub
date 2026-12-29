import 'dart:math' as math;
import 'dart:typed_data';

import '../ink.dart';
import '../pdf_objects.dart';
import '../pdf_reader.dart';
import 'pdf_font.dart';

/// A letter on a page. Places are in points from its top left, as it's
/// looked at; [y] is the line it stands on.
class Letter {
  Letter(
    this.text,
    this.x,
    this.y,
    this.width,
    this.size,
    this.font,
    this.color, {
    this.hidden = false,
  });
  final String text;
  final double x;
  final double y;
  final double width;
  final double size;

  /// Null: read from a picture.
  final PdfFont? font;
  final int color;

  /// Written unseen, over a scan.
  final bool hidden;
}

/// A straight line or bar, for the boxes of tables.
class Rule {
  const Rule(this.left, this.top, this.right, this.bottom, this.color);
  final double left;
  final double top;
  final double right;
  final double bottom;
  final int color;
}

/// A picture on a page.
class Placed {
  const Placed(
    this.left,
    this.top,
    this.width,
    this.height,
    this.stream, {
    this.upright = true,
  });
  final double left;
  final double top;
  final double width;
  final double height;
  final PdfStreamObject? stream;

  /// Not turned, mirrored or slanted.
  final bool upright;
}

/// Everything on a page that a document can be made of again.
class PageMarks {
  PageMarks(this.width, this.height);
  final double width;
  final double height;
  final letters = <Letter>[];
  final rules = <Rule>[];

  /// The space that small slanted lines take, as of a tick or a cross.
  final slants = <Rule>[];

  /// Coloured boxes behind things.
  final fills = <Rule>[];
  final pictures = <Placed>[];

  /// Letters whose font doesn't say what they are.
  int unknown = 0;

  /// Letters written up the side or slanted.
  final turned = StringBuffer();

  /// Drawn shapes that aren't lines or boxes.
  int drawings = 0;

  /// It's a picture of a page, or its letters can't be known.
  bool get needsReading {
    final n = letters.length;
    if (unknown > 5 && unknown > n * .25) return true;
    if (n > 25) return false;
    return pictures.any((p) => p.width * p.height > width * height * .35);
  }
}

typedef _M = List<double>;

_M _times(_M a, _M b) => [
  a[0] * b[0] + a[1] * b[2],
  a[0] * b[1] + a[1] * b[3],
  a[2] * b[0] + a[3] * b[2],
  a[2] * b[1] + a[3] * b[3],
  a[4] * b[0] + a[5] * b[2] + b[4],
  a[4] * b[1] + a[5] * b[3] + b[5],
];

/// From a page's own places to those on it as it's looked at, from its top
/// left and downwards.
List<double> seenFrom(PdfPageInfo p) {
  final [l, b, r, t] = p.box;
  return switch (p.rotate) {
    90 => [0, 1, 1, 0, -b, -l],
    180 => [-1, 0, 0, 1, r, -b],
    270 => [0, -1, -1, 0, t, r],
    _ => [1, 0, 0, -1, -l, t],
  };
}

class _State {
  _State(this.m);
  _State.of(_State s)
    : m = s.m,
      font = s.font,
      size = s.size,
      between = s.between,
      word = s.word,
      wide = s.wide,
      leading = s.leading,
      rise = s.rise,
      mode = s.mode,
      fill = s.fill,
      stroke = s.stroke,
      fillInk = s.fillInk,
      strokeInk = s.strokeInk;

  _M m;
  PdfFont? font;
  double size = 0;
  double between = 0;
  double word = 0;
  double wide = 1;
  double leading = 0;
  double rise = 0;
  int mode = 0;
  int fill = 0;
  int stroke = 0;

  /// Numbers for a colour say how much ink, not how light it is.
  bool fillInk = false;
  bool strokeInk = false;
}

/// Reads the pages of a PDF: letters, lines and pictures, and where.
class PageReader {
  PageReader(this.pdf, this.ink);

  final PdfReader pdf;
  final Ink ink;
  final _fonts = <Object, PdfFont?>{};
  int _steps = 0;

  /// Page [index]. An odd one gives what could be read of it.
  PageMarks page(int index) {
    final p = pdf.pages[index];
    final out = PageMarks(p.width, p.height);
    final c = pdf.resolve(p.dict['Contents']);
    final parts = BytesBuilder();
    for (final s in c is List ? c : [c]) {
      final o = pdf.resolve(s);
      if (o is! PdfStreamObject) continue;
      parts
        ..add(pdf.unpack(o) ?? Uint8List(0))
        ..addByte(10);
    }
    _steps = 0;
    _run(
      parts.takeBytes(),
      pdf.dictOf(p.dict['Resources']) ?? const {},
      _State(seenFrom(p)),
      out,
      0,
    );
    return out;
  }

  PdfFont? _font(PdfDictMap resources, String name) {
    final o = pdf.dictOf(resources['Font'])?[name];
    if (o == null) return null;
    return _fonts.putIfAbsent(o is PdfRef ? o.number : o, () {
      final d = pdf.dictOf(o);
      return d == null ? null : PdfFont(pdf, d, ink);
    });
  }

  static double _d(Object? o) => o is num ? o.toDouble() : 0;

  void _run(
    Uint8List content,
    PdfDictMap resources,
    _State start,
    PageMarks out,
    int depth,
  ) {
    var s = _State.of(start);
    final saved = <_State>[];
    final args = <Object?>[];
    final lexer = PdfLexer(content);
    var tm = const [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];
    var line = tm;

    // The path being made, as straight parts.
    final lines = <(double, double, double, double)>[];
    final boxes = <(double, double, double, double)>[];
    var curved = false;
    double x0 = 0, y0 = 0, x = 0, y = 0;

    // Text said in another way than it's drawn.
    final said = <(String?, bool)>[];
    String? instead;
    var used = false;

    (double, double) at(double x, double y) =>
        (s.m[0] * x + s.m[2] * y + s.m[4], s.m[1] * x + s.m[3] * y + s.m[5]);

    void show(Uint8List bytes) {
      final font = s.font;
      if (font == null) return;
      for (final g in font.read(bytes)) {
        final trm = _times(
          _times([s.size * s.wide, 0, 0, s.size, 0, s.rise], tm),
          s.m,
        );
        final go =
            (g.width * s.size + s.between + (g.space ? s.word : 0)) * s.wide;
        var text = g.text;
        if (instead != null) {
          text = used ? '' : instead;
          used = true;
        }
        final long = math.sqrt(trm[0] * trm[0] + trm[1] * trm[1]);
        final tall = math.sqrt(trm[2] * trm[2] + trm[3] * trm[3]);
        if (text == null) {
          if (g.width > 0) out.unknown++;
        } else if (text.isNotEmpty && long > 0) {
          final straight = trm[0] > 0 && trm[1].abs() < long * .05;
          if (trm[4] < -20 ||
              trm[4] > out.width + 20 ||
              trm[5] < -5 ||
              trm[5] > out.height + 20) {
            // Off the page.
          } else if (straight) {
            out.letters.add(
              Letter(
                text,
                trm[4],
                trm[5],
                g.width * long,
                tall,
                font,
                s.fill,
                hidden: s.mode == 3,
              ),
            );
          } else {
            out.turned.write(text);
          }
        }
        tm = _times([1, 0, 0, 1, go, 0], tm);
      }
    }

    void move(double by) => tm = _times([
      1, 0, 0, 1, -by / 1000 * s.size * s.wide, 0, //
    ], tm);

    void next(double dx, double dy) => tm = line = _times([
      1, 0, 0, 1, dx, dy, //
    ], line);

    void paint({required bool stroke, required bool fill}) {
      if (fill) {
        for (final (l, t, r, b) in boxes) {
          final thin = math.min((r - l).abs(), (b - t).abs()) <= 3;
          final box = Rule(
            math.min(l, r),
            math.min(t, b),
            math.max(l, r),
            math.max(t, b),
            s.fill,
          );
          (thin ? out.rules : out.fills).add(box);
        }
      }
      if (stroke) {
        for (final (l, t, r, b) in [
          ...lines,
          for (final (l, t, r, b) in boxes) ...[
            (l, t, r, t),
            (l, b, r, b),
            (l, t, l, b),
            (r, t, r, b),
          ],
        ]) {
          if ((l - r).abs() > .8 && (t - b).abs() > .8) {
            curved = true; // Slanted.
            if ((l - r).abs() < 20 && (t - b).abs() < 20) {
              out.slants.add(
                Rule(
                  math.min(l, r),
                  math.min(t, b),
                  math.max(l, r),
                  math.max(t, b),
                  s.stroke,
                ),
              );
            }
            continue;
          }
          out.rules.add(
            Rule(
              math.min(l, r),
              math.min(t, b),
              math.max(l, r),
              math.max(t, b),
              s.stroke,
            ),
          );
        }
      }
      if (curved || (fill && !stroke && lines.length > 1)) out.drawings++;
      lines.clear();
      boxes.clear();
      curved = false;
    }

    while (true) {
      lexer.skipSpace();
      if (lexer.atEnd || _steps++ > 4000000) return;
      final Object? o;
      try {
        o = lexer.object();
      } on FormatException {
        return;
      }
      if (o is! PdfWord) {
        if (args.length < 60) args.add(o);
        continue;
      }
      double n(int fromEnd) =>
          _d(args.length >= fromEnd ? args[args.length - fromEnd] : null);
      switch (o.word) {
        case 'q':
          if (saved.length < 500) saved.add(_State.of(s));
        case 'Q':
          if (saved.isNotEmpty) s = saved.removeLast();
        case 'cm':
          s.m = _times([for (var i = 6; i > 0; i--) n(i)], s.m);
        case 'BT':
          tm = line = const [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];
        case 'Tf':
          final name = args.length > 1 ? args[args.length - 2] : null;
          if (name is PdfName) s.font = _font(resources, name.value);
          s.size = n(1);
        case 'gs':
          final name = args.lastOrNull;
          final g = name is PdfName
              ? pdf.dictOf(pdf.dictOf(resources['ExtGState'])?[name.value])
              : null;
          final f = pdf.resolve(g?['Font']);
          if (f is List && f.length > 1) {
            final d = pdf.dictOf(f[0]);
            if (d != null) {
              final key = f[0] is PdfRef ? (f[0]! as PdfRef).number : f[0]!;
              s.font = _fonts.putIfAbsent(key, () => PdfFont(pdf, d, ink));
            }
            s.size = _d(pdf.resolve(f[1]));
          }
        case 'Tc':
          s.between = n(1);
        case 'Tw':
          s.word = n(1);
        case 'Tz':
          s.wide = n(1) / 100;
        case 'TL':
          s.leading = n(1);
        case 'Ts':
          s.rise = n(1);
        case 'Tr':
          s.mode = n(1).toInt();
        case 'Td':
          next(n(2), n(1));
        case 'TD':
          s.leading = -n(1);
          next(n(2), n(1));
        case 'Tm':
          tm = line = [for (var i = 6; i > 0; i--) n(i)];
        case 'T*':
          next(0, -s.leading);
        case 'Tj':
          if (args.lastOrNull case final PdfText t) show(t.bytes);
        case "'":
          next(0, -s.leading);
          if (args.lastOrNull case final PdfText t) show(t.bytes);
        case '"':
          s.word = n(3);
          s.between = n(2);
          next(0, -s.leading);
          if (args.lastOrNull case final PdfText t) show(t.bytes);
        case 'TJ':
          if (args.lastOrNull case final List<Object?> l) {
            for (final t in l) {
              if (t is PdfText) show(t.bytes);
              if (t is num) move(t.toDouble());
            }
          }
        case 'g':
          s.fill = _color([n(1)]);
        case 'G':
          s.stroke = _color([n(1)]);
        case 'rg':
          s.fill = _color([n(3), n(2), n(1)]);
        case 'RG':
          s.stroke = _color([n(3), n(2), n(1)]);
        case 'k':
          s.fill = _color([n(4), n(3), n(2), n(1)]);
        case 'K':
          s.stroke = _color([n(4), n(3), n(2), n(1)]);
        case 'cs':
          s.fill = 0;
          s.fillInk = _ink(resources, args.lastOrNull);
        case 'CS':
          s.stroke = 0;
          s.strokeInk = _ink(resources, args.lastOrNull);
        case 'sc' || 'scn':
          s.fill = _color([for (final a in args) ?_num(a)], ink: s.fillInk);
        case 'SC' || 'SCN':
          s.stroke = _color([for (final a in args) ?_num(a)], ink: s.strokeInk);
        case 'm':
          (x0, y0) = (x, y) = at(n(2), n(1));
        case 'l':
          final (tx, ty) = at(n(2), n(1));
          if (lines.length < 5000) lines.add((x, y, tx, ty));
          (x, y) = (tx, ty);
        case 'c' || 'v' || 'y':
          (x, y) = at(n(2), n(1));
          curved = true;
        case 'h':
          if (x != x0 || y != y0) lines.add((x, y, x0, y0));
          (x, y) = (x0, y0);
        case 're':
          final (l, t) = at(n(4), n(3));
          final (r, b) = at(n(4) + n(2), n(3) + n(1));
          if (s.m[1].abs() < 1e-6 && s.m[2].abs() < 1e-6 ||
              s.m[0].abs() < 1e-6 && s.m[3].abs() < 1e-6) {
            if (boxes.length < 5000) boxes.add((l, t, r, b));
          } else {
            curved = true;
          }
          (x0, y0) = (x, y) = (l, t);
        case 'S' || 's':
          if (o.word == 's') lines.add((x, y, x0, y0));
          paint(stroke: true, fill: false);
        case 'f' || 'F' || 'f*':
          paint(stroke: false, fill: true);
        case 'B' || 'B*' || 'b' || 'b*':
          paint(stroke: true, fill: true);
        case 'n':
          lines.clear();
          boxes.clear();
          curved = false;
        case 'BDC' || 'BMC':
          var what = args.lastOrNull;
          if (o.word == 'BDC' && what is PdfName) {
            what = pdf.dictOf(resources['Properties'])?[what.value];
          }
          final text = o.word == 'BDC'
              ? pdf.resolve(pdf.dictOf(what)?['ActualText'])
              : null;
          said.add((instead, used));
          if (text is PdfText) {
            instead = text.text;
            used = false;
          }
        case 'EMC':
          if (said.isNotEmpty) {
            final was = said.removeLast();
            instead = was.$1;
            used = was.$2;
          }
        case 'Do':
          final name = args.lastOrNull;
          final drawn = name is PdfName
              ? pdf.resolve(pdf.dictOf(resources['XObject'])?[name.value])
              : null;
          if (drawn is! PdfStreamObject) break;
          final kind = pdf.resolve(drawn.dict['Subtype']);
          if (kind == const PdfName('Image')) {
            _picture(s.m, drawn, out);
          } else if (kind == const PdfName('Form') && depth < 8) {
            final m = pdf.resolve(drawn.dict['Matrix']);
            final inside = _State.of(s);
            if (m is List && m.length == 6) {
              inside.m = _times([for (final v in m) _d(pdf.resolve(v))], s.m);
            }
            _run(
              pdf.unpack(drawn) ?? Uint8List(0),
              pdf.dictOf(drawn.dict['Resources']) ?? resources,
              inside,
              out,
              depth + 1,
            );
          }
        case 'BI':
          // A small picture written in the page itself.
          var i = lexer.pos;
          while (i + 3 < content.length &&
              !(PdfLexer.isSpace(content[i]) &&
                  content[i + 1] == 0x45 &&
                  content[i + 2] == 0x49 &&
                  PdfLexer.isSpace(content[i + 3]))) {
            i++;
          }
          lexer.pos = math.min(content.length, i + 3);
          _picture(s.m, null, out);
      }
      args.clear();
    }
  }

  static double? _num(Object? o) => o is num ? o.toDouble() : null;

  /// Whether a colour of the kind [name] is an amount of one ink.
  bool _ink(PdfDictMap resources, Object? name) {
    if (name is! PdfName) return false;
    final kind = pdf.resolve(pdf.dictOf(resources['ColorSpace'])?[name.value]);
    return kind is List &&
        kind.isNotEmpty &&
        pdf.resolve(kind.first) == const PdfName('Separation');
  }

  static int _color(List<double> v, {bool ink = false}) {
    int one(double x) => (x.clamp(0, 1) * 255).round();
    switch (v.length) {
      case 1:
        final g = one(ink ? 1 - v[0] : v[0]);
        return g << 16 | g << 8 | g;
      case 3:
        return one(v[0]) << 16 | one(v[1]) << 8 | one(v[2]);
      case 4:
        int ink(double c) => one((1 - c.clamp(0, 1)) * (1 - v[3].clamp(0, 1)));
        return ink(v[0]) << 16 | ink(v[1]) << 8 | ink(v[2]);
    }
    return 0;
  }

  void _picture(_M m, PdfStreamObject? stream, PageMarks out) {
    final xs = [m[4], m[4] + m[0], m[4] + m[2], m[4] + m[0] + m[2]];
    final ys = [m[5], m[5] + m[1], m[5] + m[3], m[5] + m[1] + m[3]];
    final l = xs.reduce(math.min), r = xs.reduce(math.max);
    final t = ys.reduce(math.min), b = ys.reduce(math.max);
    if (r <= 0 || b <= 0 || l >= out.width || t >= out.height) return;
    if (out.pictures.length >= 2000) return;
    out.pictures.add(
      Placed(
        l,
        t,
        r - l,
        b - t,
        stream,
        upright: m[0] > 0 && m[3] < 0 && m[1].abs() < .01 && m[2].abs() < .01,
      ),
    );
  }
}
