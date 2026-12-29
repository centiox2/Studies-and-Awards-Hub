import 'dart:math' as math;

import '../text_line.dart';
import 'page_reader.dart';

/// Writing in one look.
class Span {
  Span(
    this.text, {
    required this.font,
    required this.size,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.struck = false,
    this.color = 0,
    this.mark,
    this.raised = 0,
  });
  String text;
  final String font;
  final double size;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool struck;
  final int color;

  /// The colour behind it, as from a marker pen.
  final int? mark;

  /// 1 above the line, -1 under it.
  final int raised;

  bool like(Span o) =>
      font == o.font &&
      (size - o.size).abs() < .3 &&
      bold == o.bold &&
      italic == o.italic &&
      underline == o.underline &&
      struck == o.struck &&
      color == o.color &&
      mark == o.mark &&
      raised == o.raised;
}

enum Aligned { left, centre, right, both }

/// A part of a page, from the top down.
sealed class Block {
  Block(this.top, this.bottom);
  final double top;
  double bottom;
}

class Paragraph extends Block {
  Paragraph(super.top, super.bottom, this.from, this.to)
    : left = from,
      right = from;

  /// The area it's in, on the page: all of it, a column or a cell.
  final double from;
  final double to;
  final spans = <Span>[];

  /// Where its lines start, and how far the longest goes, on the page.
  double left;
  double right;

  /// Of the first line only, from [left].
  double first = 0;
  Aligned align = Aligned.left;

  /// Between one line and the next.
  double? step;

  /// Where writing after a tab starts, on the page.
  final tabs = <double>[];

  /// The writing after the last tab ends at the right edge: where.
  double? tabEnd;

  /// How many lines it has on the page.
  int lines = 1;

  /// A line across under it.
  bool ruled = false;

  double get size => spans.fold(0, (a, s) => math.max(a, s.size));
  String get text => spans.map((s) => s.text).join();
}

class PictureBlock extends Block {
  PictureBlock(this.picture) : super(picture.top, picture.top + picture.height);
  final Placed picture;
}

class Cell {
  Cell(this.row, this.column, this.rows, this.columns);
  final int row;
  final int column;
  final int rows;
  final int columns;
  List<Block> blocks = const [];
  int? fill;
  bool middle = false;
}

class TableBlock extends Block {
  TableBlock(this.xs, this.ys, this.cells, this.color)
    : super(ys.first, ys.last);

  /// Where its columns and rows start and end.
  final List<double> xs;
  final List<double> ys;
  final List<Cell> cells;
  final int color;

  int get columns => xs.length - 1;
  int get rows => ys.length - 1;
}

/// The words the device read in a picture of a page, as letters on it.
void addRead(PageMarks page, List<ReadLine> lines) {
  if (lines.isEmpty) return;
  final heights = [for (final l in lines) l.height * page.height]..sort();
  final usual = heights[heights.length ~/ 2];
  for (final l in lines) {
    final text = l.text.trim();
    if (text.isEmpty) continue;
    var tall = l.height * page.height;
    // Up to how many letters go under the line: the same size after all.
    if ((tall / usual - 1).abs() < .28) tall = usual;
    final size = (tall * .84 * 2).round() / 2;
    final each = l.width * page.width / text.length;
    final foot = (l.top + l.height * .8) * page.height;
    var x = l.left * page.width;
    for (final w in text.split(RegExp(r'\s+'))) {
      page.letters.add(
        Letter(w, x, foot, each * w.length, size.clamp(5, 72), null, 0),
      );
      x += each * (w.length + 1);
    }
  }
}

/// Puts a page's letters and lines together as paragraphs and tables, in
/// the order they're read.
class PageLayout {
  PageLayout(this.page);
  final PageMarks page;

