import 'dart:math' as math;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show ByteData, rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../design/airtable_tags.dart';
import 'app_info.dart';
import 'grid_tables.dart';
import 'grid_view_config.dart';
import 'receipts/receipt_pdf.dart' show printableOnReceipt;

/// A table's view, or one record of it, as a PDF to print or keep. What
/// goes on it is written out here first ([GridPrintJob]), so the pages can
/// be made away from the screen.

/// The paper it goes on.
enum GridPrintPaper {
  a4('A4', PdfPageFormat.a4),
  a3('A3', PdfPageFormat.a3),
  a5('A5', PdfPageFormat.a5),
  letter('Letter', PdfPageFormat.letter),
  legal('Legal', PdfPageFormat.legal);

  const GridPrintPaper(this.label, this.format);
  final String label;
  final PdfPageFormat format;
}

/// An option in a cell: its words and pale colour.
typedef GridPrintTag = ({String name, int colour});

/// A cell: options, or else words.
typedef GridPrintCell = ({String text, List<GridPrintTag> tags});

/// A column: [width] as on the screen.
typedef GridPrintColumn = ({String name, double width, bool right});

/// A record's cells, or ([cells] null) the heading of a group.
class GridPrintRow {
  const GridPrintRow(this.cells, {this.colour})
    : heading = null,
      count = 0,
      tag = null;
  const GridPrintRow.group(this.heading, this.count, {this.tag})
    : cells = null,
      colour = null;

  final List<GridPrintCell>? cells;

  /// Down its left side.
  final int? colour;
  final String? heading;
  final int count;
  final GridPrintTag? tag;
}

/// The most records printed at once: more would take minutes, and a small
/// forest.
const gridPrintMost = 3000;

/// Everything on the pages, in words.
class GridPrintJob {
  const GridPrintJob({
    required this.table,
    required this.view,
    required this.about,
    required this.by,
    required this.at,
    required this.columns,
    required this.rows,
    required this.records,
    this.record = false,
    this.lines = 2,
  });

  final String table;

  /// The view's name, or the record's.
  final String view;

  /// What it was narrowed to, a line each.
  final List<String> about;

  /// Who printed it, and when.
  final String by;
  final DateTime at;
  final List<GridPrintColumn> columns;
  final List<GridPrintRow> rows;

  /// How many records the view has (more than [rows] when too many).
  final int records;

  /// One record: its fields under each other.
  final bool record;

  /// Lines of a cell, when it isn't printed whole.
  final int lines;

  /// Whether some of it is in letters the pages can't show.
  bool get unprintable =>
      !printableOnReceipt('$table$view${about.join()}$by') ||
      columns.any((c) => !printableOnReceipt(c.name)) ||
      rows.any(
        (r) =>
            !printableOnReceipt(r.heading ?? '') ||
            (r.cells?.any(
                  (c) =>
                      !printableOnReceipt(c.text.replaceAll('\t', ' ')) ||
                      c.tags.any((t) => !printableOnReceipt(t.name)),
                ) ??
                false),
      );

  String get fileName {
    final name = '$table $view'
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final day = DateFormat('yyyy-MM-dd').format(at);
    return '${name.isEmpty ? 'Table' : name.substring(0, math.min(80, name.length))}_$day.pdf';
  }
}

/// The pale colour of an option, whatever shade it has on screen.
GridPrintTag gridPrintTag(GridChoice c) => (
  name: c.name.trim(),
  colour: AirtableTags.exact(
    c.color.replaceFirst(RegExp(r'(Light1|Bright|Dark1)$'), 'Light2'),
  ).$1.toARGB32(),
);

GridPrintCell _cell(GridField f, Object? v, GridWords words) => f.type.isChoice
    ? (
        text: '',
        tags: [for (final c in GridWords.choicesOf(f, v)) gridPrintTag(c)],
      )
    : (text: words.text(f, v).trim(), tags: const []);

