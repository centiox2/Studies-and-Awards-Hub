import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../converter_problem.dart';
import '../word/xml.dart';
import '../word/zip_parts.dart';
import 'number_format.dart';

enum CellSide { auto, left, centre, right }

/// How a cell looks.
class CellLook {
  const CellLook({
    this.bold = false,
    this.italic = false,
    this.size = 11,
    this.color = 0,
    this.fill,
    this.side = CellSide.auto,
    this.format = 'General',
  });

  final bool bold;
  final bool italic;
  final double size;
  final int color;
  final int? fill;
  final CellSide side;
  final String format;
}

class SheetCell {
  const SheetCell(this.text, this.look, {this.number = false});
  final String text;
  final CellLook look;

  /// Goes to the right, and is never cut in two.
  final bool number;
}

/// One table of a file.
class SheetTable {
  SheetTable(this.name);
  final String name;

  /// Row, then column (from 0). Hidden ones are left out already.
  final rows = <int, Map<int, SheetCell>>{};

  /// Nothing written in it, colours at most.
  bool get blank =>
      rows.values.every((r) => r.values.every((c) => c.text.trim().isEmpty));

  /// Widths the file gives, in letters.
  final widths = <int, double>{};
  double usualWidth = 8.43;

  /// Top left cell to how many rows and columns it covers.
  final merges = <(int, int), (int, int)>{};

  /// Rows at the top that go on every page.
  int heads = 0;
  bool? landscape;
  bool hidRows = false;
  bool hidColumns = false;
}

const _mostCells = 400000;

const _tooMany = ConverterProblem(
  'This sheet has too many cells to put on paper here. Copy the part you '
  'need to a new file.',
);

/// The tables in an Excel file; [skipped] are hidden sheets.
({List<SheetTable> tables, List<String> skipped}) readSheets(Uint8List bytes) =>
    _Reader(ZipParts(bytes)).read();

class _Reader {
  _Reader(this.zip);
  final ZipParts zip;

  List<String> _strings = const [];
  List<CellLook> _looks = const [];
  bool _from1904 = false;
  int _cells = 0;

  Xml? _part(String name) {
    final b = zip[name];
    if (b == null) return null;
    final x = parseXml(b);
    zip.forget(name);
    return x;
  }

  ({List<SheetTable> tables, List<String> skipped}) read() {
    final book = _part('xl/workbook.xml');
    if (book == null) {
      throw const ConverterProblem(
        'This Excel file is damaged and can’t be read.',
      );
    }
    _from1904 = _yes(book.child('x:workbookPr')?['date1904']);
    final links = <String, String>{
      for (final r
          in _part('xl/_rels/workbook.xml.rels')?.all('rel:Relationship') ??
              const <Xml>[])
        if (r['Id'] != null && r['Target'] != null)
          r['Id']!: r['Target']!.startsWith('/')
              ? r['Target']!.substring(1)
              : 'xl/${r['Target']!}',
    };
    _looks = _styles();
    _strings = [
      for (final s
          in _part('xl/sharedStrings.xml')?.all('x:si') ?? const <Xml>[])
        _text(s),
    ];
    final tables = <SheetTable>[], skipped = <String>[];
    final sheets =
        book.child('x:sheets')?.all('x:sheet').toList() ?? const <Xml>[];
    for (final (i, s) in sheets.indexed) {
      final name = s['name'] ?? 'Sheet ${i + 1}';
      if (s['state'] == 'hidden' || s['state'] == 'veryHidden') {
        skipped.add(name);
        continue;
      }
      final x = _part(links[s['r:id']] ?? '');
      if (x == null || x.name != 'x:worksheet') continue; // A chart.
      final t = _table(name, x);
      for (final d
          in book.child('x:definedNames')?.all('x:definedName') ??
              const <Xml>[]) {
        if (d['name'] == '_xlnm.Print_Titles' && d['localSheetId'] == '$i') {
          final m = RegExp(r'\$(\d+):\$(\d+)').firstMatch(d.text);
          if (m != null && int.parse(m[2]!) <= 8) t.heads = int.parse(m[2]!);
        }
      }
      if (t.rows.isNotEmpty) tables.add(t);
    }
    return (tables: tables, skipped: skipped);
  }

  static bool _yes(String? v) => v == '1' || v == 'true';