  List<Block> blocks() {
    final tables = <TableBlock>[];
    final loose = <Rule>[];
    final ticks = <Rule>[];
    _tables(tables, loose, ticks);
    final letters = _boxed(_once(page.letters), ticks);
    final out = <Block>[...tables];
    var rest = letters;
    final pictures = <PictureBlock>[
      for (final p in page.pictures)
        // Specks, and the scan the writing was read from.
        if (p.width > 8 &&
            p.height > 8 &&
            !(p.width * p.height > page.width * page.height * .7 &&
                letters.length > 25))
          PictureBlock(p),
    ];
    for (final t in tables) {
      final mine = <Letter>[], others = <Letter>[];
      for (final l in rest) {
        (_in(l, t.xs.first, t.ys.first, t.xs.last, t.ys.last) ? mine : others)
            .add(l);
      }
      rest = others;
      for (final c in t.cells) {
        final l = t.xs[c.column], r = t.xs[c.column + c.columns];
        final top = t.ys[c.row], b = t.ys[c.row + c.rows];
        final here = [
          for (final x in mine)
            if (_in(x, l, top, r, b)) x,
        ];
        final inside = [
          for (final p in pictures)
            if (_holds(l, top, r, b, p.picture)) p,
        ];
        pictures.removeWhere(inside.contains);
        final pad = math.min(5.4, (r - l) / 6);
        final lines = _lines(here, loose);
        final blocks = <Block>[
          ..._paragraphs(lines, l + pad, r - pad),
          ...inside,
        ]..sort((a, b) => a.top.compareTo(b.top));
        c.blocks = blocks;
        if (blocks.isNotEmpty) {
          final above = blocks.first.top - top, under = b - blocks.last.bottom;
          c.middle = above > 4 && (above - under).abs() < 5;
        }
        for (final f in page.fills) {
          final mx = (l + r) / 2, my = (top + b) / 2;
          if (f.color != 0xffffff &&
              f.left < mx &&
              f.right > mx &&
              f.top < my &&
              f.bottom > my &&
              f.bottom - f.top < (b - top) * 3 &&
              f.color != 0) {
            c.fill = f.color;
          }
        }
      }
    }
    final lines = _lines(rest, loose);
    out.addAll(pictures);
    // A table or wide picture stops columns: read what's over it first.
    final stops = [
      for (final b in out)
        if (b is TableBlock || b is PictureBlock && b.picture.width > 200) b,
    ]..sort((a, b) => a.top.compareTo(b.top));
    var done = 0;
    for (final s in [...stops, null]) {
      final to = s?.top ?? double.infinity;
      var end = done;
      while (end < lines.length && lines[end].y < to + 2) {
        end++;
      }
      if (end > done) out.addAll(_area(lines.sublist(done, end), 0));
      done = end;
    }
    for (final r in loose) {
      if (r.right - r.left > page.width * .5) {
        out.add(Paragraph(r.top, r.bottom, r.left, r.right)..ruled = true);
      }
    }
    return _ordered(out);
  }

  /// Down the page; parts of columns stay in the order they were found.
  List<Block> _ordered(List<Block> all) {
    final columns = _columns;
    double key(Block b) => columns[b] ?? b.top;
    final order = {for (final (i, b) in all.indexed) b: i};
    return [...all]..sort((a, b) {
      final d = key(a).compareTo(key(b));
      return d != 0 ? d : order[a]!.compareTo(order[b]!);
    });
  }

  /// Where blocks in columns go: together, where the columns start.
  final _columns = <Block, double>{};

  static bool _in(Letter l, double left, double top, double right, double b) {
    final x = l.x + l.width / 2, y = l.y - l.size * .3;
    return x >= left && x <= right && y >= top && y <= b;
  }

  static bool _holds(double l, double t, double r, double b, Placed p) {
    final x = p.left + p.width / 2, y = p.top + p.height / 2;
    return x > l && x < r && y > t && y < b;
  }

  /// Letters drawn twice, a hair apart, to look bold: once.
  static List<Letter> _once(List<Letter> all) {
    final seen = <(int, int, String)>{};
    final out = <Letter>[];
    for (final l in all) {
      final x = l.x.round(), y = l.y.round();
      var twice = false;
      for (var dx = -1; dx <= 1 && !twice; dx++) {
        for (var dy = -1; dy <= 1 && !twice; dy++) {
          twice = seen.contains((x + dx, y + dy, l.text));
        }
      }
      // "ll" in small print isn't one letter twice.
      if (twice && l.text.trim().isNotEmpty) {
        final again = out.reversed
            .take(4000)
            .any(
              (o) =>
                  o.text == l.text &&
                  (o.x - l.x).abs() < math.min(.9, l.width * .3) &&
                  (o.y - l.y).abs() < .9,
            );
        if (again) continue;
      }
      seen.add((x, y, l.text));
      out.add(l);
    }
    return out;
  }

