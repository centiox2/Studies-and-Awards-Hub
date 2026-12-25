import 'dart:math' as math;

import '../converter_problem.dart';
import 'word_fonts.dart';
import 'word_model.dart';
import 'word_ops.dart';
import 'word_styles.dart';
import 'word_text.dart';

/// Where text can't go: a picture it flows round.
class _Block {
  const _Block(
    this.left,
    this.top,
    this.right,
    this.bottom, {
    this.side = 'bothSides',
    this.across = false,
  });
  final double left;
  final double top;
  final double right;
  final double bottom;
  final String side;

  /// Text goes over and under it only.
  final bool across;
}

/// The page round a stretch of text, seen from its own top left corner;
/// null sides aren't known there (in a table cell).
class _Ground {
  const _Ground({
    required this.width,
    this.pageLeft = 0,
    this.pageTop = 0,
    this.pageWidth,
    this.pageHeight,
    this.marginLeft = 0,
    this.marginTop = 0,
    this.marginWidth,
    this.marginHeight,
  });
  final double width;
  final double pageLeft;
  final double pageTop;
  final double? pageWidth;
  final double? pageHeight;
  final double marginLeft;
  final double marginTop;
  final double? marginWidth;
  final double? marginHeight;
}

typedef _Paint = void Function(double x, double y, WordPage page);

/// Something that stays in one piece on a page, or can be cut in two.
class _Piece {
  _Piece(this.height, this.paint, {this.notes = const []});
  final double height;
  final _Paint paint;
  final List<NoteInline> notes;

  /// The part that fits in [room] and the rest; null when it can't be cut.
  (_Piece, _Piece)? cut(double room) => null;
}

class _Flow {
  final pieces = <(double y, _Piece piece)>[];
  double height = 0;

  /// The widest line.
  double wide = 0;

  void paint(double x, double y, WordPage page) {
    for (final (at, p) in pieces) {
      p.paint(x, y + at, page);
    }
  }
}

class _Placed {
  _Placed(this.tok, this.x, this.width) : at = x;
  final Tok tok;
  double x;

  /// Where it was put first, before the line was widened or turned round.
  final double at;
  double width;
}

class _Line {
  _Line(this.from);
  final int from;
  int to = 0;
  final toks = <_Placed>[];

  /// The room it had.
  double left = 0;
  double right = 0;

  /// Where its last letter ends.
  double end = 0;
  bool last = false;
  BreakKind? stop;

  /// Its spaces are narrowed a little, so one more word fits.
  bool tight = false;

  double up = 0;
  double down = 0;
  double height = 0;

  /// More of the same line, past a picture.
  _Line? more;
}

/// A paragraph ready to be put into lines.
class _Para {
  _Para(this.block, this.toks);
  final ParagraphBlock block;
  final List<Tok> toks;
}

class WordLayout {
  WordLayout(this.doc, this.fonts, {this.onProgress}) : shaper = Shaper(fonts);

  final WordDocument doc;
  final WordFonts fonts;
  final Shaper shaper;
  final void Function(int pages)? onProgress;

  final pages = <WordPage>[];
  String _pageNow = '1';
  String _pagesAll = '1';
  String _sectionAll = '1';
  int _deep = 0;

  // ---- Before laying out: letters that must be drawn as pictures ----

  /// Goes over all the text once, so [Shaper.pictures] says what's needed.
  void collect() {
    void walk(List<Block> blocks) {
      for (final b in blocks) {
        switch (b) {
          case ParagraphBlock():
            // In one piece, as it's drawn.
            if (b.label case final l?) shaper.shape(l.text, l.style);
            for (final i in b.items) {
              switch (i) {
                case TextInline():
                  shaper.words(i.text, i.style);
                case NoteInline():
                  walk(i.note);
                case DrawingInline():
                  void drawing(Drawing d) {
                    walk(d.blocks);
                    for (final p in d.parts) {
                      drawing(p.$3);
                    }
                  }
                  drawing(i.drawing);
                default:
              }
            }
          case TableBlock():
            for (final r in b.rows) {
              for (final c in r.cells) {
                walk(c.blocks);
              }
            }
        }
      }
    }

    for (final s in doc.sections) {
      walk(s.blocks);
      s.headers.values.forEach(walk);
      s.footers.values.forEach(walk);
    }
    walk(doc.endnotes);
  }

  // ---- Lines ----

  _Para _para(ParagraphBlock p) {
    final toks = <Tok>[];
    var after = false;
    void add(Tok t) {
      if (after) t.breakBefore = true;
      after = false;
      toks.add(t);
    }

    for (final i in p.items) {
      switch (i) {
        case TextInline():
          if (i.style.hidden) continue;
          for (final t in shaper.words(i.text, i.style, link: i.link)) {
            add(t);
            after = t.kind == TokKind.space;
          }
        case TabInline():
          add(Tok(TokKind.tab, i.style, breakBefore: true));
          after = true;
        case PlaceTabInline():
          add(
            Tok(
              TokKind.placeTab,
              i.style,
              align: i.align,
              leader: i.leader,
              breakBefore: true,
            ),
          );
          after = true;
        case BreakInline():
          add(Tok(TokKind.stop, i.style, stop: i.kind));
        case PageInline():
          final text = switch (i.what) {
            'page' => _pageNow,
            'pages' => _pagesAll,
            _ => _sectionAll,
          };
          add(Tok(TokKind.word, i.style, chunks: shaper.shape(text, i.style)));
        case NoteInline():
          add(
            Tok(
              TokKind.word,
              i.style,
              chunks: shaper.shape(i.number, i.style),
              note: i,
            ),
          );
        case MarkInline():
          toks.add(Tok(TokKind.mark, p.mark, name: i.name));
        case DrawingInline():
          if (i.drawing.anchor == null) {
            add(
              Tok(
                TokKind.drawing,
                i.style,
                drawing: i.drawing,
                link: i.link,
                breakBefore: true,
              ),
            );
            after = true;
          }
      }
    }
    return _Para(p, toks);
  }

  /// The free stretches at [y] between [left] and [right].
  static List<(double, double)> _free(
    List<_Block> blocks,
    double y,
    double height,
    double left,
    double right,
  ) {
    var out = [(left, right)];
    for (final b in blocks) {
      if (b.bottom <= y + .01 || b.top >= y + height - .01) continue;
      if (b.across) return const [];
      final next = <(double, double)>[];
      for (final (l, r) in out) {
        if (b.right <= l || b.left >= r) {
          next.add((l, r));
          continue;
        }
        final before = b.left - l, after = r - b.right;
        final keepLeft =
            b.side == 'left' ||
            b.side == 'bothSides' ||
            b.side == 'largest' && before >= after;
        final keepRight =
            b.side == 'right' ||
            b.side == 'bothSides' ||
            b.side == 'largest' && after > before;
        if (keepLeft && before > 0) next.add((l, b.left));
        if (keepRight && after > 0) next.add((b.right, r));
      }
      out = next;
    }
    // Word doesn't squeeze text into less than about an inch.
    return [
      for (final (l, r) in out)
        if (r - l >= math.min(72, right - left - .01)) (l, r),
    ];
  }

  /// The line starting at tok [from], at height [y]. [skip]: how far it had
  /// to go down to get past a picture.
  (_Line, double skip) _line(
    _Para para,
    int from,
    double y,
    double width,
    List<_Block> blocks,
  ) {
    final p = para.block;
    final first = from == 0;
    final left = p.rtl ? p.right : p.left;
    final right = width - (p.rtl ? p.left : p.right);
    final start = left + (first && !p.rtl ? p.first : 0);
    final stop = right - (first && p.rtl ? p.first : 0);
    final r = shaper.rise(p.mark);
    final guess = r.up + r.down;
    var skip = 0.0;
    var free = [(start, stop)];
    if (blocks.isNotEmpty) {
      while (true) {
        free = _free(blocks, y + skip, guess, start, stop);
        if (free.isNotEmpty) break;
        // Under the nearest thing in the way.
        final low = [
          for (final b in blocks)
            if (b.bottom > y + skip + .01 && b.top < y + skip + guess - .01)
              b.bottom,
        ];
        if (low.isEmpty) {
          free = [(start, stop)];
          break;
        }
        skip += math.max(.5, low.reduce(math.min) - (y + skip));
      }
    }
    final line = _fill(para, from, free.first.$1, free.first.$2, left);
    var end = line;
    for (final (l, r) in free.skip(1)) {
      if (end.last || end.stop != null) break;
      final more = _fill(para, end.to, l, r, left);
      if (more.toks.isEmpty) break;
      end.more = more;
      end = more;
    }
    _measure(para, line);
    return (line, skip);
  }