  /// The words of a cell, without how they're said (Japanese).
  static String _text(Xml s) {
    final b = StringBuffer();
    for (final c in s.children) {
      if (c.name == 'x:t') b.write(c.text);
      if (c.name == 'x:r') b.write(c.child('x:t')?.text ?? '');
    }
    return '$b'.replaceAll('_x000D_', '');
  }

  // ---- How cells look ----

  static const _theme = [
    0xffffff, 0x000000, 0xe7e6e6, 0x44546a, 0x4472c4, 0xed7d31, //
    0xa5a5a5, 0xffc000, 0x5b9bd5, 0x70ad47, 0x0563c1, 0x954f72,
  ];

  static const _indexed = [
    0x000000, 0xffffff, 0xff0000, 0x00ff00, 0x0000ff, 0xffff00, 0xff00ff, //
    0x00ffff, 0x000000, 0xffffff, 0xff0000, 0x00ff00, 0x0000ff, 0xffff00,
    0xff00ff, 0x00ffff, 0x800000, 0x008000, 0x000080, 0x808000, 0x800080,
    0x008080, 0xc0c0c0, 0x808080, 0x9999ff, 0x993366, 0xffffcc, 0xccffff,
    0x660066, 0xff8080, 0x0066cc, 0xccccff, 0x000080, 0xff00ff, 0xffff00,
    0x00ffff, 0x800080, 0x800000, 0x008080, 0x0000ff, 0x00ccff, 0xccffff,
    0xccffcc, 0xffff99, 0x99ccff, 0xff99cc, 0xcc99ff, 0xffcc99, 0x3366ff,
    0x33cccc, 0x99cc00, 0xffcc00, 0xff9900, 0xff6600, 0x666699, 0x969696,
    0x003366, 0x339966, 0x003300, 0x333300, 0x993300, 0x993366, 0x333399,
    0x333333,
  ];

  List<int> _themeColors() {
    final x = _part('xl/theme/theme1.xml')?.find('a:clrScheme');
    if (x == null) return _theme;
    final out = [
      for (final c in x.children)
        int.tryParse(
          c.child('a:srgbClr')?['val'] ?? c.child('a:sysClr')?['lastClr'] ?? '',
          radix: 16,
        ),
    ];
    if (out.length < 12 || out.contains(null)) return _theme;
    final all = out.cast<int>();
    // The file has dark before light; the numbers mean light before dark.
    return [all[1], all[0], all[3], all[2], ...all.skip(4)];
  }

  List<CellLook> _styles() {
    final colors = _themeColors();
    final x = _part('xl/styles.xml');
    if (x == null) return const [CellLook()];
    int? color(Xml? c) {
      if (c == null || _yes(c['auto'])) return null;
      int? v;
      if (c['rgb'] case final rgb?) {
        final n = int.tryParse(rgb, radix: 16);
        if (n != null) v = n & 0xffffff;
      } else if (int.tryParse(c['theme'] ?? '') case final t?) {
        if (t >= 0 && t < colors.length) v = colors[t];
      } else if (int.tryParse(c['indexed'] ?? '') case final i?) {
        if (i >= 0 && i < _indexed.length) v = _indexed[i];
      }
      final tint = double.tryParse(c['tint'] ?? '') ?? 0;
      if (v == null || tint == 0) return v;
      int shade(int at) {
        final p = v! >> at & 255;
        final n = tint < 0 ? p * (1 + tint) : p + (255 - p) * tint;
        return n.round().clamp(0, 255) << at;
      }

      return shade(16) | shade(8) | shade(0);
    }

    final formats = {
      for (final f in x.child('x:numFmts')?.all('x:numFmt') ?? const <Xml>[])
        int.tryParse(f['numFmtId'] ?? ''): f['formatCode'] ?? 'General',
    };
    final fonts = [...?x.child('x:fonts')?.all('x:font')];
    final fills = [...?x.child('x:fills')?.all('x:fill')];
    bool on(Xml? v) => v != null && v['val'] != '0' && v['val'] != 'false';
    return [
      for (final f in x.child('x:cellXfs')?.all('x:xf') ?? const <Xml>[])
        () {
          final font = fonts.elementAtOrNull(
            int.tryParse(f['fontId'] ?? '') ?? 0,
          );
          final fill = fills
              .elementAtOrNull(int.tryParse(f['fillId'] ?? '') ?? 0)
              ?.child('x:patternFill');
          final id = int.tryParse(f['numFmtId'] ?? '') ?? 0;
          final paint = fill == null || fill['patternType'] != 'solid'
              ? null
              : color(fill.child('x:fgColor'));
          return CellLook(
            bold: on(font?.child('x:b')),
            italic: on(font?.child('x:i')),
            size: (double.tryParse(font?.child('x:sz')?['val'] ?? '') ?? 11)
                .clamp(5, 40),
            color: color(font?.child('x:color')) ?? 0,
            fill: paint == 0xffffff ? null : paint,
            side: switch (f.child('x:alignment')?['horizontal']) {
              'left' => CellSide.left,
              'center' || 'centerContinuous' => CellSide.centre,
              'right' => CellSide.right,
              _ => CellSide.auto,
            },
            format: formats[id] ?? builtInFormat(id),
          );
        }(),
    ];
  }