  /// [letters] with the small [boxes] drawn between them as letters too,
  /// ticked or not.
  List<Letter> _boxed(List<Letter> letters, List<Rule> boxes) {
    if (boxes.isEmpty) return letters;
    final out = [...letters];
    for (final b in boxes) {
      bool inside(Letter l) =>
          _in(l, b.left - 1, b.top - 1, b.right + 1, b.bottom + 1);
      final ticked =
          out.any(inside) ||
          // Slanted lines: a cross or a tick.
          page.slants.any((s) {
            final x = (s.left + s.right) / 2, y = (s.top + s.bottom) / 2;
            return x > b.left && x < b.right && y > b.top && y < b.bottom;
          });
      out.removeWhere(inside);
      // On the line of the writing nearest to it.
      final my = (b.top + b.bottom) / 2;
      Letter? near;
      var best = 80.0;
      for (final l in letters) {
        if (inside(l) || my > l.y + l.size * .35 || my < l.y - l.size) continue;
        final d = l.x >= b.right ? l.x - b.right : b.left - l.x - l.width;
        if (d < best) {
          best = d;
          near = l;
        }
      }
      final tall = b.bottom - b.top;
      out.add(
        Letter(
          ticked ? '☒' : '☐',
          b.left,
          near?.y ?? b.bottom - tall * .1,
          b.right - b.left,
          near?.size ?? tall,
          null,
          near?.color ?? 0,
        ),
      );
    }
    return out;
  }

  // ---- Tables ----

  void _tables(List<TableBlock> out, List<Rule> loose, List<Rule> ticks) {
    final across = <Rule>[], down = <Rule>[];
    final rules = _ticks(page.rules, ticks);
    for (final r in rules) {
      final w = r.right - r.left, h = r.bottom - r.top;
      if (r.color == 0xffffff || across.length + down.length > 6000) continue;
      if (h <= 3.2 && w > 6 && w > h * 2) across.add(r);
      if (w <= 3.2 && h > 4 && h > w * 1.3) down.add(r);
    }
    final all = [...across, ...down];
    final up = [for (var i = 0; i < all.length; i++) i];
    int root(int i) {
      while (up[i] != i) {
        i = up[i] = up[up[i]];
      }
      return i;
    }

    bool touch(Rule a, Rule b) =>
        a.left <= b.right + 2.5 &&
        b.left <= a.right + 2.5 &&
        a.top <= b.bottom + 2.5 &&
        b.top <= a.bottom + 2.5;
    for (var i = 0; i < across.length; i++) {
      for (var k = 0; k < down.length; k++) {
        if (touch(across[i], down[k])) {
          up[root(i)] = root(across.length + k);
        }
      }
    }
    // Lines drawn a cell at a time.
    for (final (part, off) in [(across, 0), (down, across.length)]) {
      final order = [for (var i = 0; i < part.length; i++) i]
        ..sort(
          (a, b) => off == 0
              ? part[a].top.compareTo(part[b].top)
              : part[a].left.compareTo(part[b].left),
        );
      for (var i = 0; i < order.length; i++) {
        for (var k = i + 1; k < order.length && k < i + 60; k++) {
          final a = part[order[i]], b = part[order[k]];
          if (off == 0 ? b.top > a.top + 2 : b.left > a.left + 2) break;
          if (touch(a, b)) up[root(off + order[i])] = root(off + order[k]);
        }
      }
    }
    final groups = <int, List<Rule>>{};
    for (var i = 0; i < all.length; i++) {
      groups.putIfAbsent(root(i), () => []).add(all[i]);
    }
    for (final g in groups.values) {
      final h = [
        for (final r in g)
          if (across.contains(r)) r,
      ];
      final v = [
        for (final r in g)
          if (!across.contains(r)) r,
      ];
      final t = h.length < 2 || v.length < 2 ? null : _table(h, v);
      if (t == null) {
        loose.addAll(h);
      } else {
        out.add(t);
      }
    }
    out.sort((a, b) => a.top.compareTo(b.top));
    // A table in a cell of another: only the outer one, with its writing.
    for (var i = out.length - 1; i > 0; i--) {
      if (out
          .take(i)
          .any(
            (o) =>
                o.xs.first <= out[i].xs.first + 1 &&
                o.xs.last >= out[i].xs.last - 1 &&
                o.ys.last >= out[i].ys.last - 1,
          )) {
        out.removeAt(i);
      }
    }
  }