  _Line _fill(_Para para, int from, double start, double limit, double left) {
    final p = para.block, toks = para.toks;
    final line = _Line(from)
      ..left = start
      ..right = limit;
    // A narrow place still takes something, or it would never end.
    if (limit - start < 1) limit = start + 1;
    var x = start;
    if (from == 0 && p.label != null) x = _label(p, line, start, left);
    var i = from;
    // Where the line can end: tok, how many are placed, end of its text.
    int? cutAt;
    var cutToks = 0;
    var cutEnd = 0.0;
    line.end = x;
    // Something of the text is on it: its number doesn't count.
    var full = false;

    _Line finish(int to) {
      // Whatever happens, a line takes something, or it would never end.
      if (to <= from && from < toks.length) {
        final t = toks[from];
        line
          ..toks.add(_Placed(t, x, t.width))
          ..end = x + t.width;
        to = from + 1;
      }
      line
        ..to = to
        ..last = to >= toks.length;
      return line;
    }

    while (i < toks.length) {
      final t = toks[i];
      if (t.breakBefore && full) {
        cutAt = i;
        cutToks = line.toks.length;
        cutEnd = line.end;
      }
      switch (t.kind) {
        case TokKind.mark:
          line.toks.add(_Placed(t, x, 0));
        case TokKind.stop:
          line
            ..toks.add(_Placed(t, x, 0))
            ..stop = t.stop;
          return finish(i + 1);
        case TokKind.space:
          line.toks.add(_Placed(t, x, t.width));
          x += t.width;
          full = true;
        case TokKind.soft:
          // Seen only when the line ends here.
          line.toks.add(_Placed(t, x, 0));
          if (x + t.width <= limit + .01 && full) {
            cutAt = i + 1;
            cutToks = line.toks.length;
            cutEnd = x + t.width;
          }
        case TokKind.tab || TokKind.placeTab:
          final to = t.kind == TokKind.tab
              ? _tab(para, i, x, left, start, limit)
              : _placeTab(para, i, t, x, line.left, limit);
          if (to == null) {
            // Past the end: it starts the next line.
            if (full) return finish(i);
            line.toks.add(_Placed(t, x, 0));
          } else {
            line.toks.add(_Placed(t, x, to - x));
            x = to;
            line.end = x;
          }
          full = true;
        case TokKind.word || TokKind.drawing:
          if (x + t.width > limit + .05) {
            if (_squeezes(para, line, i, x, limit, cutAt == null, cutEnd)) {
              line.tight = true;
              limit = x + t.width;
              line.toks.add(_Placed(t, x, t.width));
              x = line.end = limit;
              break;
            }
            if (cutAt != null) {
              line.toks.length = cutToks;
              line.end = cutEnd;
              final last = line.toks.lastOrNull;
              if (last?.tok.kind == TokKind.soft) {
                last!.width = last.tok.width;
              }
              return finish(cutAt);
            }
            // One word wider than the line: cut where it's full.
            final parts = t.kind == TokKind.word
                ? shaper.cut(t, limit - x)
                : null;
            if (parts != null) {
              if (x + parts.$1.width > limit + .05 && full && from < i) {
                return finish(i);
              }
              toks.replaceRange(i, i + 1, [parts.$1, parts.$2]);
              line.toks.add(_Placed(parts.$1, x, parts.$1.width));
              line.end = x + parts.$1.width;
              return finish(i + 1);
            }
          }
          line.toks.add(_Placed(t, x, t.width));
          x += t.width;
          line.end = x;
          full = true;
      }
      i++;
    }
    return finish(i);
  }

  /// Whether the word at [i] joins a justified line it doesn't quite fit,
  /// as Word 2013 and later do: when narrowing the spaces takes less than
  /// widening them would, and under a fifth or so of their width.
  bool _squeezes(
    _Para para,
    _Line line,
    int i,
    double x,
    double limit,
    bool nowhereElse,
    double cutEnd,
  ) {
    if (doc.mode < 15 || nowhereElse || line.tight) return false;
    if (para.block.align != 'both') return false;
    final toks = para.toks;
    var after = i + 1;
    while (after < toks.length && toks[after].kind == TokKind.mark) {
      after++;
    }
    // Only a whole word, up to its space.
    if (after < toks.length &&
        toks[after].kind != TokKind.space &&
        toks[after].kind != TokKind.stop) {
      return false;
    }
    var spaces = 0.0;
    for (final t in line.toks) {
      if (t.tok.kind == TokKind.space) spaces += t.width;
      if (t.tok.kind == TokKind.tab || t.tok.kind == TokKind.placeTab) {
        return false;
      }
    }
    final over = x + toks[i].width - limit;
    return over < spaces * .22 && over < limit - cutEnd;
  }

  double _label(ParagraphBlock p, _Line line, double start, double left) {
    final l = p.label!;
    final chunks = shaper.shape(l.text, l.style);
    final t = Tok(TokKind.word, l.style, chunks: chunks);
    var x = start;
    if (l.align == 'right' || l.align == 'end') x -= t.width;
    if (l.align == 'center') x -= t.width / 2;
    line.toks.add(_Placed(t, x, t.width));
    x += t.width;
    if (l.suffix == 'space') {
      return x +
          shaper.shape(' ', l.style).fold<double>(0, (a, c) => a + c.width);
    }
    if (l.suffix == 'nothing') return x;
    if (x < left - .01) return left;
    for (final s in p.tabs) {
      if (s.at > x + .01) return s.at;
    }
    final d = doc.defaultTab;
    return ((x + .01) / d).floor() * d + d;
  }

  /// Where Tab number [i] goes from [x]; null when that's past the line.
  double? _tab(
    _Para para,
    int i,
    double x,
    double left,
    double start,
    double limit,
  ) {
    final p = para.block;
    final hanging = p.first < 0 && x < left - .01;
    TabStop? to;
    for (final s in p.tabs) {
      if (s.at > x + .01) {
        to = s;
        break;
      }
    }
    if (hanging && (to == null || to.at > left)) return left;
    if (to == null) {
      final d = doc.defaultTab;
      final at = ((x + .01) / d).floor() * d + d;
      return at > limit + .01 ? null : at;
    }
    if (to.kind == 'left' || to.kind == 'start' || to.kind == 'num') {
      return to.at > limit + .01 ? null : to.at;
    }
    // What follows, up to the next Tab, is set against the stop.
    final (width, point) = _following(para, i + 1);
    final at = switch (to.kind) {
      'center' => to.at - width / 2,
      'decimal' => to.at - point,
      _ => to.at - width,
    };
    // Set a little out of the line (page numbers often are): kept in it.
    final most = math.max(limit, to.at) - width;
    return math.max(x, math.min(at, most));
  }

  double _placeTab(
    _Para para,
    int i,
    Tok t,
    double x,
    double left,
    double right,
  ) {
    final (width, _) = _following(para, i + 1);
    return math.max(x, switch (t.align) {
      'center' => (left + right - width) / 2,
      'right' => right - width,
      _ => left,
    });
  }

  /// How wide the text from [i] to the next Tab is, and up to its decimal
  /// point.
  (double, double) _following(_Para para, int i) {
    var width = 0.0, spaces = 0.0;
    double? point;
    for (; i < para.toks.length; i++) {
      final t = para.toks[i];
      if (const {
        TokKind.tab,
        TokKind.placeTab,
        TokKind.stop,
      }.contains(t.kind)) {
        break;
      }
      if (t.kind == TokKind.mark || t.kind == TokKind.soft) continue;
      if (t.kind == TokKind.space) {
        spaces += t.width;
        continue;
      }
      width += spaces;
      spaces = 0;
      for (final c in t.chunks) {
        for (var k = 0; k < c.widths.length; k++) {
          if (point == null &&
              k < c.text.length &&
              c.text[k] == '.' &&
              c.widths.length == c.text.length) {
            point = width + c.widths.take(k).fold<double>(0, (a, b) => a + b);
          }
        }
      }
      width += t.width;
    }
    return (width, point ?? width);
  }

  /// How tall a line is, and where its letters stand.
  void _measure(_Para para, _Line line) {
    final p = para.block;
    var up = 0.0, down = 0.0, gap = 0.0, pictures = 0.0;
    void take(RunStyle s) {
      final r = shaper.rise(s);
      up = math.max(up, r.up + math.max(0, s.raise));
      down = math.max(down, r.down + math.max(0, -s.raise));
      gap = math.max(gap, r.gap);
    }

    for (_Line? l = line; l != null; l = l.more) {
      for (final t in l.toks) {
        switch (t.tok.kind) {
          case TokKind.drawing:
            pictures = math.max(pictures, _drawnHeight(t.tok.drawing!));
          case TokKind.mark:
            break;
          default:
            take(t.tok.style);
            for (final c in t.tok.chunks) {
              if (c.picture case final w?) {
                up = math.max(up, w.ascent * c.size);
                down = math.max(down, w.descent * c.size);
              }
            }
        }
      }
      // The paragraph's end has a size too.
      if (l.last) take(p.mark);
    }
    if (up == 0) take(p.mark);
    final letters = up + down + gap;
    up = math.max(up, pictures);
    final natural = up + down + gap;
    switch (p.lineRule) {
      case 'exact' when p.line > 0:
        line
          ..height = p.line
          ..up = p.line * .8;
      case 'atLeast':
        final h = math.max(natural, p.line);
        line
          ..height = h
          ..up = up + (h - natural);
      default:
        final m = p.lineRule == 'auto' && p.line > 0 ? p.line : 1.0;
        final extra = letters * (m - 1);
        line
          ..height = natural + extra
          ..up = m < 1 ? up + extra : up;
    }
    line.down = down;
  }

  // ---- Drawing a line ----

  static bool _dark(int c) =>
      (c >> 16 & 255) * .299 + (c >> 8 & 255) * .587 + (c & 255) * .114 < 110;

  int _ink(RunStyle s, int? behind) {
    if (s.color case final c?) return c;
    final b = s.highlight ?? s.shade ?? behind;
    return b != null && _dark(b) ? 0xffffff : 0;
  }

  void _paintLine(
    _Para para,
    _Line line,
    double x,
    double y,
    WordPage page,
    int? behind,
  ) {
    for (_Line? l = line; l != null; l = l.more) {
      _paintPart(para, l, x, y, y + line.up, page, behind);
    }
  }