  // ---- A sheet ----

  static (int, int)? _place(String? ref) {
    final m = RegExp(r'^\$?([A-Z]{1,3})\$?(\d{1,7})$').firstMatch(ref ?? '');
    if (m == null) return null;
    var c = 0;
    for (final u in m[1]!.codeUnits) {
      c = c * 26 + u - 64;
    }
    return (int.parse(m[2]!) - 1, c - 1);
  }

  SheetTable _table(String name, Xml x) {
    final t = SheetTable(name);
    t.usualWidth =
        double.tryParse(x.child('x:sheetFormatPr')?['defaultColWidth'] ?? '') ??
        8.43;
    final gone = <int>{};
    for (final c in x.child('x:cols')?.all('x:col') ?? const <Xml>[]) {
      final a = (int.tryParse(c['min'] ?? '') ?? 1) - 1;
      final b = (int.tryParse(c['max'] ?? '') ?? 1) - 1;
      final w = double.tryParse(c['width'] ?? '');
      for (var i = a; i <= math.min(b, a + 2000); i++) {
        if (_yes(c['hidden']) || w == 0) {
          gone.add(i);
        } else if (w != null) {
          t.widths[i] = w;
        }
      }
    }
    var row = -1;
    for (final r in x.child('x:sheetData')?.all('x:row') ?? const <Xml>[]) {
      row = (int.tryParse(r['r'] ?? '') ?? row + 2) - 1;
      final cells = <int, SheetCell>{};
      var column = -1;
      for (final c in r.all('x:c')) {
        column = _place(c['r'])?.$2 ?? column + 1;
        final cell = _cell(c);
        if (cell == null) continue;
        if (gone.contains(column)) {
          t.hidColumns = t.hidColumns || cell.text.isNotEmpty;
          continue;
        }
        if (++_cells > _mostCells) throw _tooMany;
        cells[column] = cell;
      }
      if (_yes(r['hidden'])) {
        t.hidRows = t.hidRows || cells.values.any((c) => c.text.isNotEmpty);
        continue;
      }
      if (cells.isNotEmpty) t.rows[row] = cells;
    }
    for (final m
        in x.child('x:mergeCells')?.all('x:mergeCell') ?? const <Xml>[]) {
      final ends = (m['ref'] ?? '').split(':');
      if (ends.length != 2) continue;
      final a = _place(ends[0]), b = _place(ends[1]);
      if (a == null || b == null || b.$1 < a.$1 || b.$2 < a.$2) continue;
      t.merges[a] = (b.$1 - a.$1 + 1, b.$2 - a.$2 + 1);
    }
    // Coloured but empty cells below and beside the table aren't part of it.
    while (t.rows.isNotEmpty &&
        t.rows[t.rows.keys.last]!.values.every((c) => c.text.isEmpty)) {
      t.rows.remove(t.rows.keys.last);
    }
    final pane = x.child('x:sheetViews')?.find('x:pane');
    final frozen = double.tryParse(pane?['ySplit'] ?? '');
    if (pane?['state'] == 'frozen' && frozen != null && frozen <= 6) {
      t.heads = frozen.round();
    }
    t.landscape = switch (x.child('x:pageSetup')?['orientation']) {
      'landscape' => true,
      'portrait' => false,
      _ => null,
    };
    return t;
  }