  /// [rules] without the ones that draw small boxes to tick: those go in
  /// [ticks]. They can stand right against the lines of a table.
  static List<Rule> _ticks(List<Rule> rules, List<Rule> ticks) {
    final short = <Rule>[], long = <Rule>[];
    for (final r in rules) {
      final w = r.right - r.left, h = r.bottom - r.top;
      (w <= 20 && h <= 20 && r.color != 0xffffff ? short : long).add(r);
    }
    if (short.length < 4 || short.length > 4000) return rules;
    bool touch(Rule a, Rule b) =>
        a.left <= b.right + .6 &&
        b.left <= a.right + .6 &&
        a.top <= b.bottom + .6 &&
        b.top <= a.bottom + .6;
    short.sort((a, b) => a.top.compareTo(b.top));
    final rest = {...short};
    for (final s in short) {
      if (!rest.remove(s)) continue;
      final group = [s];
      for (var i = 0; i < group.length; i++) {
        final more = <Rule>[];
        for (final o in rest) {
          if (o.top > group[i].bottom + .6) break;
          if (touch(group[i], o)) more.add(o);
        }
        rest.removeAll(more);
        group.addAll(more);
      }
      final tick = _tick(group);
      if (tick != null && !long.any((o) => touch(o, tick))) {
        ticks.add(tick);
      } else {
        long.addAll(group);
      }
    }
    return ticks.isEmpty ? rules : long;
  }

  /// The box that [g] draws, when it's one to tick.
  static Rule? _tick(List<Rule> g) {
    if (g.length < 4 || g.length > 12) return null;
    final l = g.map((r) => r.left).reduce(math.min);
    final t = g.map((r) => r.top).reduce(math.min);
    final r = g.map((r) => r.right).reduce(math.max);
    final b = g.map((r) => r.bottom).reduce(math.max);
    final w = r - l, h = b - t;
    if (w < 5 || h < 5 || w > 20 || h > 20 || w > h * 1.4 || h > w * 1.4) {
      return null;
    }
    // All four sides, and nothing across the middle.
    bool at(double x, double y) => g.any(
      (o) =>
          o.left <= x + 1.5 &&
          o.right >= x - 1.5 &&
          o.top <= y + 1.5 &&
          o.bottom >= y - 1.5,
    );
    final mx = (l + r) / 2, my = (t + b) / 2;
    if (!at(l, my) || !at(r, my) || !at(mx, t) || !at(mx, b)) return null;
    return Rule(l, t, r, b, g.first.color);
  }

  static List<double> _places(Iterable<double> all) {
    final v = [...all]..sort();
    final out = <double>[];
    var sum = 0.0, n = 0;
    for (final x in v) {
      if (n > 0 && x - sum / n > 2.6) {
        out.add(sum / n);
        sum = 0;
        n = 0;
      }
      sum += x;
      n++;
    }
    if (n > 0) out.add(sum / n);
    return out;
  }