  void _paintPart(
    _Para para,
    _Line line,
    double ox,
    double top,
    double base,
    WordPage page,
    int? behind,
  ) {
    final p = para.block;
    // Spaces the line ends with don't count.
    var n = line.toks.length;
    while (n > 0 &&
        const {
          TokKind.space,
          TokKind.mark,
          TokKind.stop,
        }.contains(line.toks[n - 1].tok.kind)) {
      n--;
    }
    final room = line.right - line.end;
    var align = switch (p.align) {
      'start' => p.rtl ? 'right' : 'left',
      'end' => p.rtl ? 'left' : 'right',
      'left' when p.rtl => 'right',
      'right' when p.rtl => 'left',
      'both' ||
      'distribute' ||
      'lowKashida' ||
      'mediumKashida' ||
      'highKashida' ||
      'thaiDistribute' => 'both',
      final a => a,
    };
    var shift = 0.0, each = 0.0, from = 0;
    if (align == 'both') {
      if (!line.tight &&
          (line.last && p.align != 'distribute' || line.stop != null)) {
        align = p.rtl ? 'right' : 'left';
      } else if (room > 0 || line.tight) {
        // Only spaces after the last Tab stretch.
        for (var i = 0; i < n; i++) {
          if (const {
            TokKind.tab,
            TokKind.placeTab,
          }.contains(line.toks[i].tok.kind)) {
            from = i + 1;
          }
        }
        if (from == 0 && line.from == 0 && p.label != null) from = 1;
        var spaces = 0;
        for (var i = from; i < n; i++) {
          final t = line.toks[i].tok;
          if (t.kind == TokKind.space) {
            spaces += t.chunks.fold(0, (a, c) => a + c.widths.length);
          }
        }
        if (spaces > 0) each = room / spaces;
      }
    }
    if (align == 'right') shift = math.max(0, room);
    if (align == 'center') shift = math.max(0, room / 2);

    var placed = [
      for (final t in line.toks.take(n)) _Placed(t.tok, t.at, t.width),
    ];
    if (each != 0) {
      var push = 0.0;
      for (final (i, t) in placed.indexed) {
        t.x += push;
        if (i >= from && t.tok.kind == TokKind.space) {
          final more =
              each * t.tok.chunks.fold(0, (a, c) => a + c.widths.length);
          t.width += more;
          push += more;
        }
      }
    }
    if (placed.any((t) => t.tok.rtl)) placed = _visual(placed, p.rtl);

    for (final (i, t) in placed.indexed) {
      final tok = t.tok, s = tok.style;
      final x = ox + t.x + shift;
      switch (tok.kind) {
        case TokKind.mark:
          page.main.add(MarkOp(x, top, tok.name));
          continue;
        case TokKind.stop:
          continue;
        case TokKind.drawing:
          final h = _drawnHeight(tok.drawing!);
          _drawing(tok.drawing!, x, base - h, page.main, page);
          if (tok.link case final to?) {
            page.main.add(LinkOp(x, base - h, t.width, h, to));
          }
          continue;
        case TokKind.tab || TokKind.placeTab:
          _leader(p, tok, x, t, base, page);
        case TokKind.soft:
          if (t.width == 0) continue;
        default:
      }
      final r = shaper.rise(s);
      if (s.highlight ?? s.shade case final c? when t.width > 0) {
        page.main.add(FillOp(x, base - r.up, t.width, r.up + r.down, c));
      }
      final ink = _ink(s, behind);
      var at = x;
      for (final c in tok.chunks) {
        final stretch = each > 0 && tok.kind == TokKind.space ? each : 0.0;
        if (c.picture case final w?) {
          page.main.add(WordPictureOp(at, base - c.raise, w, c.size, c.text));
        } else if (c.sign case final sign?) {
          page.main.add(SignOp(at, base - c.raise, sign, c.size, ink));
        } else if (c.face case final f?) {
          page.main.add(
            TextOp(
              at,
              base - c.raise,
              f,
              c.size,
              c.glyphs,
              stretch == 0 ? c.widths : [for (final w in c.widths) w + stretch],
              c.text,
              ink,
              scale: s.scale,
            ),
          );
        }
        at += c.width + stretch * c.widths.length;
      }
      if (t.width > 0) {
        _decorate(s, x, t.width, base, ink, page, tok.kind);
        if (s.box.shown) {
          final joined = i > 0 && placed[i - 1].tok.style.box == s.box;
          final goes =
              i + 1 < placed.length && placed[i + 1].tok.style.box == s.box;
          void edge(double x, double y, double dx, double dy) =>
              page.main.add(LineOp(x, y, dx, dy, s.box.width, s.box.color));
          edge(x, base - r.up, t.width, 0);
          edge(x, base + r.down, t.width, 0);
          if (!joined) edge(x, base - r.up, 0, r.up + r.down);
          if (!goes) edge(x + t.width, base - r.up, 0, r.up + r.down);
        }
        if (tok.link case final to?) {
          page.main.add(LinkOp(x, base - r.up, t.width, r.up + r.down, to));
        }
      }
    }
  }

  void _decorate(
    RunStyle s,
    double x,
    double width,
    double base,
    int ink,
    WordPage page,
    TokKind kind,
  ) {
    final face = fonts.face(s.font, bold: s.bold, italic: s.italic).ttf;
    final thick = math.max(.4, face.underlineThickness * s.size);
    if (s.under != 'none' && !(s.under == 'words' && kind == TokKind.space)) {
      final heavy = s.under.contains('hick') || s.under.contains('eavy');
      page.main.add(
        LineOp(
          x,
          base - face.underlinePosition * s.size,
          width,
          0,
          heavy ? thick * 2 : thick,
          s.underColor ?? ink,
          style: switch (s.under) {
            'double' || 'wavyDouble' => 'double',
            final u when u.startsWith('dotted') || u.startsWith('dot') =>
              'dotted',
            final u when u.toLowerCase().contains('dash') => 'dashed',
            final u when u.startsWith('wav') => 'wave',
            _ => 'single',
          },
        ),
      );
    }
    if (s.strike || s.doubleStrike) {
      page.main.add(
        LineOp(
          x,
          base - s.size * .26,
          width,
          0,
          thick,
          ink,
          style: s.doubleStrike ? 'double' : 'single',
        ),
      );
    }
  }

  void _leader(
    ParagraphBlock p,
    Tok tok,
    double x,
    _Placed t,
    double base,
    WordPage page,
  ) {
    var leader = tok.leader;
    if (tok.kind == TokKind.tab) {
      for (final s in p.tabs) {
        if (s.at > t.at + .01) {
          leader = s.leader;
          break;
        }
      }
    }
    final c = switch (leader) {
      'dot' => '.',
      'hyphen' => '-',
      'middleDot' => '·',
      'underscore' || 'heavy' => '_',
      _ => null,
    };
    if (c == null) return;
    final one = shaper.shape(c, tok.style);
    final w = one.fold<double>(0, (a, k) => a + k.width);
    if (w <= 0 || one.first.face == null) return;
    final n = math.min(2000, ((t.width - 1) / w).floor());
    if (n < 1) return;
    final k = one.first;
    page.main.add(
      TextOp(
        // Against the end, so the dots of lines under each other line up.
        x + t.width - n * w,
        base,
        k.face!,
        k.size,
        List.filled(n, k.glyphs.first),
        List.filled(n, w),
        c * n,
        _ink(tok.style, null),
      ),
    );
  }

  /// Right-to-left words put in the order they're seen: between Tabs, each
  /// part by itself, and the parts from the right in a paragraph that reads
  /// that way.
  static List<_Placed> _visual(List<_Placed> toks, bool rtl) {
    // Room before one that isn't a letter: after the paragraph's number.
    final gaps = <_Placed, double>{};
    for (var i = 1; i < toks.length; i++) {
      final gap = toks[i].x - toks[i - 1].x - toks[i - 1].width;
      if (gap > .01) gaps[toks[i]] = gap;
    }
    final parts = <List<_Placed>>[[]];
    for (final t in toks) {
      final tab = t.tok.kind == TokKind.tab || t.tok.kind == TokKind.placeTab;
      if (tab) {
        parts.addAll([
          [t],
          [],
        ]);
      } else {
        parts.last.add(t);
      }
    }
    final order = [
      for (final part in rtl ? parts.reversed : parts)
        if (part.length < 2) ...part else ..._reordered(part, rtl),
    ];
    var x = toks.map((t) => t.x).reduce(math.min);
    for (final t in order) {
      final gap = gaps[t] ?? 0;
      if (!rtl) x += gap;
      t.x = x;
      x += t.width;
      if (rtl) x += gap;
    }
    return order;
  }

  static List<_Placed> _reordered(List<_Placed> toks, bool rtl) {
    final runs = <(bool, List<_Placed>)>[];
    bool? wordAt(int i, int step) {
      for (var j = i; j >= 0 && j < toks.length; j += step) {
        if (toks[j].tok.kind == TokKind.word) return toks[j].tok.rtl;
      }
      return null;
    }

    for (final (i, t) in toks.indexed) {
      // A space goes with its neighbours, or with the line where they differ.
      final before = wordAt(i, -1), after = wordAt(i, 1);
      final way = before == after ? before ?? rtl : rtl;
      final word = t.tok.kind == TokKind.word;
      if (word && runs.isNotEmpty && runs.last.$1 == t.tok.rtl) {
        runs.last.$2.add(t);
        continue;
      }
      if (word) {
        runs.add((t.tok.rtl, [t]));
        continue;
      }
      if (runs.isEmpty || runs.last.$1 != way) {
        runs.add((way, []));
      }
      runs.last.$2.add(t);
    }
    return [
      for (final (way, list) in rtl ? runs.reversed : runs)
        ...way ? list.reversed : list,
    ];
  }

  // ---- Drawings ----

  double _drawnHeight(Drawing d) {
    if (!d.grows || d.blocks.isEmpty) return d.height;
    final f = _inside(d);
    return math.max(d.height, f.height + d.inset[1] + d.inset[3]);
  }