/// The records of a view, in its columns and groups.
GridPrintJob gridPrintView({
  required String table,
  required String view,
  required List<String> about,
  required String by,
  required DateTime at,
  required List<GridField> columns,
  required Map<int, double> widths,
  required List<GridRow> rows,
  List<({String label, GridChoice? choice, List<GridRow> rows})>? groups,
  required GridWords words,
  int? Function(GridRow)? colour,
  int lines = 2,
}) {
  var left = gridPrintMost;
  GridPrintRow row(GridRow r) => GridPrintRow([
    for (final f in columns) _cell(f, r[f], words),
  ], colour: colour?.call(r));
  final out = <GridPrintRow>[];
  if (groups == null) {
    out.addAll(rows.take(left).map(row));
  } else {
    for (final g in groups) {
      if (left <= 0) break;
      out
        ..add(
          GridPrintRow.group(
            g.label,
            g.rows.length,
            tag: g.choice == null ? null : gridPrintTag(g.choice!),
          ),
        )
        ..addAll(g.rows.take(left).map(row));
      left -= g.rows.length;
    }
  }
  return GridPrintJob(
    table: table,
    view: view,
    about: about,
    by: by,
    at: at,
    columns: [
      for (final f in columns)
        (name: f.name, width: widths[f.id] ?? 160, right: f.type.isNumber),
    ],
    rows: out,
    records: groups == null
        ? rows.length
        : groups.fold(0, (n, g) => n + g.rows.length),
    lines: math.max(2, lines),
  );
}

/// One record: every field, or ([empty] false) the filled ones.
GridPrintJob gridPrintRecord({
  required String table,
  required GridData data,
  required GridRow row,
  required GridWords words,
  required String by,
  required DateTime at,
  bool empty = false,
}) {
  final fields = [
    for (final f in data.fields)
      if (f != data.nameField && (empty || row[f] != null)) f,
  ];
  return GridPrintJob(
    table: table,
    view: words.name(data, row),
    about: const [],
    by: by,
    at: at,
    columns: [for (final f in fields) (name: f.name, width: 0, right: false)],
    rows: [
      GridPrintRow([for (final f in fields) _cell(f, row[f], words)]),
    ],
    records: 1,
    record: true,
  );
}

/// How the pages are laid out.
class GridPrintLayout {
  const GridPrintLayout({
    this.paper = GridPrintPaper.a4,
    this.landscape = true,
    this.fit = true,
    this.whole = false,
  });

  final GridPrintPaper paper;
  final bool landscape;

  /// Every column on one page across; otherwise they go on to more pages.
  final bool fit;

  /// Long cells in full.
  final bool whole;

  PdfPageFormat get format =>
      landscape ? paper.format.landscape : paper.format.portrait;

  GridPrintLayout copyWith({
    GridPrintPaper? paper,
    bool? landscape,
    bool? fit,
    bool? whole,
  }) => GridPrintLayout(
    paper: paper ?? this.paper,
    landscape: landscape ?? this.landscape,
    fit: fit ?? this.fit,
    whole: whole ?? this.whole,
  );
}

/// The letters the pages are set in.
class GridPrintFonts {
  const GridPrintFonts(this.regular, this.bold);
  final ByteData regular, bold;

  static Future<GridPrintFonts> load() async => GridPrintFonts(
    await rootBundle.load('assets/fonts/Inter-400.ttf'),
    await rootBundle.load('assets/fonts/Inter-700.ttf'),
  );
}

/// A PDF, and how many pages it has.
typedef GridPrinted = ({List<int> bytes, int pages});

/// [job]'s pages, made without holding up the screen.
Future<GridPrinted> gridPrintPdf(
  GridPrintJob job,
  GridPrintLayout layout,
  GridPrintFonts fonts,
) => compute(gridPrintPages, (job, layout, fonts));

const _navy = PdfColor.fromInt(0xFF001A45);
const _gold = PdfColor.fromInt(0xFFFBBA00);
const _ink = PdfColor.fromInt(0xFF1D1F25);
const _grey = PdfColor.fromInt(0xFF5F6670);
const _line = PdfColor.fromInt(0xFFD5D9DE);
const _shade = PdfColor.fromInt(0xFFF3F5F8);

const _margin = 28.0;

/// A point on paper for each on screen, at the usual letter size.
const _toPaper = .6;
const _size = 8.0, _smallest = 5.5;