  TableBlock? _table(List<Rule> h, List<Rule> v) {
    final xs = _places(v.map((r) => (r.left + r.right) / 2));
    final ys = _places(h.map((r) => (r.top + r.bottom) / 2));
    if (xs.length < 2 || ys.length < 2 || xs.length > 60) return null;
    final wide = xs.last - xs.first, tall = ys.last - ys.first;
    if (wide < 30 || tall < 8) return null;
    final rows = ys.length - 1, columns = xs.length - 1;
    if (rows * columns > 20000) return null;
    // A frame round the whole page.
    if (rows * columns <= 2 && tall > page.height * .55) return null;
    bool right(int row, int column) {
      final x = xs[column + 1], y = (ys[row] + ys[row + 1]) / 2;
      return v.any(
        (r) =>
            ((r.left + r.right) / 2 - x).abs() < 3 &&
            r.top <= y &&
            r.bottom >= y,
      );
    }

    bool under(int row, int column) {
      final y = ys[row + 1], x = (xs[column] + xs[column + 1]) / 2;
      return h.any(
        (r) =>
            ((r.top + r.bottom) / 2 - y).abs() < 3 &&
            r.left <= x &&
            r.right >= x,
      );
    }

    final taken = [for (var i = 0; i < rows; i++) List.filled(columns, false)];
    final cells = <Cell>[];
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < columns; c++) {
        if (taken[r][c]) continue;
        var w = 1;
        while (c + w < columns && !taken[r][c + w] && !right(r, c + w - 1)) {
          w++;
        }
        var n = 1;
        while (r + n < rows &&
            [
              for (var k = c; k < c + w; k++)
                !taken[r + n][k] && !under(r + n - 1, k),
            ].every((x) => x)) {
          n++;
        }
        for (var i = r; i < r + n; i++) {
          for (var k = c; k < c + w; k++) {
            taken[i][k] = true;
          }
        }
        cells.add(Cell(r, c, n, w));
      }
    }
    return TableBlock(xs, ys, cells, h.first.color);
  }

  // ---- Lines ----

  List<_Line> _lines(List<Letter> letters, List<Rule> rules) {
    final all = [
      for (final l in letters)
        if (l.text.trim().isNotEmpty) l,
    ];
    final order = {for (final (i, l) in all.indexed) l: i};
    all.sort((a, b) {
      final d = b.size.compareTo(a.size);
      return d != 0 ? d : order[a]!.compareTo(order[b]!);
    });
    final lines = <_Line>[];
    _Line? last;
    for (final l in all) {
      bool fits(_Line n) {
        final dy = l.y - n.y;
        return l.size > n.size * .8
            ? dy.abs() < n.size * .32
            // Raised or lowered, beside the line's own letters.
            : dy > -n.size * .62 && dy < n.size * .3;
      }

      _Line? into = last != null && fits(last) ? last : null;
      if (into == null) {
        var best = double.infinity;
        for (final n in lines) {
          final d = (n.y - l.y).abs();
          if (d < best && fits(n)) {
            best = d;
            into = n;
          }
        }
      }
      if (into == null) lines.add(into = _Line(l.y, l.size));
      into.letters.add(l);
      last = into;
    }
    lines.sort((a, b) => a.y.compareTo(b.y));
    for (final n in lines) {
      n.build(rules, page.fills);
    }
    return lines;
  }

  // ---- Columns ----

  List<Block> _area(List<_Line> lines, int depth) {
    final split = depth < 3 ? _gutter(lines) : null;
    if (split == null) {
      final left = lines.map((l) => l.left).reduce(math.min);
      final right = lines.map((l) => l.right).reduce(math.max);
      return _paragraphs(lines, left, right);
    }
    final (x, from, to) = split;
    final before = lines.sublist(0, from), after = lines.sublist(to);
    final left = <_Line>[], right = <_Line>[];
    for (final l in lines.sublist(from, to)) {
      final (a, b) = l.cut(x);
      if (a != null) left.add(a);
      if (b != null) right.add(b);
    }
    final top = lines[from].y;
    final out = <Block>[if (before.isNotEmpty) ..._area(before, depth + 1)];
    for (final side in [left, right]) {
      final blocks = _area(side, depth + 1);
      for (final b in blocks) {
        _columns[b] = top - .01;
      }
      out.addAll(blocks);
    }
    if (after.isNotEmpty) out.addAll(_area(after, depth + 1));
    return out;
  }

  /// Where two columns part: the place across, and the lines from and to.
  (double, int, int)? _gutter(List<_Line> lines) {
    if (lines.length < 6) return null;
    final l = lines.map((x) => x.left).reduce(math.min);
    final r = lines.map((x) => x.right).reduce(math.max);
    if (r - l < 200) return null;
    (double, int, int)? best;
    var most = 0;
    for (var x = l + (r - l) * .2; x < l + (r - l) * .8; x += 3) {
      var start = 0, a = 0, b = 0, both = 0;
      void end(int to) {
        // Lines on one side only at the start or end aren't in columns.
        final few = math.min(a, b);
        if (few >= 5 && few > most) {
          var words = 0, words2 = 0;
          var from = start, last = to;
          while (from < last && !lines[from].sides(x)) {
            from++;
          }
          while (last > from && !lines[last - 1].sides(x)) {
            last--;
          }
          for (var i = start; i < to; i++) {
            final (p, q) = lines[i].cut(x);
            words += p?.count ?? 0;
            words2 += q?.count ?? 0;
          }
          final full = words / a > 22 && words2 / b > 22;
          final apart = both < math.max(a, b) * .4;
          if (full || apart && words / a > 8 && words2 / b > 8) {
            most = few;
            best = apart ? (x, start, to) : (x, from, last);
          }
        }
      }

      for (final (i, n) in lines.indexed) {
        if (n.crosses(x)) {
          end(i);
          start = i + 1;
          a = b = both = 0;
          continue;
        }
        final hasA = n.left < x, hasB = n.right > x;
        if (hasA) a++;
        if (hasB) b++;
        if (hasA && hasB) both++;
      }
      end(lines.length);
    }
    return best;
  }

  // ---- Paragraphs ----

  static final _mark = RegExp(
    r'^(?:[•▪■●○◦‣➢✓✔❖◆☐☒☑□–-]|\(?(?:\d{1,3}|[a-zA-Z]|[ivxIVX]{1,5})[.)])$',
  );

  List<Paragraph> _paragraphs(List<_Line> lines, double left, double right) {
    final out = <Paragraph>[];
    Paragraph? now;
    _Line? last;
    var steps = <double>[];
    var ends = <double>[];
    void close() {
      final p = now;
      if (p == null) return;
      if (steps.isNotEmpty) {
        steps.sort();
        p.step = steps[steps.length ~/ 2];
      }
      if (p.align == Aligned.left &&
          ends.length >= 3 &&
          ends.take(ends.length - 1).every((e) => (e - right).abs() < 2.5)) {
        p.align = Aligned.both;
      }
      now = null;
      steps = [];
      ends = [];
    }

    Aligned aligned(_Line l) {
      if (l.parts.length > 1) return Aligned.left;
      final a = l.left - left, b = right - l.right;
      final middle = (l.left + l.right) / 2;
      final near = math.max(3.0, l.size * .4);
      if (a > l.size * 1.5 &&
          b > l.size * 1.5 &&
          (((left + right) / 2 - middle).abs() < near ||
              (page.width / 2 - middle).abs() < near && right - left > 200)) {
        return Aligned.centre;
      }
      if (a > (right - left) * .35 && b < 3 && a > l.size * 4) {
        return Aligned.right;
      }
      return Aligned.left;
    }

    // Lines that start at one place and end at others: beside something, not
    // against the right.
    bool level(int i) {
      final l = lines[i];
      for (final k in [i - 1, i + 1]) {
        if (k < 0 || k >= lines.length) continue;
        final o = lines[k];
        if ((o.y - l.y).abs() < l.size * 2.2 && (o.left - l.left).abs() < 1.5) {
          return true;
        }
      }
      return false;
    }

    for (final (i, l) in lines.indexed) {
      final p = now, before = last;
      var how = aligned(l);
      if (how == Aligned.right && level(i)) how = Aligned.left;
      final item = _mark.hasMatch(l.firstWord) && l.words > 1;
      var fresh = p == null || before == null;
      if (!fresh) {
        final dy = l.y - before.y;
        final size = math.max(l.size, before.size);
        final usual = steps.isEmpty ? null : steps.last;
        fresh =
            item ||
            l.parts.length > 1 ||
            before.parts.length > 1 ||
            how != p.align ||
            dy > size * 1.85 ||
            dy < size * .5 ||
            usual != null && dy > usual * 1.22 ||
            (l.size / before.size - 1).abs() > .12 ||
            l.bold != before.bold ||
            how == Aligned.left &&
                (before.right + l.firstWide + l.size * .3 < right - 1 ||
                    // A first line further in: the next paragraph.
                    l.left > before.left + l.size && l.left > p.left + l.size ||
                    l.left < p.left - l.size * .8 &&
                        // Not when only the first line stood further in.
                        (ends.length > 1 || p.left - l.left > l.size * 5));
      }
      if (fresh) {
        close();
        final start = now = Paragraph(
          l.y - l.size * .92,
          l.y + l.size * .24,
          left,
          right,
        )..align = how;
        out.add(start);
        if (l.parts.length > 1) {
          for (final x in l.parts.skip(1)) {
            start.tabs.add(x.left);
          }
          if (right - l.right < 3) start.tabEnd = l.right;
        }
        _add(start, l, null);
        start.left = l.left;
        // What follows a bullet or number stands further in.
        if (item && l.parts.length == 1) {
          start
            ..left = l.second
            ..first = l.left - l.second;
        } else if (item && l.parts.length == 2) {
          start
            ..left = l.parts[1].left
            ..first = l.left - l.parts[1].left;
        }
      } else {
        steps.add(l.y - before!.y);
        p!.lines++;
        _add(p, l, how == Aligned.left ? ' ' : '\n');
        p.bottom = l.y + l.size * .24;
        final at = l.left;
        if (ends.length == 1 && how == Aligned.left && p.first == 0) {
          final off = p.left - at;
          // The first line stands further in (or out) than the rest.
          if (off.abs() > 3) {
            p
              ..first = off
              ..left = at;
          }
        }
      }
      now!.right = math.max(now!.right, l.right);
      ends.add(l.right);
      last = l;
    }
    close();
    return out;
  }

  static void _add(Paragraph p, _Line l, String? between) {
    if (between != null && p.spans.isNotEmpty) {
      final end = p.spans.last;
      // A word cut at the end of a line is whole again.
      if (between == ' ' && end.text.endsWith('\u00ad')) {
        end.text = end.text.substring(0, end.text.length - 1);
      } else if (between == ' ' &&
          RegExp('[a-zà-ÿ]-\$').hasMatch(end.text) &&
          RegExp('^[a-zà-ÿ]').hasMatch(l.firstWord)) {
        end.text = end.text.substring(0, end.text.length - 1);
      } else {
        end.text += between;
      }
    }
    for (final s in l.spans) {
      if (p.spans.isNotEmpty && p.spans.last.like(s)) {
        p.spans.last.text += s.text;
      } else {
        p.spans.add(
          Span(
            s.text,
            font: s.font,
            size: s.size,
            bold: s.bold,
            italic: s.italic,
            underline: s.underline,
            struck: s.struck,
            color: s.color,
            mark: s.mark,
            raised: s.raised,
          ),
        );
      }
    }
  }
}