  final _insides = <Drawing, _Flow>{};

  _Flow _inside(Drawing d) => _insides[d] ??= _local(
    d.blocks,
    math.max(4, d.width - d.inset[0] - d.inset[2]),
  );

  void _drawing(Drawing d, double x, double y, List<Op> into, WordPage page) {
    final h = _drawnHeight(d);
    if (d.turn % 360 != 0) {
      final own = WordPage(page.width, page.height);
      _drawn(d, -d.width / 2, -h / 2, h, own.main, own);
      into.add(TurnOp(x + d.width / 2, y + h / 2, d.turn, own.all.toList()));
    } else {
      _drawn(d, x, y, h, into, page);
    }
  }

  void _drawn(
    Drawing d,
    double x,
    double y,
    double h,
    List<Op> into,
    WordPage page,
  ) {
    if (d.picture case final part?) {
      into.add(
        PictureOp(
          x,
          y,
          d.width,
          h,
          part,
          crop: d.crop,
          flipX: d.flipX,
          flipY: d.flipY,
        ),
      );
    }
    if (d.missing case final what?) {
      into.add(ShapeOp(x, y, d.width, h, 'rect', line: 0xb0b0b0, dash: true));
      if (d.width > 60 && h > 14) {
        final style = RunStyle(const {'font': 'Arial', 'size': 8.0});
        final flow = _local([
          ParagraphBlock(
            const {'align': 'center'},
            [TextInline('Not shown here: $what', style)],
            mark: style,
          ),
        ], d.width - 8);
        _onto(
          into,
          page,
          (p) => flow.paint(x + 4, y + math.max(2, (h - flow.height) / 2), p),
        );
      }
    }
    if (d.shape != null || d.line != null) {
      into.add(
        ShapeOp(
          x,
          y,
          d.width,
          h,
          d.shape ?? 'rect',
          fill: d.fill,
          line: d.line,
          lineWidth: d.lineWidth,
          dash: d.dash,
          flipX: d.flipX,
          flipY: d.flipY,
          arrowStart: d.arrowStart,
          arrowEnd: d.arrowEnd,
        ),
      );
    }
    for (final (px, py, part) in d.parts) {
      _drawing(part, x + px, y + py, into, page);
    }
    if (d.blocks.isNotEmpty) {
      final flow = _inside(d);
      final room = h - d.inset[1] - d.inset[3];
      final down = switch (d.valign) {
        'center' => math.max(0.0, (room - flow.height) / 2),
        'bottom' => math.max(0.0, room - flow.height),
        _ => 0.0,
      };
      _onto(
        into,
        page,
        (p) => flow.paint(x + d.inset[0], y + d.inset[1] + down, p),
      );
    }
  }

  /// Paints into [into] instead of the page's own text.
  static void _onto(
    List<Op> into,
    WordPage page,
    void Function(WordPage p) paint,
  ) {
    if (identical(into, page.main)) return paint(page);
    final own = WordPage(page.width, page.height);
    paint(own);
    into.addAll(own.all);
  }

  /// Puts a floating drawing where it belongs round [g], for a paragraph
  /// starting at [y]; what text must go round is added to [blocks].
  (double, double) _float(
    Anchor a,
    double w,
    double h,
    double y,
    _Ground g,
    List<_Block> blocks,
  ) {
    final marginW = g.marginWidth ?? g.width;
    final pageW = g.pageWidth ?? g.width;
    final (left, wide) = switch (a.fromX) {
      'page' => (g.pageLeft, pageW),
      'margin' => (g.marginLeft, marginW),
      'leftMargin' || 'insideMargin' => (g.pageLeft, g.marginLeft - g.pageLeft),
      'rightMargin' || 'outsideMargin' => (
        g.marginLeft + marginW,
        g.pageLeft + pageW - g.marginLeft - marginW,
      ),
      _ => (0.0, g.width),
    };
    final marginH = g.marginHeight, pageH = g.pageHeight;
    final (top, tall) = pageH == null || marginH == null
        ? (y, 0.0)
        : switch (a.fromY) {
            'page' => (g.pageTop, pageH),
            'margin' => (g.marginTop, marginH),
            'topMargin' ||
            'insideMargin' => (g.pageTop, g.marginTop - g.pageTop),
            'bottomMargin' || 'outsideMargin' => (
              g.marginTop + marginH,
              g.pageTop + pageH - g.marginTop - marginH,
            ),
            _ => (y, 0.0),
          };
    var x = switch (a.alignX) {
      'left' || 'inside' => left,
      'right' || 'outside' => left + wide - w,
      'center' => left + (wide - w) / 2,
      _ => a.partX != null ? left + wide * a.partX! : left + a.x,
    };
    var at = switch (a.alignY) {
      'top' || 'inside' => top,
      'bottom' || 'outside' => top + tall - h,
      'center' => top + (tall - h) / 2,
      _ => a.partY != null ? top + tall * a.partY! : top + a.y,
    };
    if (pageH != null) {
      // Never off the page's foot, as Word has it.
      final low = g.pageTop + pageH;
      if (at + h > low) at = math.max(g.pageTop, low - h);
    }
    if (g.pageWidth != null && a.wrap != 'none') {
      x = math.max(g.pageLeft, math.min(x, g.pageLeft + pageW - w));
    }
    if (a.wrap != 'none') {
      blocks.add(
        _Block(
          x - a.left,
          at - a.top,
          x + w + a.right,
          at + h + a.bottom,
          side: a.side,
          across: a.wrap == 'topAndBottom',
        ),
      );
    }
    return (x, at);
  }

  Iterable<Drawing> _floats(ParagraphBlock p) => [
    for (final i in p.items)
      if (i is DrawingInline && i.drawing.anchor != null) i.drawing,
  ];

  // ---- Text in one place: a cell, a header, a box, a note ----

  /// The space between two paragraphs: the larger of what each asks (both,
  /// when the file says so), none from one that skips it between its like.
  double _between(ParagraphBlock? a, ParagraphBlock b) {
    final alike = a != null && a.styleId == b.styleId;
    final after = a == null || a.contextual && alike ? 0.0 : a.after;
    final before = b.contextual && alike ? 0.0 : b.before;
    return doc.addsSpace ? after + before : math.max(after, before);
  }

  _Flow _local(List<Block> blocks, double width, {_Ground? ground}) {
    final flow = _Flow();
    if (_deep > 30) return flow;
    _deep++;
    final g = ground ?? _Ground(width: width);
    final around = <_Block>[];
    var y = 0.0, low = 0.0;
    ParagraphBlock? before;
    for (final (i, b) in blocks.indexed) {
      switch (b) {
        case ParagraphBlock():
          final space = _between(before, b);
          final same = before != null && b.boxed && before.sameBox(b);
          y += space;
          final nextB = i + 1 < blocks.length ? blocks[i + 1] : null;
          final goes = nextB is ParagraphBlock && b.sameBox(nextB);
          for (final d in _floats(b)) {
            final h = _drawnHeight(d);
            final (x, at) = _float(d.anchor!, d.width, h, y, g, around);
            flow.pieces.add((at, _floating(d, x)));
            if (d.anchor!.wrap != 'none') low = math.max(low, at + h);
          }
          final para = _para(b);
          var from = 0, line = 0;
          final top = y;
          y += _edge(b, 'top', same);
          do {
            final (l, skip) = _line(para, from, y, width, around);
            var end = l;
            while (end.more != null) {
              end = end.more!;
            }
            flow.wide = math.max(flow.wide, l.end + b.right);
            y += skip;
            flow.pieces.add((
              y,
              _linePiece(
                para,
                l,
                width,
                first: line == 0 && !same,
                last: end.last && !goes,
                over: line == 0 && same ? space : 0,
              ),
            ));
            y += l.height;
            line++;
            from = end.to;
            if (end.last) break;
          } while (line < 20000);
          y += _edge(b, 'bottom', goes);
          if (y == top) y += .01;
          before = b;
        case TableBlock():
          if (before != null) y += before.after;
          before = null;
          final (rows, x, wide) = _rows(b, width, nested: true);
          flow.wide = math.max(flow.wide, x + wide);
          for (final r in rows) {
            flow.pieces.add((y, _moved(r, x)));
            y += r.height;
          }
      }
    }
    if (before != null) y += before.after;
    flow.height = math.max(y, low);
    _deep--;
    return flow;
  }

  _Piece _floating(Drawing d, double x) => _Piece(0, (ox, oy, page) {
    _drawing(d, ox + x, oy, d.anchor!.behind ? page.back : page.front, page);
  });

  static double _edge(ParagraphBlock p, String side, bool joined) {
    if (joined) return 0;
    final e = p.borders[side];
    return e == null || !e.shown ? 0 : e.space + e.thick;
  }

  /// One line of a paragraph with its part of the box round it.
  _Piece _linePiece(
    _Para para,
    _Line line,
    double width, {
    required bool first,
    required bool last,
    double over = 0,
  }) {
    final p = para.block;
    final notes = <NoteInline>[
      for (_Line? l = line; l != null; l = l.more)
        for (final t in l.toks) ?t.tok.note,
    ];
    return _Piece(line.height, notes: notes, (x, y, page) {
      if (p.boxed) {
        final l = p.borders['left'], r = p.borders['right'];
        final t = p.borders['top'], b = p.borders['bottom'];
        double out(Edge? e) => e != null && e.shown ? e.space + e.thick : 0;
        final x1 = x + p.left + math.min(0, p.first) - out(l);
        final x2 = x + width - p.right + out(r);
        final y1 = y - over - (first ? out(t) : 0);
        final y2 = y + line.height + (last ? out(b) : 0);
        if (p.shade case final c?) {
          page.main.add(FillOp(x1, y1, x2 - x1, y2 - y1, c));
        }
        if (l != null) _border(page, l, x1, y1, 0, y2 - y1);
        if (r != null) _border(page, r, x2, y1, 0, y2 - y1);
        if (first && t != null) _border(page, t, x1, y1, x2 - x1, 0);
        if (last && b != null) _border(page, b, x1, y2, x2 - x1, 0);
      }
      _paintLine(para, line, x, y, page, p.shade ?? _behind);
    });
  }

