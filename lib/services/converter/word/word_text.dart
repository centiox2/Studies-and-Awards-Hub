import 'dart:math' as math;
import 'dart:typed_data';

import '../jpeg.dart';
import 'word_fonts.dart';
import 'word_model.dart';
import 'word_ops.dart';
import 'word_reader.dart' show symbol;

/// Letters in one font and style, side by side.
class Chunk {
  Chunk(
    this.style,
    this.size,
    this.raise, {
    this.face,
    this.picture,
    this.sign,
    this.text = '',
    List<int>? glyphs,
    List<double>? widths,
  }) : glyphs = glyphs ?? [],
       widths = widths ?? [];

  final RunStyle style;
  final double size;
  final double raise;
  final Face? face;
  final WordPicture? picture;
  final String? sign;
  String text;
  final List<int> glyphs;
  final List<double> widths;

  double get width => widths.fold(0, (a, b) => a + b);
}

enum TokKind { word, space, tab, placeTab, stop, drawing, mark, soft }

/// The smallest piece of a line: a word, a space, a Tab ...
class Tok {
  Tok(
    this.kind,
    this.style, {
    this.chunks = const [],
    this.link,
    this.breakBefore = false,
    this.stop,
    this.drawing,
    this.note,
    this.name = '',
    this.align = 'left',
    this.leader = 'none',
    this.rtl = false,
  }) : width = drawing?.width ?? chunks.fold<double>(0, (a, c) => a + c.width);

  final TokKind kind;
  final RunStyle style;
  final List<Chunk> chunks;
  final String? link;

  /// A line may end before it.
  bool breakBefore;
  final BreakKind? stop;
  final Drawing? drawing;
  final NoteInline? note;
  final String name;
  final String align;
  final String leader;
  final bool rtl;
  double width;
}

/// How a font's line stands: over, under and between, in points.
typedef Rise = ({double up, double down, double gap});

/// Turns text into letters of fonts, measured.
class Shaper {
  Shaper(this.fonts);
  final WordFonts fonts;

  /// Pictures of what no font here can write; null: asked for.
  final pictures = <String, WordPicture?>{};

  /// Stands in until the device has drawn it.
  static final _asked = WordPicture(
    Pixels(1, 1, Uint8List(4)),
    0,
    width: 1,
    ascent: .9,
    descent: .3,
  );

  static const _symbols = ['symbol', 'wingdings', 'webdings'];

  static const _signs = {'☐', '☑', '☒', '✓', '✔', '✗', '✘', '➢', '❖', '◆'};

  static bool complex(int c) =>
      c >= 0x590 && c < 0x10a0 ||
      c >= 0x1780 && c < 0x1800 ||
      c >= 0xfb1d && c < 0xfe00 ||
      c >= 0xfe70 && c < 0xfeff;

  static bool rtl(int c) =>
      c >= 0x590 && c < 0x900 ||
      c >= 0xfb1d && c < 0xfe00 ||
      c >= 0xfe70 && c < 0xfeff;

  static bool wide(int c) =>
      c >= 0x2e80 && c < 0xa000 ||
      c >= 0xac00 && c < 0xd7b0 ||
      c >= 0xf900 && c < 0xfb00 ||
      c >= 0xff00 && c < 0xfff0 ||
      c >= 0x20000 && c < 0x30000;

  static String keyOf(String text, RunStyle s) =>
      '${s.bold ? 'b' : ''}${s.italic ? 'i' : ''}|${s.color ?? 0}|$text';

  Rise rise(RunStyle s, {double? size}) {
    final t = fonts.face(s.font, bold: s.bold, italic: s.italic).ttf;
    final z = size ?? s.size;
    return (up: t.ascent * z, down: t.descent * z, gap: t.gap * z);
  }

  /// Words already measured, by style: most of a text is the same few, so
  /// each takes memory once.
  final _known = <String, Map<String, List<Chunk>>>{};

  List<Chunk> _shaped(String text, RunStyle style) {
    final known = _known[style.key] ??= {};
    final done = known[text];
    if (done != null) return done;
    final made = shape(text, style);
    // A picture that's asked for comes later.
    if (made.any((c) => identical(c.picture, _asked))) return made;
    if (known.length > 20000) known.clear();
    return known[text] = made;
  }