/// The columns of [columns] on each page across: which, and how wide; and
/// the letter size. The first column (the name) is on every one.
({List<List<(int, double)>> pages, double size}) gridPrintColumns(
  List<GridPrintColumn> columns,
  double room, {
  required bool fit,
}) {
  final wide = [for (final c in columns) c.width * _toPaper];
  final all = wide.fold(0.0, (a, b) => a + b);
  if (all <= 0) return (pages: const [], size: _size);
  if (fit || all <= room) {
    // Few columns take the room there is, within reason.
    final by = math.min(room / all, 1.6);
    return (
      pages: [
        [for (final (i, w) in wide.indexed) (i, w * by)],
      ],
      size: (_size * by).clamp(_smallest, _size),
    );
  }
  final name = math.min(wide.first, room * .4);
  final pages = <List<(int, double)>>[];
  var left = 0.0;
  for (var i = 1; i < wide.length; i++) {
    final w = math.min(wide[i], room - name);
    if (pages.isEmpty || w > left + .01) {
      pages.add([(0, name)]);
      left = room - name;
    }
    pages.last.add((i, w));
    left -= w;
  }
  return (
    pages: pages.isEmpty
        ? [
            [(0, math.min(wide.first, room))],
          ]
        : pages,
    size: _size,
  );
}

/// The options that fit on [lines] lines of [width], and how many don't.
(List<GridPrintTag>, int) _fitting(
  List<GridPrintTag> tags,
  double width,
  double size,
  int lines,
) {
  var line = 1, x = 0.0;
  for (final (i, t) in tags.indexed) {
    final w = math.min(width, t.name.length * size * .56 + size * 1.4);
    if (x > 0 && x + w > width) {
      line++;
      x = 0;
    }
    if (line > lines && i > 0) return (tags.sublist(0, i), tags.length - i);
    x += w;
  }
  return (tags, 0);
}

pw.Widget _tag(GridPrintTag t, double size) => pw.Container(
  padding: pw.EdgeInsets.symmetric(horizontal: size * .55, vertical: size * .1),
  decoration: pw.BoxDecoration(
    color: PdfColor.fromInt(t.colour),
    borderRadius: pw.BorderRadius.circular(size * .75),
  ),
  child: pw.Text(
    t.name,
    maxLines: 1,
    style: pw.TextStyle(fontSize: size, color: _ink),
  ),
);

pw.Widget _tags(
  List<GridPrintTag> tags,
  double size, {
  required double width,
  required int lines,
}) {
  final (shown, more) = _fitting(tags, width, size, lines);
  return pw.Wrap(
    spacing: size * .35,
    runSpacing: size * .3,
    children: [
      for (final t in shown) _tag(t, size),
      if (more > 0)
        pw.Text(
          '+$more',
          style: pw.TextStyle(fontSize: size, color: _grey),
        ),
    ],
  );
}

/// Makes the pages (away from the screen: see [gridPrintPdf]).
Future<GridPrinted> gridPrintPages(
  (GridPrintJob, GridPrintLayout, GridPrintFonts) args,
) async {
  final (job, layout, fonts) = args;
  final doc = pw.Document(
    title: '${job.table} · ${job.view}',
    creator: 'S&A Hub ${AppInfo.version}',
    theme: pw.ThemeData.withFont(
      base: pw.Font.ttf(fonts.regular),
      bold: pw.Font.ttf(fonts.bold),
    ),
  );
  final format = layout.format;
  final room = format.width - _margin * 2;
  if (job.record) {
    _record(doc, job, format, room);
  } else {
    final (:pages, :size) = gridPrintColumns(
      job.columns,
      // The colour down the side.
      room - 4,
      fit: layout.fit,
    );
    for (final (i, columns) in pages.indexed) {
      _table(
        doc,
        job,
        layout,
        columns,
        size,
        part: pages.length == 1 ? null : 'Fields ${i + 1} of ${pages.length}',
      );
    }
  }
  final bytes = await doc.save();
  return (bytes: bytes, pages: doc.document.pdfPageList.pages.length);
}