  /// The colour behind the cell being painted.
  int? _behind;

  static void _border(
    WordPage page,
    Edge e,
    double x,
    double y,
    double dx,
    double dy,
  ) {
    if (!e.shown) return;
    page.main.add(
      LineOp(
        x,
        y,
        dx,
        dy,
        e.width,
        e.color,
        style: switch (e.style) {
          'double' => 'double',
          'dotted' => 'dotted',
          'dashed' || 'dashSmallGap' || 'dotDash' || 'dotDotDash' => 'dashed',
          'wave' || 'doubleWave' => 'wave',
          _ => 'single',
        },
      ),
    );
  }

  static _Piece _moved(_Piece p, double x) => x == 0 ? p : _MovedPiece(p, x);

  // ---- Tables ----

  List<double> _widths(TableBlock t, double room) {
    final n = t.grid.length;
    var w = [...t.grid];
    final asked = List<double>.filled(n, 0);
    for (final r in t.rows) {
      for (final c in r.cells) {
        if (c.span == 1 && c.width != null && c.column < n) {
          asked[c.column] = math.max(asked[c.column], c.width!);
        }
      }
    }
    final even = w.every((x) => (x - w.first).abs() < .1);
    if (asked.every((x) => x > 0) && (even || w.any((x) => x <= 0))) {
      w = asked;
    } else {
      for (var i = 0; i < n; i++) {
        if (w[i] <= 0) w[i] = asked[i];
      }
    }
    final target = t.width ?? (t.part == null ? null : t.part! * room);
    if (w.any((x) => x <= 0)) {
      // Not said: as wide as their text likes, within the page.
      final most = List<double>.filled(n, 0);
      for (final r in t.rows) {
        for (final c in r.cells) {
          if (c.column + c.span > n) continue;
          final own =
              _local(c.blocks, 10000).wide + c.padding[0] + c.padding[2] + 1;
          for (var i = c.column; i < c.column + c.span; i++) {
            most[i] = math.max(most[i], math.min(own / c.span, 10000));
          }
        }
      }
      final fixed = w.fold<double>(0, (a, b) => a + b);
      final free = math.max(12.0 * n, (target ?? room) - fixed);
      var wants = 0.0;
      for (var i = 0; i < n; i++) {
        if (w[i] <= 0) wants += math.max(12, most[i]);
      }
      final k = target != null || wants > free ? free / wants : 1.0;
      for (var i = 0; i < n; i++) {
        if (w[i] <= 0) w[i] = math.max(12, most[i]) * k;
      }
    }
    final sum = w.fold<double>(0, (a, b) => a + b);
    if (target != null && target > 1 && sum > 0) {
      if ((sum - target).abs() > math.max(1.5, target * .02)) {
        w = [for (final x in w) x * target / sum];
      }
    }
    return w;
  }

  static Edge _stronger(Edge? a, Edge? b) {
    final x = a ?? Edge.none, y = b ?? Edge.none;
    if (!x.shown) return y;
    if (!y.shown) return x;
    return y.thick > x.thick ? y : x;
  }

  /// The table's rows, how far in it starts and its width.
  (List<_Row>, double, double) _rows(
    TableBlock t,
    double room, {
    bool nested = false,
  }) {
    final w = _widths(t, room);
    final n = w.length;
    final at = List<double>.filled(n + 1, 0);
    for (var i = 0; i < n; i++) {
      at[i + 1] = at[i] + w[i];
    }
    final total = at[n];
    double across(int from, int span) =>
        at[math.min(n, from + span)] - at[math.min(n, from)];

    // Which cell is at each place.
    final cellAt = [
      for (final r in t.rows)
        () {
          final line = List<CellBlock?>.filled(n, null);
          for (final c in r.cells) {
            for (var i = c.column; i < c.column + c.span && i < n; i++) {
              line[i] = c;
            }
          }
          return line;
        }(),
    ];
    // The row where each merged cell starts.
    CellBlock headOf(int row, CellBlock c) {
      var r = row;
      var head = c;
      while (head.merge == 'continue' && r > 0) {
        r--;
        final up = c.column < n ? cellAt[r][c.column] : null;
        if (up == null || up.merge == null || up.column != c.column) break;
        head = up;
      }
      return head;
    }

    int lastOf(int row, CellBlock c) {
      var r = row;
      while (r + 1 < t.rows.length) {
        final low = c.column < n ? cellAt[r + 1][c.column] : null;
        if (low == null || low.merge != 'continue' || low.column != c.column) {
          break;
        }
        r++;
      }
      return r;
    }

    Edge edgeOf(int row, CellBlock c, String side) {
      final own = c.borders[side];
      if (own != null) return own;
      final outer = switch (side) {
        'top' => row == 0,
        'bottom' => row == t.rows.length - 1,
        'left' => c.column == 0,
        _ => c.column + c.span >= n,
      };
      return t.borders[outer
              ? side
              : side == 'top' || side == 'bottom'
              ? 'insideH'
              : 'insideV'] ??
          Edge.none;
    }

    final cells = <List<_Cell>>[];
    final heights = <double>[];
    for (final (ri, r) in t.rows.indexed) {
      final row = <_Cell>[];
      var tall = r.exact ? r.height : math.max(r.height, 1.0);
      for (final c in r.cells) {
        final head = headOf(ri, c);
        final joined = !identical(head, c);
        final end = c.column + c.span;
        final left = c.column > 0 && c.column <= n
            ? cellAt[ri][c.column - 1]
            : null;
        final right = end < n ? cellAt[ri][end] : null;
        final up = ri > 0 && c.column < n ? cellAt[ri - 1][c.column] : null;
        final down = ri + 1 < t.rows.length && c.column < n
            ? cellAt[ri + 1][c.column]
            : null;
        final ends = lastOf(ri, c) == ri;
        final cell = _Cell(
          x: at[math.min(n, c.column)],
          width: across(c.column, c.span),
          shade: head.shade,
          top: joined
              ? Edge.none
              : _stronger(
                  edgeOf(ri, c, 'top'),
                  up == null ? null : edgeOf(ri - 1, up, 'bottom'),
                ),
          bottom: !ends
              ? Edge.none
              : _stronger(
                  edgeOf(ri, c, 'bottom'),
                  down == null ? null : edgeOf(ri + 1, down, 'top'),
                ),
          left: _stronger(
            edgeOf(ri, head, 'left'),
            left == null ? null : edgeOf(ri, left, 'right'),
          ),
          right: _stronger(
            edgeOf(ri, head, 'right'),
            right == null ? null : edgeOf(ri, right, 'left'),
          ),
          foot: c.padding[3],
        );
        row.add(cell);
        if (joined) continue;
        final pad = c.padding;
        final line = cell.top.thick;
        final inner = math.max(4.0, cell.width - pad[0] - pad[2]);
        if (c.turn != 0) {
          final own = _local(c.blocks, 10000).wide + 1;
          final long = r.height > 0
              ? math.max(12.0, r.height - pad[1] - pad[3])
              : math.min(own, 260.0);
          final flow = _local(c.blocks, long);
          final need = long + pad[1] + pad[3];
          if (!r.exact) tall = math.max(tall, need);
          cell.pieces.add((
            pad[1] + line,
            _turned(flow, c.turn, inner, long, c.valign, pad[0]),
          ));
          continue;
        }
        final flow = _local(c.blocks, inner);
        cell
          ..flow = flow
          ..block = c;
        if (lastOf(ri, c) == ri && !r.exact) {
          tall = math.max(tall, flow.height + pad[1] + pad[3] + line);
        }
      }
      cells.add(row);
      heights.add(tall);
    }
    // Cells merged down need their rows to add up.
    for (final (ri, row) in cells.indexed) {
      for (final c in row) {
        final b = c.block;
        if (b == null) continue;
        final last = lastOf(ri, b);
        if (last == ri) continue;
        final need = c.flow!.height + b.padding[1] + b.padding[3] + c.top.thick;
        final have = heights
            .sublist(ri, last + 1)
            .fold<double>(0, (a, h) => a + h);
        if (need > have && !t.rows[last].exact) heights[last] += need - have;
      }
    }
    // Text goes to the row it falls in.
    for (final (ri, row) in cells.indexed) {
      for (final c in row) {
        final b = c.block, flow = c.flow;
        if (b == null || flow == null) continue;
        final last = lastOf(ri, b);
        final have = heights
            .sublist(ri, last + 1)
            .fold<double>(0, (a, h) => a + h);
        final free =
            have - flow.height - b.padding[1] - b.padding[3] - c.top.thick;
        final down =
            b.padding[1] +
            c.top.thick +
            math.max(0.0, switch (b.valign) {
              'center' => free / 2,
              'bottom' => free,
              _ => 0.0,
            });
        for (final (y, p) in flow.pieces) {
          var r = ri, top = 0.0;
          while (r < last && y + down >= top + heights[r] - .01) {
            top += heights[r];
            r++;
          }
          final to = r == ri
              ? c
              : cells[r].where((x) => (x.x - c.x).abs() < .01).firstOrNull ?? c;
          to.pieces.add((
            y + down - (identical(to, c) && r != ri ? 0 : top),
            _moved(p, b.padding[0]),
          ));
        }
      }
    }

    var x = switch (t.align) {
      'center' => (room - total) / 2,
      'right' || 'end' => room - total,
      _ =>
        t.indent -
            (nested || doc.mode >= 15
                ? 0
                : t.rows.first.cells.first.padding[0]),
    };
    if (t.rtl && (t.align == 'left' || t.align == 'start')) {
      x = room - total - t.indent;
    }
    if (t.rtl) {
      for (final row in cells) {
        for (final c in row) {
          c.x = total - c.x - c.width;
        }
      }
    }
    return (
      [
        for (final (i, r) in t.rows.indexed)
          _Row(
            this,
            cells[i],
            heights[i],
            whole: r.whole || r.exact,
            header: r.header,
            keep: r.cells.every(
              (c) => switch (c.blocks.firstOrNull) {
                final ParagraphBlock p => p.keepNext,
                _ => false,
              },
            ),
          ),
      ],
      x,
      total,
    );
  }