  /// [text] in [style], as few pieces as its fonts allow.
  List<Chunk> shape(String text, RunStyle style) {
    final out = <Chunk>[];
    var size = style.size, raise = style.raise;
    if (style.vert == 'superscript') {
      raise += size * .33;
      size *= .65;
    } else if (style.vert == 'subscript') {
      raise -= size * .14;
      size *= .65;
    }
    if (text.runes.any(complex)) {
      return [_picture(text, style, size, raise)];
    }
    final main = fonts.face(style.font, bold: style.bold, italic: style.italic);
    for (final rune in text.runes) {
      var c = rune;
      var z = size;
      if (style.caps || style.smallCaps) {
        final upper = String.fromCharCode(c).toUpperCase();
        if (upper.runes.length == 1 && upper.runes.first != c) {
          c = upper.runes.first;
          if (!style.caps) z = size * .8;
        }
      }
      // A hyphen that keeps words together, and joiners that aren't seen.
      if (c == 0x2011) c = 0x2d;
      if (c == 0x200b || c == 0x200c || c == 0x200d || c == 0x2060) continue;
      if (c == 0xfe0f || c == 0xfe0e || c == 0x200e || c == 0x200f) continue;
      if (c < 0x20) continue;
      Face? face = main;
      var s = String.fromCharCode(c);
      // Bullets and ticks of Symbol and Wingdings: from that font where the
      // device has it, or else the ordinary letter that looks the same.
      final odd = _symbols.any(style.font.toLowerCase().startsWith);
      if (odd || c >= 0xf000 && c < 0xf100) {
        s = symbol(style.font, c);
        final own = odd
            ? fonts.installed(
                style.font,
                bold: style.bold,
                italic: style.italic,
              )
            : null;
        if (own != null && own.ttf.glyph(c) != 0) {
          face = own;
        } else {
          c = s.runes.first;
        }
      }
      if (wide(c) && style.fontEast != null) {
        final own = fonts.installed(
          style.fontEast!,
          bold: style.bold,
          italic: style.italic,
        );
        if (own != null && own.ttf.glyph(c) != 0) face = own;
      }
      var g = face.ttf.glyph(c);
      if (g == 0 && c == 0xa0) g = face.ttf.glyph(0x20);
      if (g == 0) {
        face = _signs.contains(s)
            ? null
            : fonts.having(c, bold: style.bold, italic: style.italic);
        g = face?.ttf.glyph(c) ?? 0;
      }
      if (face == null) {
        out.add(
          _signs.contains(s)
              ? Chunk(
                  style,
                  z,
                  raise,
                  sign: s,
                  text: s,
                  widths: [z * .85 * style.scale + style.spacing],
                )
              : _picture(s, style, z, raise),
        );
        continue;
      }
      final w = face.ttf.width(g) * z * style.scale + style.spacing;
      face.used[g] ??= s;
      final last = out.lastOrNull;
      if (last != null &&
          identical(last.face, face) &&
          last.size == z &&
          last.picture == null &&
          last.sign == null) {
        last.glyphs.add(g);
        last.widths.add(w);
        last.text += s;
      } else {
        out.add(
          Chunk(style, z, raise, face: face, text: s, glyphs: [g], widths: [w]),
        );
      }
    }
    return out;
  }

  Chunk _picture(String text, RunStyle style, double size, double raise) {
    final p = pictures.putIfAbsent(keyOf(text, style), () => null);
    return Chunk(
      style,
      size,
      raise,
      picture: p ?? _asked,
      text: text,
      widths: [(p?.width ?? 1) * size],
    );
  }

  /// [text] cut into words and spaces.
  List<Tok> words(String text, RunStyle style, {String? link}) {
    final out = <Tok>[];
    final now = StringBuffer();
    var kind = 0;
    var after = false;
    void flush() {
      if (now.isEmpty) return;
      final t = '$now';
      now.clear();
      out.add(
        Tok(
          kind == 1 ? TokKind.space : TokKind.word,
          style,
          chunks: _shaped(t, style),
          link: link,
          breakBefore: after,
          rtl: t.runes.any(rtl),
        ),
      );
      after = false;
    }

    final runes = text.runes.toList();
    for (var i = 0; i < runes.length; i++) {
      final c = runes[i];
      if (c == 0xad) {
        flush();
        out.add(Tok(TokKind.soft, style, chunks: shape('-', style)));
        continue;
      }
      if (c == 0x200b) {
        flush();
        after = true;
        continue;
      }
      final space = c == 0x20 || c >= 0x2000 && c <= 0x200a && c != 0x2007;
      if ((space ? 1 : 0) != kind) {
        flush();
        kind = space ? 1 : 0;
      }
      if (wide(c)) {
        // A line may end between any two of these, but not before a stop.
        const stops = '、。，．）」』】〉》！？：；';
        flush();
        after = !stops.contains(String.fromCharCode(c));
        now.writeCharCode(c);
        flush();
        after = true;
        continue;
      }
      now.writeCharCode(c);
      final next = i + 1 < runes.length ? runes[i + 1] : 0;
      final number = next >= 0x30 && next <= 0x39 && now.length == 1;
      if ((c == 0x2d && !number || c == 0x2013 || c == 0x2014) &&
          next != 0 &&
          next != 0x20) {
        flush();
        after = true;
      }
    }
    flush();
    return out;
  }

  /// A word cut so its start is no wider than [room] (one letter at least).
  (Tok, Tok)? cut(Tok t, double room) {
    if (t.kind != TokKind.word) return null;
    var x = 0.0, n = 0;
    final all = t.chunks.fold(0, (a, c) => a + c.widths.length);
    for (final c in t.chunks) {
      for (final w in c.widths) {
        // Added up another way, so it can differ by a hair.
        if (n > 0 && x + w > room + .01) {
          return _cutAt(t, n);
        }
        x += w;
        n++;
      }
    }
    return n < all ? _cutAt(t, math.max(1, n)) : null;
  }

  (Tok, Tok) _cutAt(Tok t, int n) {
    final a = <Chunk>[], b = <Chunk>[];
    var left = n;
    for (final c in t.chunks) {
      final k = c.widths.length;
      if (left >= k) {
        a.add(c);
      } else if (left <= 0 || c.face == null) {
        b.add(c);
      } else {
        Chunk part(int from, int to) => Chunk(
          c.style,
          c.size,
          c.raise,
          face: c.face,
          text: String.fromCharCodes(c.text.runes.skip(from).take(to - from)),
          glyphs: c.glyphs.sublist(from, to),
          widths: c.widths.sublist(from, to),
        );
        a.add(part(0, left));
        b.add(part(left, k));
      }
      left -= k;
    }
    return (
      Tok(
        TokKind.word,
        t.style,
        chunks: a,
        link: t.link,
        breakBefore: t.breakBefore,
        rtl: t.rtl,
      ),
      Tok(
        TokKind.word,
        t.style,
        chunks: b,
        link: t.link,
        breakBefore: true,
        rtl: t.rtl,
      ),
    );
  }
}