pw.Widget _header(GridPrintJob job, {String? part, bool first = true}) {
  final small = const pw.TextStyle(fontSize: 7.5, color: _grey);
  final n = NumberFormat.decimalPattern('en');
  final printed = job.rows.where((r) => r.cells != null).length;
  return pw.Container(
    padding: const pw.EdgeInsets.only(bottom: 6),
    margin: const pw.EdgeInsets.only(bottom: 6),
    decoration: const pw.BoxDecoration(
      border: pw.Border(bottom: pw.BorderSide(color: _gold, width: 1.5)),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Expanded(
              child: pw.Text(
                job.record ? job.view : job.table,
                maxLines: first ? 3 : 1,
                style: pw.TextStyle(
                  fontSize: first ? 14 : 10,
                  fontWeight: pw.FontWeight.bold,
                  color: _navy,
                ),
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Text(
              job.record
                  ? job.table
                  : [
                      job.view,
                      '${n.format(job.records)} '
                          '${job.records == 1 ? 'record' : 'records'}',
                      ?part,
                    ].join('  ·  '),
              style: small,
            ),
          ],
        ),
        if (first) ...[
          for (final line in job.about.take(8))
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 2),
              child: pw.Text(line, maxLines: 2, style: small),
            ),
          if (!job.record && printed < job.records)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 2),
              child: pw.Text(
                'Only the first ${n.format(printed)} are printed.',
                style: small.copyWith(fontWeight: pw.FontWeight.bold),
              ),
            ),
        ],
      ],
    ),
  );
}

pw.Widget _footer(GridPrintJob job, pw.Context c) {
  const small = pw.TextStyle(fontSize: 7, color: _grey);
  final when = DateFormat('d MMM y, HH:mm').format(job.at);
  return pw.Container(
    padding: const pw.EdgeInsets.only(top: 6),
    child: pw.Row(
      children: [
        pw.Expanded(
          child: pw.Text(
            job.by.isEmpty ? 'Printed $when' : 'Printed by ${job.by}, $when',
            maxLines: 1,
            style: small,
          ),
        ),
        pw.Text('Page ${c.pageNumber} of ${c.pagesCount}', style: small),
      ],
    ),
  );
}

/// [text], ending in words that say so when it needs more than [lines] of
/// about [across] letters: a cell can't be longer than its page.
String gridPrintWhole(String text, int lines, double across) {
  const more = '… (more in the app)';
  final wide = math.max(4, across.floor());
  var left = lines, at = 0;
  for (final line in text.split('\n')) {
    final need = math.max(1, (line.length / wide).ceil());
    if (need > left) {
      final last = at + math.max(0, left) * wide - more.length;
      return '${text.substring(0, last.clamp(0, text.length)).trimRight()}'
          '$more';
    }
    left -= need;
    at += line.length + 1;
  }
  return text;
}