  SheetCell? _cell(Xml c) {
    final look =
        _looks.elementAtOrNull(int.tryParse(c['s'] ?? '') ?? 0) ??
        const CellLook();
    final v = c.child('x:v')?.text;
    String text;
    var number = false;
    switch (c['t']) {
      case 's':
        text = _strings.elementAtOrNull(int.tryParse(v ?? '') ?? -1) ?? '';
      case 'inlineStr':
        final s = c.child('x:is');
        text = s == null ? '' : _text(s);
      case 'str' || 'e' || 'd':
        text = v ?? '';
      case 'b':
        text = v == '1' ? 'TRUE' : 'FALSE';
      default:
        final n = double.tryParse(v ?? '');
        text = n == null
            ? v ?? ''
            : formatNumber(n, look.format, from1904: _from1904);
        number = n != null;
    }
    text = text.trimRight();
    return text.isEmpty && look.fill == null
        ? null
        : SheetCell(text, look, number: number);
  }
}

/// A .csv or .tsv as a table.
SheetTable readCsv(Uint8List bytes, String name) {
  var text = _decode(bytes).replaceAll('\x00', '');
  // Excel's own way of saying what's between the columns.
  final said = RegExp(r'^sep=(.)\r?\n').firstMatch(text);
  if (said != null) text = text.substring(said.end);
  final between = said?[1] ?? _between(text);
  final t = SheetTable(name);
  final number = RegExp(r'^[-+(]?[$€£]?\s?\d[\d,. ]*%?\)?$|^[-+]?\d*[.,]\d+$');
  var row = 0, cells = 0, i = 0;
  var line = <String>[];
  var now = StringBuffer();
  void endCell() {
    line.add('$now');
    now = StringBuffer();
  }

  void endLine() {
    endCell();
    final made = <int, SheetCell>{};
    for (final (n, raw) in line.indexed) {
      final v = raw.trim();
      if (v.isEmpty) continue;
      if (++cells > _mostCells) throw _tooMany;
      made[n] = SheetCell(
        v,
        CellLook(bold: row == 0),
        number: number.hasMatch(v),
      );
    }
    if (made.isNotEmpty) t.rows[row] = made;
    row++;
    line = [];
  }

  while (i < text.length) {
    final c = text[i];
    if (c == '"' && now.isEmpty) {
      i++;
      while (i < text.length) {
        if (text[i] == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            now.write('"');
            i += 2;
            continue;
          }
          i++;
          break;
        }
        now.write(text[i++]);
      }
      continue;
    }
    if (c == between) {
      endCell();
    } else if (c == '\n') {
      endLine();
    } else if (c != '\r') {
      now.write(c);
    }
    i++;
  }
  if (now.isNotEmpty || line.isNotEmpty) endLine();
  t.heads = 1;
  return t;
}

String _decode(Uint8List b) {
  if (b.length >= 2 && (b[0] == 0xff && b[1] == 0xfe)) {
    return String.fromCharCodes([
      for (var i = 2; i + 1 < b.length; i += 2) b[i] | b[i + 1] << 8,
    ]);
  }
  final start = b.length >= 3 && b[0] == 0xef && b[1] == 0xbb ? 3 : 0;
  final body = Uint8List.sublistView(b, start);
  try {
    return utf8.decode(body);
  } on FormatException {
    // Saved by an older Excel.
    const high = {
      0x80: 0x20ac, 0x82: 0x201a, 0x84: 0x201e, 0x85: 0x2026, 0x8a: 0x160, //
      0x8c: 0x152, 0x8e: 0x17d, 0x91: 0x2018, 0x92: 0x2019, 0x93: 0x201c,
      0x94: 0x201d, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x99: 0x2122,
      0x9a: 0x161, 0x9c: 0x153, 0x9e: 0x17e, 0x9f: 0x178,
    };
    return String.fromCharCodes([for (final c in body) high[c] ?? c]);
  }
}

/// What's between the columns: whatever splits the first lines most evenly.
String _between(String text) {
  final lines = const LineSplitter()
      .convert(text.length > 20000 ? text.substring(0, 20000) : text)
      .where((l) => l.trim().isNotEmpty)
      .take(10)
      .map((l) => l.replaceAll(RegExp('"[^"]*"'), ''))
      .toList();
  var best = ',', most = 0;
  for (final c in const [',', ';', '\t', '|']) {
    final counts = [for (final l in lines) c.allMatches(l).length];
    if (counts.isEmpty) break;
    final least = counts.reduce(math.min);
    if (least > most) {
      most = least;
      best = c;
    }
  }
  return best;
}