  /// Text up or down a cell.
  _Piece _turned(
    _Flow flow,
    int turn,
    double width,
    double long,
    String valign,
    double left,
  ) => _Piece(long, (x, y, page) {
    final own = WordPage(page.width, page.height);
    final h = flow.height;
    flow.paint(-long / 2, -h / 2, own);
    final free = math.max(0.0, width - h);
    final side = switch (valign) {
      'center' => free / 2,
      'bottom' => turn == 270 ? free : 0.0,
      _ => turn == 270 ? 0.0 : free,
    };
    page.main.add(
      TurnOp(
        x + left + side + h / 2,
        y + long / 2,
        turn.toDouble(),
        own.all.toList(),
      ),
    );
  });

  // ---- Pages ----

  late Section _s;
  late WordPage _page;
  int _sectionPage = 0;
  int _number = 0;
  int _column = 0;
  double _y = 0;
  double _top = 0;
  double _foot = 0;

  /// Where notes end: [_foot], which is higher where columns are made equal.
  double _pageFoot = 0;

  /// Where this section starts on its first page, under the one before.
  double _under = 0;
  double _deepest = 0;
  bool _fresh = true;
  final _around = <_Block>[];
  final _info = <({Section section, int number, int inSection})>[];

  /// Notes at the foot of this column, and what didn't fit there.
  var _notes = <_Piece>[];
  double _notesHeight = 0;
  var _notesLeft = <_Piece>[];

  /// Notes of the columns before this one, drawn when the page is full.
  final _held = <(double x, List<_Piece> notes, double height)>[];

  /// Those of a section further up the page, under all others.
  var _upper = <_Piece>[];
  double _upperHeight = 0;
  double _upperLeft = 0;

  double get _left => _s.left + _s.gutter + _s.columns[_column].$1;
  double get _width => _s.columns[_column].$2;
  double get _room =>
      math.min(_foot, _pageFoot - _upperHeight - _notesHeight) - _y;

  /// The text's place starts at the top of the page, not under a section
  /// before it: what doesn't fit here fits nowhere.
  bool get _whole => _top <= _pageTop() + .1;

  void run() {
    for (var go = 0; go < 2; go++) {
      _lay();
      final all = '${pages.length}';
      if (!doc.countsPages || all == _pagesAll) break;
      _pagesAll = all;
    }
    _pagesAll = '${pages.length}';
    _edgesOfPages();
  }

  void _lay() {
    pages.clear();
    _info.clear();
    _insides.clear();
    _number = 0;
    _sectionPage = 0;
    _around.clear();
    _notes = [];
    _notesHeight = 0;
    _notesLeft = [];
    _held.clear();
    _upper = [];
    _upperHeight = 0;
    for (final (i, s) in doc.sections.indexed) {
      final first = i == 0;
      final goes =
          !first &&
          s.start == 'continuous' &&
          s.pageWidth == _s.pageWidth &&
          s.pageHeight == _s.pageHeight;
      if (goes) {
        // Its notes stay at the foot of the page, which isn't full yet.
        final notes = [
          ..._upper,
          for (final (_, n, _) in _held) ...n,
          ..._notes,
          ..._notesLeft,
        ];
        _clearNotes();
        _notesLeft = [];
        _s = s;
        _column = 0;
        _under = math.max(_deepest, _y);
        _top = _y = _under;
        _setFoot();
        _addNotes(notes, _room);
        if (s.columns.length > 1) {
          _upper = _notes;
          _upperHeight = _notesHeight;
          _upperLeft = _left;
          _notes = [];
          _notesHeight = 0;
        }
        if (_room < 14) {
          _closeNotes();
          _newPage();
        }
      } else {
        if (!first) _closeNotes(all: true);
        _s = s;
        _sectionPage = 0;
        if (s.numberFrom case final n?) _number = n - 1;
        final next = _number + 1;
        if (!first &&
            (s.start == 'evenPage' && next.isOdd ||
                s.start == 'oddPage' && next.isEven)) {
          _newPage(blank: true);
        }
        _newPage();
      }
      final after = i + 1 < doc.sections.length ? doc.sections[i + 1] : null;
      if (s.columns.length > 1 && after?.start == 'continuous') _balance(s);
      _blocks(s.blocks);
    }
    if (doc.endnotes.isNotEmpty) {
      _y += 6;
      final x = _left, y = _y;
      _page.main.add(LineOp(x, y, math.min(144, _width), 0, .5, 0));
      _y += 6;
      _blocks(doc.endnotes);
    }
    _closeNotes(all: true);
    _finishPage();
  }

  /// Equal columns when another section follows on the same page.
  void _balance(Section s) {
    final w = s.columns.first.$2;
    if (s.columns.any((c) => (c.$2 - w).abs() > .5)) return;
    if (s.blocks.any(
      (b) =>
          b is ParagraphBlock &&
          (b.pageBefore ||
              b.items.any((i) => i is BreakInline && i.kind != BreakKind.line)),
    )) {
      return;
    }
    final flow = _local(s.blocks, w);
    final n = s.columns.length;
    if (flow.height > _room * n) return;
    bool fits(double h) {
      var used = 1, top = 0.0;
      for (final (y, p) in flow.pieces) {
        if (y + p.height - top > h + .01) {
          top = y;
          if (++used > n || p.height > h + .01) return false;
        }
      }
      return true;
    }

    var low = flow.height / n, high = math.min(_room, flow.height);
    for (var i = 0; i < 24 && high - low > .5; i++) {
      final m = (low + high) / 2;
      fits(m) ? high = m : low = m;
    }
    _foot = math.min(_foot, _y + high + 1);
  }

  void _setFoot() {
    final f = _edgeFlow(false);
    final s = _s;
    _foot = s.bottom < 0
        ? s.pageHeight + s.bottom
        : s.pageHeight -
              math.max(s.bottom, f == null ? 0 : s.footerAt + f.height);
    // Nothing left between them: still a little, so it ends.
    if (_foot - _pageTop() < 36) _foot = _pageTop() + 36;
    _pageFoot = _foot;
  }

  double _pageTop() {
    final s = _s, h = _edgeFlow(true);
    return s.top < 0
        ? -s.top
        : math.min(
            s.pageHeight - 72,
            math.max(s.top, h == null ? 0 : s.headerAt + h.height),
          );
  }

  void _finishPage() {
    if (pages.isEmpty) return;
    _deepest = math.max(_deepest, _y);
    final set = _info.last.section.valign;
    if (set == 'center' || set == 'bottom') {
      final free = _foot - _deepest;
      if (free > 0) {
        final by = set == 'center' ? free / 2 : free;
        for (final o in _page.main) {
          o.y += by;
        }
      }
    }
  }

  void _newPage({bool blank = false}) {
    if (pages.length >= ConverterLimits.pages) {
      throw const ConverterProblem(
        'This document has more pages than can be converted here.',
      );
    }
    _finishPage();
    _page = WordPage(_s.pageWidth, _s.pageHeight);
    pages.add(_page);
    _number++;
    if (!blank) _sectionPage++;
    _pageNow = numberAs(_number, _s.numberFormat);
    _info.add((section: _s, number: _number, inSection: _sectionPage));
    _around.clear();
    _column = 0;
    _setFoot();
    _top = _y = _pageTop();
    _under = _top;
    _deepest = 0;
    _fresh = true;
    onProgress?.call(pages.length);
    if (!blank) _carryNotes();
  }

  void _newColumn() {
    if (_column + 1 < _s.columns.length) {
      if (_notes.isNotEmpty) _held.add((_left, _notes, _notesHeight));
      _notes = [];
      _notesHeight = 0;
      _deepest = math.max(_deepest, _y);
      _column++;
      _y = _top;
      _fresh = true;
      _carryNotes();
    } else {
      _closeNotes();
      _newPage();
    }
  }

  // ---- Footnotes ----

  List<_Piece> _noteLines(NoteInline n) => [
    for (final (_, p) in _local(n.note, _width).pieces) p,
  ];

  double get _noteLine => 10;

  void _carryNotes() {
    if (_notesLeft.isEmpty) return;
    final list = _notesLeft;
    _notesLeft = [];
    _addNotes(list, _room - 30);
  }

  /// Puts note lines at the foot, as many as [room] takes.
  void _addNotes(List<_Piece> list, double room) {
    if (_notes.isEmpty && list.isNotEmpty) {
      _notesHeight += _noteLine;
      room -= _noteLine;
    }
    var full = _notesLeft.isNotEmpty;
    for (final p in list) {
      if (!full && p.height <= room + .01) {
        _notes.add(p);
        _notesHeight += p.height;
        room -= p.height;
      } else {
        full = true;
        _notesLeft.add(p);
      }
    }
  }

