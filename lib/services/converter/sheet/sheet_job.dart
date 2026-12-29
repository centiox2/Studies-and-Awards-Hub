import 'dart:math' as math;

import '../convert_host.dart';
import '../converter_jobs.dart';
import '../converter_problem.dart';
import '../ink.dart';
import '../pictures.dart';
import '../word/word_ops.dart';
import '../word/word_pdf.dart';
import '../word/zip_parts.dart';
import 'sheet_reader.dart';

/// Which way round the paper is.
enum SheetPaper {
  auto('What fits best'),
  portrait('Upright'),
  landscape('Sideways');

  const SheetPaper(this.label);
  final String label;
}

/// Excel files and tables (.csv) as PDFs that print neatly: columns made to
/// fit, headings on every page, page numbers.
class SheetJob extends ConvertJob {
  const SheetJob(this.files, {this.paper = SheetPaper.auto, this.lines = true});

  final List<SourceFile> files;
  final SheetPaper paper;

  /// Thin lines between the cells.
  final bool lines;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) async => [
    for (final (i, f) in files.indexed)
      await _one(
        files.length == 1
            ? host
            : PartHost(host, i / files.length, (i + 1) / files.length, f.name),
        f,
      ),
  ];

  Future<ConvertedFile> _one(ConvertHost host, SourceFile f) async {
    host.progress(.05, 'Reading the table');
    final bytes = f.read();
    final List<SheetTable> tables;
    var skipped = const <String>[];
    if (f.kind == FileKind.csv) {
      tables = [readCsv(bytes, f.baseName)];
    } else {
      final read = readSheets(bytes);
      tables = read.tables;
      skipped = read.skipped;
    }
    if (tables.every((t) => t.rows.isEmpty)) {
      throw const ConverterProblem('There’s nothing in this table to print.');
    }
    final ink = Ink(host);
    final pages = <WordPage>[];
    for (final (i, t) in tables.indexed) {
      if (t.rows.isEmpty) continue;
      host.progress(.15 + .55 * i / tables.length, t.name);
      pages.addAll(
        await ink.ready(
          () => _Layout(
            ink,
            t,
            paper: paper,
            lines: lines,
            title: tables.length > 1 ? '${f.baseName} · ${t.name}' : f.baseName,
          ).pages(),
        ),
      );
    }
    final bytesOut = await WordPdf(
      host,
      HeldParts(),
    ).write(pages, title: f.baseName);
    return ConvertedFile(
      '${f.baseName}.pdf',
      bytesOut,
      before: bytes.length,
      pages: pages.length,
      notes: [
        if (skipped.isNotEmpty)
          skipped.length == 1
              ? 'The hidden sheet “${skipped.single}” isn’t in it.'
              : '${skipped.length} hidden sheets aren’t in it.',
        if (tables.any((t) => t.hidRows || t.hidColumns))
          'Hidden rows and columns aren’t in it.',
      ],
    );
  }
}

class _Layout {
  _Layout(
    this.ink,
    this.t, {
    required this.paper,
    required this.lines,
    required this.title,
  });

  final Ink ink;
  final SheetTable t;
  final SheetPaper paper;
  final bool lines;
  final String title;

  static const _font = 'Calibri';
  static const _short = 595.28, _long = 841.89, _edge = 34.0;

  /// Below this the letters can't be read: the columns go on another page.
  static const _least = .55;

  late final List<int> _columns;
  final _wide = <int, double>{};

  /// Cells covered by the one they're merged with.
  final _covered = <(int, int)>{};

  double get _pad => 3;

  double _measure(SheetCell c) => ink
      .line(
        c.text,
        c.look.size,
        bold: c.look.bold,
        italic: c.look.italic,
        color: c.look.color,
        font: _font,
      )
      .width;

  void _size() {
    final used = <int>{};
    for (final r in t.rows.values) {
      for (final MapEntry(key: c, value: cell) in r.entries) {
        if (cell.text.isNotEmpty) used.add(c);
      }
    }
    for (final MapEntry(key: (r, c), value: (down, across))
        in t.merges.entries) {
      for (var i = r; i < r + math.min(down, 2000); i++) {
        for (var k = c; k < c + math.min(across, 200); k++) {
          if (i != r || k != c) _covered.add((i, k));
          if (t.rows[r]?[c]?.text.isNotEmpty ?? false) used.add(k);
        }
      }
    }
    if (used.isEmpty) used.add(0);
    // Empty ones between are kept, as they keep things apart.
    final first = used.reduce(math.min), last = used.reduce(math.max);
    _columns = [
      for (var c = first; c <= last; c++)
        if (used.contains(c) || t.widths[c] != null || last - first < 60) c,
    ];
    for (final c in _columns) {
      _wide[c] = used.contains(c)
          ? (t.widths[c] ?? t.usualWidth) * 5.3 + 4
          : math.min(24, (t.widths[c] ?? t.usualWidth) * 5.3);
    }
    // Numbers are never cut; words get room up to a point.
    var seen = 0;
    for (final MapEntry(key: r, value: row) in t.rows.entries) {
      if (++seen > 3000) break;
      for (final MapEntry(key: c, value: cell) in row.entries) {
        if (cell.text.isEmpty || t.merges.containsKey((r, c))) continue;
        final file = t.widths[c] != null;
        if (file && !cell.number) continue;
        final need = _measure(cell) + 2 * _pad + 1;
        final most = cell.number ? 220.0 : 190.0;
        _wide[c] = math.max(_wide[c] ?? 0, math.min(need, most));
      }
    }
    if (t.widths.isEmpty) {
      // Nothing said how wide: no wider than what's in them.
      for (final c in _columns) {
        var need = 18.0;
        for (final row in t.rows.values.take(3000)) {
          final cell = row[c];
          if (cell == null || cell.text.isEmpty) continue;
          need = math.max(need, _measure(cell) + 2 * _pad + 1);
        }
        _wide[c] = math.min(need, _wide[c]!);
      }
    }
  }