/// A piece of a line with nothing wide between its words.
class _Part {
  _Part(this.left, this.right);
  final double left;
  double right;
  int count = 0;
}

class _Line {
  _Line(this.y, this.size);
  final double y;
  final double size;
  final letters = <Letter>[];
  final parts = <_Part>[];
  final spans = <Span>[];
  String firstWord = '';
  double firstWide = 0;

  /// Where its second word starts.
  double second = 0;
  int words = 0;
  bool bold = false;
  List<Rule> _rules = const [];
  List<Rule> _fills = const [];

  double get left => parts.first.left;
  double get right => parts.last.right;
  int get count => parts.fold(0, (a, p) => a + p.count);

  bool crosses(double x) => parts.any((p) => p.left < x + 5 && p.right > x - 5);
  bool sides(double x) => left < x && right > x;

  (_Line?, _Line?) cut(double x) {
    _Line? of(bool Function(Letter l) mine) {
      final some = letters.where(mine).toList();
      if (some.isEmpty) return null;
      final big = some.fold(0.0, (a, l) => math.max(a, l.size));
      return _Line(some.firstWhere((l) => l.size == big).y, big)
        ..letters.addAll(some)
        ..build(_rules, _fills);
    }

    return (of((l) => l.x < x), of((l) => l.x >= x));
  }