  void _closeNotes({bool all = false}) {
    final foot = _pageFoot - _upperHeight;
    for (final (x, notes, y) in [
      (_upperLeft, _upper, foot),
      for (final (x, notes, height) in _held) (x, notes, foot - height),
      (_left, _notes, foot - _notesHeight),
    ]) {
      if (notes.isEmpty) continue;
      _page.main.add(LineOp(x, y + 4, math.min(144, _width), 0, .5, 0));
      var at = y + _noteLine;
      for (final p in notes) {
        p.paint(x, at, _page);
        at += p.height;
      }
    }
    _clearNotes();
    var guard = 0;
    while (all && _notesLeft.isNotEmpty && guard++ < 200) {
      _newPage();
      _closeNotes();
    }
  }

  void _clearNotes() {
    _notes = [];
    _notesHeight = 0;
    _held.clear();
    _upper = [];
    _upperHeight = 0;
  }

  // ---- Putting blocks on pages ----

  _Ground get _ground {
    final s = _s;
    final top = _pageTop();
    return _Ground(
      width: _width,
      pageLeft: -_left,
      pageWidth: s.pageWidth,
      pageHeight: s.pageHeight,
      marginLeft: s.left + s.gutter - _left,
      marginTop: top,
      marginWidth: s.pageWidth - s.left - s.right - s.gutter,
      marginHeight: math.max(1, s.pageHeight - top - s.bottom.abs()),
    );
  }

  List<_Block> get _blocksHere => [
    for (final b in _around)
      _Block(
        b.left - _left,
        b.top,
        b.right - _left,
        b.bottom,
        side: b.side,
        across: b.across,
      ),
  ];

  void _blocks(List<Block> blocks) {
    ParagraphBlock? before;
    for (final (i, b) in blocks.indexed) {
      final next = i + 1 < blocks.length ? blocks[i + 1] : null;
      _keepTogether(blocks, i, before);
      switch (b) {
        case ParagraphBlock():
          _paragraph(b, before, next is ParagraphBlock ? next : null);
          before = b;
        case TableBlock():
          if (before != null) _y += before.after;
          before = null;
          _table(b);
      }
    }
    if (before != null) _y += before.after;
  }

  /// A heading isn't left at a page's foot without what follows it.
  void _keepTogether(List<Block> blocks, int i, ParagraphBlock? before) {
    final b = blocks[i];
    if (b is! ParagraphBlock || !b.keepNext || _fresh) return;
    if (before != null && before.keepNext) return;
    final height = _whole ? _y + _room - _top : _foot - _pageTop();
    var need = _between(before, b);
    ParagraphBlock? last;
    for (var k = i; k < blocks.length && k < i + 40; k++) {
      final x = blocks[k];
      if (last != null) {
        need += x is ParagraphBlock ? _between(last, x) : last.after;
      }
      if (x is TableBlock) {
        final (rows, _, _) = _rows(x, _width);
        for (final r in rows) {
          need += r.height;
          if (!r.keep || need > height) break;
        }
        break;
      }
      final p = x as ParagraphBlock;
      if (p.pageBefore && k > i) break;
      final lines = _allLines(p);
      if (p.keepNext || p.keepLines || lines.length < 4) {
        need += lines.fold<double>(0, (a, l) => a + l);
      } else {
        need += lines[0] + lines[1];
      }
      if (!p.keepNext || need > height) break;
      last = p;
    }
    if (need > _room && need <= height) _newColumn();
  }

  List<double> _allLines(ParagraphBlock p) {
    final para = _para(p);
    final out = <double>[];
    var from = 0;
    while (out.length < 3000) {
      final (l, _) = _line(para, from, 0, _width, const []);
      out.add(l.height);
      from = l.to;
      if (l.last) break;
    }
    return out;
  }

  void _paragraph(
    ParagraphBlock p,
    ParagraphBlock? before,
    ParagraphBlock? next,
  ) {
    if (p.pageBefore && !(_fresh && _column == 0)) _newPageFor();
    // None at the top of a page the text ran onto by itself.
    final space = !_fresh
        ? _between(before, p)
        : before != null && !_hard
        ? 0.0
        : p.before;
    final same = before != null && p.boxed && before.sameBox(p) && !_fresh;
    final goes = next != null && p.boxed && p.sameBox(next);
    var para = _para(p);
    final floats = _floats(p).toList();
    final fresh = _fresh;

    // Its floating pictures go with its first line.
    if (floats.isNotEmpty && !fresh) {
      final first = _line(para, 0, _y + space, _width, _blocksHere).$1;
      if (first.height > _room - space) {
        _newColumn();
        return _paragraph(p, before, next);
      }
    }
    _y += space;
    _hard = false;
    if (floats.isNotEmpty) {
      for (final d in floats) {
        final own = <_Block>[];
        final h = _drawnHeight(d);
        final (x, y) = _float(d.anchor!, d.width, h, _y, _ground, own);
        for (final b in own) {
          _around.add(
            _Block(
              b.left + _left,
              b.top,
              b.right + _left,
              b.bottom,
              side: b.side,
              across: b.across,
            ),
          );
        }
        _floating(d, x).paint(_left, y, _page);
      }
    }
    _y += _edge(p, 'top', same);

    var from = 0;
    var started = false;
    var guard = 0;
    while (guard++ < 100000) {
      // The lines up to the end, or to a page break in the text.
      final lines = <(_Line, double)>[];
      final around = _blocksHere;
      var y = _y, at = from;
      BreakKind? stop;
      while (true) {
        final (l, skip) = _line(para, at, y, _width, around);
        lines.add((l, skip));
        y += skip + l.height;
        var end = l;
        while (end.more != null) {
          end = end.more!;
        }
        at = end.to;
        stop = end.stop == BreakKind.line ? null : end.stop;
        if (end.last || stop != null) break;
        // Far past the foot: the rest is done on the next page.
        if (y > _foot + 400) break;
      }
      final ends = at >= para.toks.length;

      final free = _room;
      var n = 0, used = 0.0, notes = 0.0;
      final foot = _edge(p, 'bottom', goes);
      while (n < lines.length) {
        final (l, skip) = lines[n];
        // A break on its own needs no room.
        final empty = l.stop != null && l.end <= l.left + .01;
        var more = 0.0;
        final refs = [
          for (_Line? k = l; k != null; k = k.more)
            for (final t in k.toks) ?t.tok.note,
        ];
        if (refs.isNotEmpty) {
          more = refs
              .expand(_noteLines)
              .fold<double>(0, (a, x) => a + x.height);
          if (_notes.isEmpty && notes == 0) more += _noteLine;
          // A long note starts here and goes on over the page.
          more = math.min(more, _noteLine + 24);
        }
        final low = n == lines.length - 1 && ends ? foot : 0.0;
        if (!empty &&
            used + skip + l.height + notes + more + low > free + .05) {
          break;
        }
        used += skip + l.height;
        notes += more;
        n++;
      }
      final raw = n;
      if (n < lines.length) {
        if (p.keepLines && !started) n = 0;
        if (p.widow && n > 0) {
          if (ends && lines.length - n == 1) n--;
          if (n == 1 && !started && lines.length > 1) n = 0;
        }
        // Where it can't fit any better, some goes here all the same. Under a
        // section further up, or past a picture as tall as the page, it can.
        final (first, skip) = lines.first;
        final stuck = raw > 0 || skip <= .01 || first.toks.isEmpty;
        if (n == 0 && _fresh && _whole && stuck) n = math.max(1, raw);
      }
      for (var i = 0; i < n; i++) {
        final (l, skip) = lines[i];
        _y += skip;
        final piece = _linePiece(
          para,
          l,
          _width,
          first: !started && !same,
          last: ends && i == lines.length - 1 && !goes,
          over: !started && same ? space : 0,
        );
        final (page, x, top) = (_page, _left, _y);
        piece.paint(x, top, page);
        for (final note in piece.notes) {
          _addNotes(_noteLines(note), _room - l.height);
        }
        _y += l.height;
        started = true;
        _fresh = false;
      }
      if (n == lines.length) {
        if (stop != null) {
          _hard = true;
          stop == BreakKind.column ? _newColumn() : _newPageFor();
          _hard = true;
        }
        if (ends) break;
        from = at;
        if (stop == null && _room < 4) _newColumn();
      } else {
        from = lines[n].$1.from;
        _newColumn();
        // Page numbers in it are the new page's.
        if (from == 0 && p.items.any((i) => i is PageInline)) para = _para(p);
      }
    }
    _y += _edge(p, 'bottom', goes);
  }

  /// The page starts here because the document says so.
  bool _hard = false;

  void _newPageFor() {
    _closeNotes();
    _newPage();
    _hard = true;
  }