  List<WordPage> pages() {
    _size();
    final all = _columns.fold(0.0, (a, c) => a + _wide[c]!);
    final sideways = switch (paper) {
      SheetPaper.portrait => false,
      SheetPaper.landscape => true,
      SheetPaper.auto =>
        t.landscape ?? all * .8 > _short - 2 * _edge && _columns.length > 2,
    };
    final w = sideways ? _long : _short, h = sideways ? _short : _long;
    final room = w - 2 * _edge;
    var scale = math.min(1.0, room / all);
    final groups = <List<int>>[];
    if (scale >= _least) {
      groups.add(_columns);
    } else {
      scale = .7;
      var now = <int>[];
      var x = 0.0;
      for (final c in _columns) {
        // One column wider than the page gets all of it.
        _wide[c] = math.min(_wide[c]!, room / scale);
        if (now.isNotEmpty && (x + _wide[c]!) * scale > room + .1) {
          groups.add(now);
          now = [];
          x = 0;
        }
        now.add(c);
        x += _wide[c]!;
      }
      groups.add(now);
    }
    final out = <WordPage>[];
    for (final (i, g) in groups.indexed) {
      out.addAll(
        _group(
          g,
          w,
          h,
          scale,
          groups.length > 1 ? 'Columns, part ${i + 1} of ${groups.length}' : '',
        ),
      );
    }
    for (final (i, p) in out.indexed) {
      final n = ink.line(
        out.length == 1 ? '' : 'Page ${i + 1} of ${out.length}',
        8,
        color: 0x666666,
        font: _font,
      );
      p.main.addAll(n.at(w - _edge - n.width, h - 20, color: 0x666666));
    }
    return out;
  }