void _table(
  pw.Document doc,
  GridPrintJob job,
  GridPrintLayout layout,
  List<(int, double)> columns,
  double size, {
  String? part,
}) {
  final pad = pw.EdgeInsets.symmetric(
    horizontal: size * .4,
    vertical: size * .35,
  );
  // Numbers end well before the next column.
  final padRight = pad.copyWith(right: size * 1.4);
  final side = size * .8;
  // Even whole, a cell isn't longer than a page: it couldn't be placed.
  final lines = layout.whole
      ? (layout.format.height * .4 ~/ (size * 1.3))
      : job.lines;
  final words = pw.TextStyle(fontSize: size, color: _ink, lineSpacing: .5);
  final strong = words.copyWith(fontWeight: pw.FontWeight.bold);
  final across = columns.fold(4.0, (a, c) => a + c.$2);

  pw.Widget headings() => pw.Container(
    width: across,
    color: _shade,
    padding: const pw.EdgeInsets.only(left: 4),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        for (final (i, w) in columns)
          pw.Container(
            width: w,
            padding: job.columns[i].right ? padRight : pad,
            child: pw.Text(
              job.columns[i].name,
              maxLines: 2,
              textAlign: job.columns[i].right ? pw.TextAlign.right : null,
              style: strong.copyWith(color: _navy),
            ),
          ),
      ],
    ),
  );

  pw.Widget cell(int i, double w, GridPrintCell c) => pw.Container(
    width: w,
    padding: job.columns[i].right ? padRight : pad,
    child: c.tags.isNotEmpty
        ? _tags(c.tags, size, width: w - side, lines: lines)
        : c.text.isEmpty
        ? null
        : pw.Text(
            layout.whole
                ? gridPrintWhole(c.text, lines, (w - side) / (size * .55))
                : GridWords.oneLine(c.text),
            maxLines: lines,
            textAlign: job.columns[i].right ? pw.TextAlign.right : null,
            style: i == 0 ? strong : words,
          ),
  );

  pw.Widget row(GridPrintRow r) {
    final cells = r.cells;
    if (cells == null) {
      return pw.Container(
        width: across,
        padding: pw.EdgeInsets.fromLTRB(size * .4, size, size * .4, size * .4),
        decoration: const pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: _line, width: .8)),
        ),
        child: pw.Row(
          children: [
            r.tag != null
                ? _tag(r.tag!, size)
                : pw.Text(r.heading!, style: strong),
            pw.SizedBox(width: size * .6),
            pw.Text('${r.count}', style: words.copyWith(color: _grey)),
          ],
        ),
      );
    }
    return pw.Container(
      width: across,
      decoration: pw.BoxDecoration(
        border: pw.Border(
          bottom: const pw.BorderSide(color: _line, width: .5),
          left: r.colour == null
              ? pw.BorderSide.none
              : pw.BorderSide(color: PdfColor.fromInt(r.colour!), width: 3),
        ),
      ),
      padding: const pw.EdgeInsets.only(left: 4),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [for (final (i, w) in columns) cell(i, w, cells[i])],
      ),
    );
  }

  final start = doc.document.pdfPageList.pages.length;
  doc.addPage(
    pw.MultiPage(
      pageFormat: layout.format,
      margin: const pw.EdgeInsets.fromLTRB(_margin, 24, _margin, 20),
      maxPages: 4000,
      header: (c) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          _header(job, part: part, first: c.pageNumber == start + 1),
          headings(),
        ],
      ),
      footer: (c) => _footer(job, c),
      build: (_) => [
        for (final r in job.rows) ...[
          // Not the last thing on a page.
          if (r.cells == null) pw.NewPage(freeSpace: size * 7),
          row(r),
        ],
        if (job.rows.isEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 12),
            child: pw.Text('No records', style: words.copyWith(color: _grey)),
          ),
      ],
    ),
  );
}

void _record(
  pw.Document doc,
  GridPrintJob job,
  PdfPageFormat format,
  double room,
) {
  const words = pw.TextStyle(fontSize: 9.5, color: _ink, lineSpacing: 1.5);
  const label = pw.TextStyle(fontSize: 8.5, color: _grey);
  const line = pw.BoxDecoration(
    border: pw.Border(bottom: pw.BorderSide(color: _line, width: .5)),
  );
  final cells = job.rows.single.cells!;
  final body = <pw.Widget>[];
  for (final (i, c) in job.columns.indexed) {
    final cell = cells[i];
    if (cell.tags.isEmpty &&
        (cell.text.length > 300 || '\n'.allMatches(cell.text).length > 3)) {
      // Long: under its heading, and on to the next page where it must.
      body
        ..add(pw.NewPage(freeSpace: 60))
        ..add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 7, bottom: 3),
            child: pw.Text(c.name, style: label),
          ),
        );
      for (final part in cell.text.split('\n')) {
        body.add(
          part.trim().isEmpty
              ? pw.SizedBox(height: 6)
              : pw.Text(part, style: words, overflow: pw.TextOverflow.span),
        );
      }
      body.add(pw.Container(height: 7, decoration: line));
      continue;
    }
    body.add(
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(vertical: 6),
        decoration: line,
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(
              width: room * .3,
              child: pw.Text(c.name, style: label),
            ),
            pw.SizedBox(width: 10),
            pw.Expanded(
              child: cell.tags.isNotEmpty
                  ? _tags(
                      cell.tags,
                      9,
                      width: room * .65,
                      lines: format.height * .5 ~/ 16,
                    )
                  : pw.Text(cell.text.isEmpty ? '—' : cell.text, style: words),
            ),
          ],
        ),
      ),
    );
  }
  if (body.isEmpty) {
    body.add(pw.Text('Nothing filled in', style: label));
  }
  doc.addPage(
    pw.MultiPage(
      pageFormat: format,
      margin: const pw.EdgeInsets.fromLTRB(_margin, 28, _margin, 24),
      maxPages: 400,
      header: (c) => _header(job, first: c.pageNumber == 1),
      footer: (c) => _footer(job, c),
      build: (_) => body,
    ),
  );
}