  void _table(TableBlock t) {
    final (rows, inset, total) = _rows(t, _width);
    if (t.anchor case final a?) {
      final height = rows.fold<double>(0, (n, r) => n + r.height);
      if (height < (_foot - _pageTop()) * .9) {
        final notes = [
          for (final r in rows)
            for (final n in r.notes) ..._noteLines(n),
        ];
        final under = notes.isEmpty
            ? 0.0
            : math.min(
                notes.fold<double>(_noteLine, (h, p) => h + p.height),
                _noteLine + 24,
              );
        if (a.fromY == 'paragraph' && height + under > _room && !_fresh) {
          _newColumn();
        }
        final own = <_Block>[];
        final (x, y) = _float(a, total, height, _y, _ground, own);
        for (final b in own) {
          _around.add(
            _Block(
              b.left + _left,
              b.top,
              b.right + _left,
              b.bottom,
              side: b.side,
            ),
          );
        }
        var at = y;
        for (final r in rows) {
          r.paint(_left + x, at, _page);
          at += r.height;
        }
        _addNotes(notes, _room - math.max(0, at - _y));
        return;
      }
    }
    // Under anything it would run into.
    for (final b in _blocksHere) {
      if (b.top < _y + 12 && b.bottom > _y && b.right > inset) {
        if (b.left < inset + total) _y = math.max(_y, b.bottom);
      }
    }
    final heads = rows.takeWhile((r) => r.header).toList();
    final headHeight = heads.fold<double>(0, (n, r) => n + r.height);
    // A heading as tall as the page would leave no room for the rest.
    final repeat =
        heads.length < rows.length && headHeight < (_foot - _pageTop()) / 2;
    void place(_Piece r) {
      r.paint(_left + inset, _y, _page);
      for (final n in r.notes) {
        _addNotes(_noteLines(n), _room - r.height);
      }
      _y += r.height;
      _fresh = false;
    }

    void next(int i) {
      _newColumn();
      if (repeat && i >= heads.length) {
        for (final h in heads) {
          h.paint(_left + inset, _y, _page);
          _y += h.height;
        }
      }
    }

    for (final (i, row) in rows.indexed) {
      if (!_fresh && row.keep && (i == 0 || !rows[i - 1].keep)) {
        var need = 0.0;
        for (var k = i; k < rows.length; k++) {
          need += rows[k].height;
          if (!rows[k].keep) break;
        }
        if (need > _room && need <= _foot - _pageTop()) next(i);
      }
      _Piece left = row;
      var guard = 0;
      while (guard++ < 5000) {
        if (left.height <= _room + .05) {
          place(left);
          break;
        }
        final full = _foot - _pageTop() - (repeat ? headHeight : 0);
        final parts = row.whole && left.height <= full ? null : left.cut(_room);
        final atTop = _whole && _y <= _top + (repeat ? headHeight : 0) + .1;
        if (parts == null) {
          if (atTop) {
            // Taller than a page and in one piece: it runs off the foot.
            place(left);
            break;
          }
          next(i);
        } else {
          place(parts.$1);
          left = parts.$2;
          next(i);
        }
      }
    }
  }

  // ---- Headers and footers ----

  final _edgeFlows = <Object, _Flow>{};

  List<Block>? _edgeBlocks(
    Section s,
    bool header, {
    required int number,
    required int inSection,
  }) {
    final from = header ? s.headers : s.footers;
    if (s.titlePage && inSection == 1) return from['first'];
    if (doc.evenAndOdd && number.isEven) return from['even'];
    return from['default'];
  }

  _Flow? _edgeFlow(bool header) {
    final b = _edgeBlocks(_s, header, number: _number, inSection: _sectionPage);
    if (b == null || b.isEmpty) return null;
    return _edgeFlows[(b, _s)] ??= _local(b, _edgeWidth(_s));
  }

  static double _edgeWidth(Section s) =>
      math.max(36, s.pageWidth - s.left - s.right - s.gutter);

  /// Drawn last: they say how many pages there are.
  void _edgesOfPages() {
    final counts = <Section, int>{};
    for (final i in _info) {
      counts[i.section] = math.max(counts[i.section] ?? 0, i.inSection);
    }
    for (final (n, i) in _info.indexed) {
      final s = i.section, page = pages[n];
      if (i.inSection == 0) continue;
      _pageNow = numberAs(i.number, s.numberFormat);
      _sectionAll = '${counts[s]}';
      for (final header in [true, false]) {
        final b = _edgeBlocks(
          s,
          header,
          number: i.number,
          inSection: i.inSection,
        );
        if (b == null || b.isEmpty) continue;
        _insides.clear();
        final width = _edgeWidth(s), left = s.left + s.gutter;
        _Flow lay(double y) => _local(
          b,
          width,
          ground: _Ground(
            width: width,
            pageLeft: -left,
            pageTop: -y,
            pageWidth: s.pageWidth,
            pageHeight: s.pageHeight,
            marginTop: s.top.abs() - y,
            marginWidth: width,
            marginHeight: math.max(
              1,
              s.pageHeight - s.top.abs() - s.bottom.abs(),
            ),
          ),
        );
        var y = s.headerAt;
        if (!header) {
          y = s.pageHeight - s.footerAt - lay(0).height;
          _insides.clear();
        }
        // Under the page's own text.
        final own = WordPage(page.width, page.height);
        lay(y).paint(left, y, own);
        page.back.insertAll(0, own.all);
      }
      _pageBorders(s, page);
      if (s.line && s.columns.length > 1) {
        for (var c = 1; c < s.columns.length; c++) {
          final gap =
              s.columns[c].$1 - s.columns[c - 1].$1 - s.columns[c - 1].$2;
          page.back.add(
            LineOp(
              s.left + s.gutter + s.columns[c].$1 - gap / 2,
              s.top.abs(),
              0,
              s.pageHeight - s.top.abs() - s.bottom.abs(),
              .5,
              0,
            ),
          );
        }
      }
    }
  }

  void _pageBorders(Section s, WordPage page) {
    if (s.borders.isEmpty) return;
    final fromPage = s.bordersFrom == 'page';
    double at(String side, double margin) {
      final e = s.borders[side];
      if (e == null) return margin;
      return fromPage ? e.space : margin - e.space;
    }

    final l = at('left', s.left), r = s.pageWidth - at('right', s.right);
    final t = at('top', s.top.abs());
    final b = s.pageHeight - at('bottom', s.bottom.abs());
    final own = WordPage(page.width, page.height);
    if (s.borders['top'] case final e?) _border(own, e, l, t, r - l, 0);
    if (s.borders['bottom'] case final e?) _border(own, e, l, b, r - l, 0);
    if (s.borders['left'] case final e?) _border(own, e, l, t, 0, b - t);
    if (s.borders['right'] case final e?) _border(own, e, r, t, 0, b - t);
    page.back.addAll(own.all);
  }
}

class _MovedPiece extends _Piece {
  _MovedPiece(this.inner, this.by)
    : super(
        inner.height,
        (x, y, page) => inner.paint(x + by, y, page),
        notes: inner.notes,
      );
  final _Piece inner;
  final double by;

  @override
  (_Piece, _Piece)? cut(double room) => switch (inner.cut(room)) {
    (final a, final b) => (_MovedPiece(a, by), _MovedPiece(b, by)),
    null => null,
  };
}

class _Cell {
  _Cell({
    required this.x,
    required this.width,
    required this.top,
    required this.bottom,
    required this.left,
    required this.right,
    required this.foot,
    this.shade,
  });

  double x;
  final double width;
  final int? shade;
  final Edge top;
  final Edge bottom;
  final Edge left;
  final Edge right;
  final double foot;
  final pieces = <(double y, _Piece)>[];
  _Flow? flow;
  CellBlock? block;

  _Cell part(List<(double, _Piece)> of) => _Cell(
    x: x,
    width: width,
    top: top,
    bottom: bottom,
    left: left,
    right: right,
    foot: foot,
    shade: shade,
  )..pieces.addAll(of);
}

class _Row extends _Piece {
  _Row(
    this.layout,
    this.cells,
    double height, {
    this.whole = false,
    this.header = false,
    this.keep = false,
  }) : super(
         height,
         (x, y, page) => _paintRow(layout, cells, height, x, y, page),
         notes: [
           for (final c in cells)
             for (final (_, p) in c.pieces) ...p.notes,
         ],
       );

  final WordLayout layout;
  final List<_Cell> cells;
  final bool whole;
  final bool header;
  final bool keep;

  static void _paintRow(
    WordLayout layout,
    List<_Cell> cells,
    double height,
    double x,
    double y,
    WordPage page,
  ) {
    for (final c in cells) {
      if (c.shade case final s?) {
        page.main.add(FillOp(x + c.x, y, c.width, height, s));
      }
    }
    for (final c in cells) {
      final was = layout._behind;
      layout._behind = c.shade ?? was;
      for (final (at, p) in c.pieces) {
        p.paint(x + c.x, y + at, page);
      }
      layout._behind = was;
    }
    for (final c in cells) {
      final l = x + c.x, r = l + c.width;
      WordLayout._border(page, c.top, l, y, c.width, 0);
      WordLayout._border(page, c.bottom, l, y + height, c.width, 0);
      WordLayout._border(page, c.left, l, y, 0, height);
      WordLayout._border(page, c.right, r, y, 0, height);
    }
  }

  @override
  (_Piece, _Piece)? cut(double room) {
    if (room < 8) return null;
    final first = <_Cell>[], rest = <_Cell>[];
    var some = false, used = 0.0, left = 0.0;
    for (final c in cells) {
      final a = <(double, _Piece)>[], b = <(double, _Piece)>[];
      double? from;
      for (final (y, p) in c.pieces) {
        if (from == null && y + p.height + c.foot <= room + .05) {
          a.add((y, p));
          used = math.max(used, y + p.height + c.foot);
          if (p.height > 0) some = true;
          continue;
        }
        if (from == null) {
          final parts = p.cut(room - y - c.foot);
          if (parts != null) {
            a.add((y, parts.$1));
            used = math.max(used, y + parts.$1.height + c.foot);
            some = true;
            from = y + parts.$1.height;
            b.add((0, parts.$2));
            left = math.max(left, parts.$2.height + c.foot);
            continue;
          }
          from = y;
        }
        final at = math.max(0.0, y - from) + 1;
        b.add((at, p));
        left = math.max(left, at + p.height + c.foot);
      }
      first.add(c.part(a));
      rest.add(c.part(b));
    }
    if (!some || rest.every((c) => c.pieces.isEmpty)) return null;
    return (
      _Row(layout, first, math.min(room, math.max(used, 1))),
      _Row(layout, rest, math.max(left, 4)),
    );
  }
}