  List<WordPage> _group(
    List<int> columns,
    double w,
    double h,
    double scale,
    String part,
  ) {
    final at = <int, double>{};
    var x = _edge;
    for (final c in columns) {
      at[c] = x;
      x += _wide[c]! * scale;
    }
    final right = x;
    final bottom = h - 34;
    final out = <WordPage>[];
    late WordPage page;
    var y = 0.0;
    final rows = t.rows.keys.toList()..sort();
    final heads = [
      for (final r in rows)
        if (r < t.heads) r,
    ];

    void start() {
      page = WordPage(w, h);
      out.add(page);
      final name = ink
          .lines(
            part.isEmpty ? title : '$title · $part',
            9,
            w - 2 * _edge,
            color: 0x666666,
            font: _font,
            most: 1,
          )
          .first;
      page.main.addAll(name.at(_edge, 25, color: 0x666666));
      y = 36;
    }

    /// The cells of row [r], each in lines, and where they start and end.
    List<({SheetCell cell, double left, double wide, List<InkLine> lines})> lay(
      int r,
    ) {
      final row = t.rows[r]!;
      final made =
          <({SheetCell cell, double left, double wide, List<InkLine> lines})>[];
      for (final (i, c) in columns.indexed) {
        final cell = row[c];
        if (cell == null || _covered.contains((r, c))) continue;
        var wide = _wide[c]! * scale;
        final across = t.merges[(r, c)]?.$2 ?? 1;
        for (var k = i + 1; k < columns.length; k++) {
          if (columns[k] >= c + across) break;
          wide += _wide[columns[k]]! * scale;
        }
        final look = cell.look;
        final size = look.size * scale;
        final pad = _pad * scale;
        List<InkLine> write(double room, double size) => ink.lines(
          cell.text,
          size,
          room,
          bold: look.bold,
          italic: look.italic,
          color: look.color,
          font: _font,
        );

        var room = wide - 2 * pad;
        if (cell.text.isEmpty) {
          made.add((cell: cell, left: at[c]!, wide: wide, lines: const []));
          continue;
        }
        var lines = write(cell.number ? 1e6 : room, size);
        if (cell.number && lines.first.width > room) {
          // A number is never broken: smaller, till it fits.
          lines = write(1e6, size * math.max(.4, room / lines.first.width));
        }
        // Words go on over empty cells beside them, as on screen.
        if (!cell.number &&
            lines.length > 1 &&
            across == 1 &&
            look.side != CellSide.right &&
            look.side != CellSide.centre &&
            !cell.text.contains('\n')) {
          for (var k = i + 1; k < columns.length; k++) {
            if ((row[columns[k]]?.text.isNotEmpty ?? false) ||
                row[columns[k]]?.look.fill != null ||
                _covered.contains((r, columns[k]))) {
              break;
            }
            wide += _wide[columns[k]]! * scale;
          }
          if (wide - 2 * pad > room) {
            room = wide - 2 * pad;
            lines = write(room, size);
          }
        }
        made.add((cell: cell, left: at[c]!, wide: wide, lines: lines));
      }
      return made;
    }

    void put(int r) {
      final cells = lay(r);
      final rise = ink.rise(_font);
      double step(SheetCell c) => c.look.size * scale * (rise.up + rise.down);
      final gap = 1.6 * scale;
      double tall(int from) => cells.fold(
        11 * scale * (rise.up + rise.down),
        (a, c) => math.max(a, (c.lines.length - from) * step(c.cell)),
      );
      var from = 0;
      final many = cells.fold(0, (a, c) => math.max(a, c.lines.length));
      while (true) {
        final need = tall(from) + 2 * gap;
        var fits = many - from;
        var height = need;
        if (y + need > bottom) {
          final top = 36.0 + (heads.isEmpty || heads.contains(r) ? 0 : 60);
          if (y > top + 40 && need < bottom - top - 40 && from == 0) {
            start();
            if (!heads.contains(r)) heads.forEach(put);
            continue;
          }
          // Taller than a page: it goes on over the next.
          final most = cells.fold(1.0, (a, c) => math.max(a, step(c.cell)));
          fits = ((bottom - y - 2 * gap) / most).floor();
          if (fits < 1) {
            start();
            if (!heads.contains(r)) heads.forEach(put);
            // Headings as tall as the page would never leave room.
            if (((bottom - y - 2 * gap) / most).floor() < 1) return;
            continue;
          }
          fits = math.min(fits, many - from);
          height = math.min(fits * most + 2 * gap, bottom - y);
        }
        for (final c in cells) {
          if (c.cell.look.fill case final fill?) {
            page.back.add(FillOp(c.left, y, c.wide, height, fill));
          }
          final size = step(c.cell);
          final shown = c.lines.skip(from).take(fits).toList();
          final pad = _pad * scale;
          for (final (i, l) in shown.indexed) {
            final side = switch (c.cell.look.side) {
              CellSide.auto => c.cell.number ? CellSide.right : CellSide.left,
              final s => s,
            };
            final left = switch (side) {
              CellSide.right => c.left + c.wide - pad - l.width,
              CellSide.centre => c.left + (c.wide - l.width) / 2,
              _ => c.left + pad,
            };
            page.main.addAll(
              l.at(
                left,
                y + gap + i * size + c.cell.look.size * scale * rise.up,
                color: c.cell.look.color,
              ),
            );
          }
        }
        if (lines) _grid(page, r, columns, at, y, height, right);
        y += height;
        from += fits;
        if (from >= many) return;
        start();
        if (!heads.contains(r)) heads.forEach(put);
      }
    }

    start();
    for (final (i, r) in rows.indexed) {
      // An empty line or two in the sheet keeps its parts apart.
      if (i > 0 && r - rows[i - 1] > 1 && y < bottom - 40) {
        y += math.min(2, r - rows[i - 1] - 1) * 9 * scale;
      }
      put(r);
    }
    return out;
  }

  void _grid(
    WordPage page,
    int r,
    List<int> columns,
    Map<int, double> at,
    double y,
    double height,
    double right,
  ) {
    const color = 0xc9ced6;
    final left = at[columns.first]!;
    void across(double from, double to, double y) =>
        page.front.add(LineOp(from, y, to - from, 0, .4, color));
    void down(double x) => page.front.add(LineOp(x, y, 0, height, .4, color));
    down(left);
    down(right);
    for (final (i, c) in columns.indexed) {
      final end = i + 1 < columns.length ? at[columns[i + 1]]! : right;
      // No line through cells that are one.
      if (i > 0 && !_joined(r, columns[i - 1], c)) down(at[c]!);
      if (!_covered.contains((r, c)) || !_joinedAbove(r, c)) {
        across(at[c]!, end, y);
      }
      if (!_joinedAbove(r + 1, c)) across(at[c]!, end, y + height);
    }
  }

  /// Which merged cell a place belongs to.
  late final _owner = <(int, int), (int, int)>{
    for (final MapEntry(key: (r, c), value: (down, across)) in t.merges.entries)
      for (var i = r; i < r + math.min(down, 2000); i++)
        for (var k = c; k < c + math.min(across, 200); k++) (i, k): (r, c),
  };

  bool _joined(int r, int a, int b) =>
      _owner[(r, a)] != null && _owner[(r, a)] == _owner[(r, b)];
  bool _joinedAbove(int r, int c) =>
      _owner[(r, c)] != null && _owner[(r - 1, c)] == _owner[(r, c)];
}