  void build(List<Rule> rules, List<Rule> fills) {
    _rules = rules;
    // Behind this line only: not a box, a cell or the page.
    _fills = fills;
    final marks = [
      for (final f in fills)
        if (f.color != 0xffffff &&
            f.color != 0 &&
            f.bottom - f.top < size * 2.2 &&
            f.top < y - size * .3 &&
            f.bottom > y - size * .3 &&
            f.top > y - size * 1.6)
          f,
    ];
    letters.sort((a, b) => a.x.compareTo(b.x));
    final gaps = <double>[
      for (var i = 1; i < letters.length; i++)
        letters[i].x - letters[i - 1].x - letters[i - 1].width,
    ];
    // Letters set apart for looks aren't words.
    var apart = 0.0;
    if (gaps.length > 5 && letters.every((l) => l.text.length == 1)) {
      final order = [...gaps]..sort();
      final mid = order[order.length ~/ 2];
      if (mid > size * .12) apart = mid;
    }
    var thick = 0.0, all = 0.0;
    final word = StringBuffer();
    var wordFrom = letters.first.x;
    void endWord(double at) {
      words++;
      if (words == 1) {
        firstWord = '$word';
        firstWide = at - wordFrom;
      }
      word.clear();
    }

    for (final (i, l) in letters.indexed) {
      final gap = i == 0 ? 0.0 : gaps[i - 1];
      final em = i == 0 ? l.size : math.min(l.size, letters[i - 1].size);
      var space = '';
      if (i == 0) {
        parts.add(_Part(l.x, l.x + l.width));
      } else if (gap > math.max(em * 1.9 + apart, 12)) {
        space = '\t';
        parts.add(_Part(l.x, l.x + l.width));
      } else if (gap > em * .16 + apart || l.font == null) {
        space = ' ';
      }
      if (space.isNotEmpty) {
        endWord(letters[i - 1].x + letters[i - 1].width);
        if (words == 1) second = l.x;
        wordFrom = l.x;
      }
      word.write(l.text);
      parts.last
        ..right = math.max(parts.last.right, l.x + l.width)
        ..count += l.text.length;
      final f = l.font;
      final heavy = f?.bold ?? false;
      all += l.width;
      if (heavy) thick += l.width;
      final small = l.size < size * .82;
      final off = y - l.y;
      final span = Span(
        l.text,
        font: f?.family ?? 'Calibri',
        // Halves of a point, as Word has.
        size:
            ((small && off.abs() > size * .1 ? size : l.size) * 2).round() / 2,
        bold: heavy,
        italic: f?.italic ?? false,
        color: l.hidden ? 0 : l.color,
        mark: marks
            .where(
              (f) =>
                  f.left <= l.x + l.width * .5 && f.right >= l.x + l.width * .5,
            )
            .lastOrNull
            ?.color,
        struck: rules.any(
          (r) =>
              r.top < l.y - l.size * .15 &&
              r.top > l.y - l.size * .45 &&
              r.left <= l.x + l.width * .5 &&
              r.right >= l.x + l.width * .5 &&
              r.right <= letters.last.x + letters.last.width + 4 &&
              r.left >= letters.first.x - 4,
        ),
        underline: rules.any(
          (r) =>
              r.top - l.y > -.5 &&
              r.top - l.y < l.size * .22 + 1 &&
              r.left <= l.x + l.width * .5 &&
              r.right >= l.x + l.width * .5 &&
              // Under words, not across the page.
              r.right <= letters.last.x + letters.last.width + 4 &&
              r.left >= letters.first.x - 4,
        ),
        raised: small && off > size * .2
            ? 1
            : small && off < -size * .08
            ? -1
            : 0,
      );
      if (spans.isNotEmpty && spans.last.like(span)) {
        spans.last.text += space + l.text;
      } else {
        if (space.isNotEmpty && spans.isNotEmpty) spans.last.text += space;
        spans.add(span);
      }
    }
    endWord(letters.last.x + letters.last.width);
    bold = all > 0 && thick > all * .6;
  }
}

/// [blocks] as plain text: a line a paragraph, tabs in tables.
String textOf(List<Block> blocks) {
  final out = StringBuffer();
  double? foot;
  for (final b in blocks) {
    switch (b) {
      case Paragraph():
        if (b.ruled || b.text.trim().isEmpty) continue;
        if (foot != null && b.top - foot > b.size * .7) out.writeln();
        out.writeln(b.text.trimRight());
      case TableBlock():
        if (foot != null) out.writeln();
        for (var r = 0; r < b.rows; r++) {
          out.writeln(
            [
              for (final c in b.cells)
                if (c.row == r)
                  textOf(c.blocks).trim().replaceAll(RegExp(r'\s*\n\s*'), ' '),
            ].join('\t').trimRight(),
          );
        }
      case PictureBlock():
        continue;
    }
    foot = b.bottom;
  }
  return '$out';
}
