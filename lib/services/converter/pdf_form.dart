import 'dart:math' as math;
import 'dart:typed_data';

import 'convert_host.dart';
import 'converter_jobs.dart';
import 'converter_problem.dart';
import 'ink.dart';
import 'pdf_objects.dart';
import 'pdf_pages.dart';
import 'pdf_reader.dart';
import 'word/word_ops.dart';
import 'word/word_pdf.dart';
import 'word/zip_parts.dart';

enum FieldKind { text, tick, one, choice }

/// Where a field is on a page: parts of its width and height (0 to 1), from
/// the top left of the page as it's looked at.
class FieldBox {
  const FieldBox(
    this.page,
    this.left,
    this.top,
    this.width,
    this.height, {
    required this.number,
    this.on,
    this.drawn = true,
  });
  final int page;
  final double left;
  final double top;
  final double width;
  final double height;

  /// Its object in the file.
  final int number;

  /// What a tick here is called ("Yes").
  final String? on;

  /// The file has a picture of it ticked.
  final bool drawn;
}

/// A field of a form, to be filled in.
class FormField {
  const FormField({
    required this.id,
    required this.label,
    required this.kind,
    required this.boxes,
    this.value = '',
    this.choices = const [],
    this.lines = false,
    this.most,
    this.comb = false,
    this.free = false,
    this.fixed = false,
    this.size = 0,
    this.align = 0,
    this.color = 0,
  });

  /// Its object in the file.
  final int id;

  /// What it asks for, as far as the file says.
  final String label;
  final FieldKind kind;
  final List<FieldBox> boxes;

  /// What's in it already; for ticks, the one that's on.
  final String value;

  /// What can be chosen: what's kept, and what's shown.
  final List<(String kept, String shown)> choices;

  /// More than one line.
  final bool lines;

  /// Letters at most, each in a box of its own when [comb].
  final int? most;
  final bool comb;

  /// Something that isn't in [choices] may be typed.
  final bool free;

  /// Can't be changed.
  final bool fixed;

  /// Points; 0: as fits.
  final double size;

  /// 0 left, 1 middle, 2 right.
  final int align;
  final int color;
}

/// The fields in [pdf], in the order they're filled in: down each page.
List<FormField> readForm(PdfReader pdf) {
  final form = pdf.dictOf(pdf.catalog['AcroForm']);
  if (form == null) return const [];
  final made = <int, ({PdfDictMap all, String name, List<FieldBox> boxes})>{};
  for (final (n, page) in pdf.pages.indexed) {
    final annots = pdf.resolve(page.dict['Annots']);
    if (annots is! List) continue;
    for (final a in annots) {
      if (a is! PdfRef) continue;
      final own = pdf.dictOf(a);
      if (own == null || own['Subtype'] != const PdfName('Widget')) continue;
      final flags = pdf.resolve(own['F']);
      if (flags is int && flags & 0x22 != 0) continue; // Hidden.
      // What a box doesn't say comes from the field it's part of.
      final chain = <(int, PdfDictMap)>[(a.number, own)];
      var up = own['Parent'];
      while (up is PdfRef && chain.length < 32) {
        final d = pdf.dictOf(up);
        if (d == null || chain.any((c) => c.$1 == (up! as PdfRef).number)) {
          break;
        }
        chain.add((up.number, d));
        up = d['Parent'];
      }
      final names = [
        for (final (_, d) in chain.reversed)
          if (pdf.resolve(d['T']) case final PdfText t) t.text,
      ];
      // The nearest with a name is the field; what's in it are its boxes.
      final field = chain.where((c) => c.$2['T'] != null).firstOrNull;
      if (field == null) continue;
      final all = <String, Object?>{
        for (final k in const ['DA', 'Q']) k: ?form[k],
        for (final (_, d) in chain.reversed) ...d,
      };
      final rect = pdf.rectangle(own['Rect']);
      if (rect == null) continue;
      final (l, t, w, h) = _seen(page, rect);
      String? on;
      var drawn = true;
      final looks = pdf.dictOf(pdf.dictOf(own['AP'])?['N']);
      if (pdf.resolve(all['FT']) == const PdfName('Btn')) {
        on = looks?.keys.where((k) => k != 'Off').firstOrNull;
        drawn = on != null;
      }
      final into = made
          .putIfAbsent(
            field.$1,
            () => (all: all, name: names.join('.'), boxes: []),
          )
          .boxes;
      if (!drawn) on = 'On${into.length}';
      into.add(
        FieldBox(
          n,
          l / page.width,
          t / page.height,
          w / page.width,
          h / page.height,
          number: a.number,
          on: on,
          drawn: drawn,
        ),
      );
    }
  }
  final out = <FormField>[];
  for (final MapEntry(key: id, value: (:all, :name, :boxes)) in made.entries) {
    final f = pdf.resolve(all['Ff']);
    final flags = f is int ? f : 0;
    bool flag(int bit) => flags & (1 << (bit - 1)) != 0;
    final type = pdf.resolve(all['FT']);
    final kind = switch (type) {
      PdfName(value: 'Tx') => FieldKind.text,
      PdfName(value: 'Ch') => FieldKind.choice,
      PdfName(value: 'Btn') when flag(17) => null, // A button to press.
      PdfName(value: 'Btn') when flag(16) => FieldKind.one,
      PdfName(value: 'Btn') => FieldKind.tick,
      _ => null, // A digital signature.
    };
    if (kind == null) continue;
    String said(Object? o) => switch (pdf.resolve(o)) {
      final PdfText t => t.text,
      PdfName(:final value) => value,
      final PdfStreamObject s => PdfText(pdf.unpack(s) ?? Uint8List(0)).text,
      _ => '',
    };
    var value = '';
    final v = pdf.resolve(all['V']);
    value = v is List && v.isNotEmpty ? said(v.first) : said(v);
    if (value == 'Off' && kind != FieldKind.text) value = '';
    final options = <(String, String)>[];
    if (pdf.resolve(all['Opt']) case final List<Object?> l
        when kind == FieldKind.choice) {
      for (final o in l) {
        final r = pdf.resolve(o);
        options.add(
          r is List && r.length > 1
              ? (said(r[0]), said(r[1]))
              : (said(r), said(r)),
        );
      }
    }
    final look = said(all['DA']);
    final font = RegExp(r'(-?[\d.]+)\s+Tf').firstMatch(look);
    final most = pdf.resolve(all['MaxLen']);
    final tip = said(all['TU']).trim();
    final q = pdf.resolve(all['Q']);
    out.add(
      FormField(
        id: id,
        label: tip.isNotEmpty ? tip : _readable(name),
        kind: kind,
        boxes: boxes,
        value: value,
        choices: options,
        lines: kind == FieldKind.text && flag(13),
        most: most is int && most > 0 ? most : null,
        comb: kind == FieldKind.text && flag(25) && !flag(13),
        free: flag(19),
        fixed: flag(1),
        size: (double.tryParse(font?[1] ?? '') ?? 0).abs(),
        align: q is int ? q.clamp(0, 2) : 0,
        color: _color(look),
      ),
    );
  }
  out.sort((a, b) {
    final x = a.boxes.first, y = b.boxes.first;
    if (x.page != y.page) return x.page.compareTo(y.page);
    // Beside each other: left to right.
    if ((x.top - y.top).abs() > .008) return x.top.compareTo(y.top);
    return x.left.compareTo(y.left);
  });
  return out;
}

/// "topmostSubform[0].Page1[0].Family_Name[0]" as "Family Name".
String _readable(String name) => name
    .split('.')
    .last
    .replaceAll(RegExp(r'\[\d+\]'), '')
    .replaceAll(RegExp('[_-]+'), ' ')
    .replaceAllMapped(RegExp('(?<=[a-z])(?=[A-Z])'), (_) => ' ')
    .trim();

/// A box on [p] as it's looked at: left, top, width, height in points.
(double, double, double, double) _seen(PdfPageInfo p, List<double> r) {
  final [l, b, right, t] = p.box;
  return switch (p.rotate) {
    90 => (r[1] - b, r[0] - l, r[3] - r[1], r[2] - r[0]),
    180 => (right - r[2], r[1] - b, r[2] - r[0], r[3] - r[1]),
    270 => (t - r[3], right - r[2], r[3] - r[1], r[2] - r[0]),
    _ => (r[0] - l, t - r[3], r[2] - r[0], r[3] - r[1]),
  };
}

int _color(String look) {
  final words = look.split(RegExp(r'\s+'));
  double n(int i) => i < 0 ? 0 : double.tryParse(words[i]) ?? 0;
  int one(double v) => (v.clamp(0, 1) * 255).round();
  final rg = words.lastIndexOf('rg');
  if (rg > 2) {
    return one(n(rg - 3)) << 16 | one(n(rg - 2)) << 8 | one(n(rg - 1));
  }
  final g = words.lastIndexOf('g');
  if (g > 0) return one(n(g - 1)) * 0x10101;
  return 0;
}

/// Forms with the answers in them.
class FillJob extends ConvertJob {
  const FillJob(this.files, this.answers, {this.open = false});

  final List<SourceFile> files;

  /// For each file, by [FormField.id]: the text, or the name of the tick
  /// that's on ('' for none). Fields not in it stay as they are.
  final List<Map<int, String>> answers;

  /// The fields stay, so it can be changed later. Otherwise the answers
  /// become part of the page.
  final bool open;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) async => [
    for (final (i, f) in files.indexed)
      await _one(
        PartHost(host, i / files.length, (i + 1) / files.length),
        f,
        answers[i],
      ),
  ];

  Future<ConvertedFile> _one(
    ConvertHost host,
    SourceFile file,
    Map<int, String> answers,
  ) async {
    final bytes = file.read();
    final pdf = PdfReader(bytes);
    final fields = readForm(pdf);
    if (fields.isEmpty) {
      throw const ConverterProblem('This PDF has no fields to fill in.');
    }
    final out = PdfDocumentWriter();
    final ink = Ink(host);
    final writer = WordPdf(host, HeldParts(), into: out);
    final changes = <int, PdfDictMap>{};
    void change(int number, PdfDictMap more) =>
        changes[number] = {...?changes[number], ...more};
    final cut = <String>[];
    for (final (i, f) in fields.indexed) {
      host.progress(.1 + .7 * i / fields.length, 'Filling in');
      final answer = answers[f.id];
      if (answer == null || f.fixed) continue;
      if (f.kind == FieldKind.tick || f.kind == FieldKind.one) {
        change(f.id, {'V': PdfName(answer.isEmpty ? 'Off' : answer)});
        for (final b in f.boxes) {
          final on = answer.isNotEmpty && b.on == answer;
          change(b.number, {'AS': PdfName(on ? b.on! : 'Off')});
          if (b.drawn) continue;
          final page = pdf.pages[b.page];
          final w = b.width * page.width, h = b.height * page.height;
          final size = math.min(w, h) * 1.25;
          final look = await writer.drawing(
            [
              ..._frame(pdf, b.number, w, h),
              if (on)
                SignOp(w / 2 - size * .43, h / 2 + size * .28, '✔', size, 0),
            ],
            w,
            h,
          );
          change(b.number, {
            'AP': {'N': NewRef(look)},
          });
        }
        continue;
      }
      final shown = f.choices
          .where((c) => c.$1 == answer)
          .map((c) => c.$2)
          .firstOrNull;
      change(f.id, {'V': PdfText.of(answer), 'I': null, 'RV': null});
      for (final b in f.boxes) {
        final page = pdf.pages[b.page];
        final w = b.width * page.width, h = b.height * page.height;
        var short = false;
        final ops = await ink.ready(() {
          final (ops, all) = fieldOps(ink, f, shown ?? answer, w, h);
          short = !all;
          return ops;
        });
        if (short) cut.add(f.label);
        // On a page that's turned, the writing turns with it.
        final turn = page.rotate;
        final side = turn % 180 != 0;
        if (turn != 0) {
          for (final o in ops) {
            o
              ..x -= w / 2
              ..y -= h / 2;
          }
        }
        final wide = side ? h : w, high = side ? w : h;
        final look = await writer.drawing(
          [
            ..._frame(pdf, b.number, wide, high),
            if (turn == 0)
              ...ops
            else
              TurnOp(wide / 2, high / 2, -turn.toDouble(), ops),
          ],
          wide,
          high,
        );
        change(b.number, {
          'AP': {'N': NewRef(look)},
        });
      }
    }
    writer.finish();
    host.progress(.9, 'Writing the PDF');
    final made = buildPdf(
      [for (var i = 0; i < pdf.pages.length; i++) PdfPageSource(pdf, i)],
      title: file.baseName,
      into: out,
      changes: changes,
      flat: !open,
    );
    return ConvertedFile(
      '${file.baseName} (filled in).pdf',
      made,
      before: bytes.length,
      pages: pdf.pages.length,
      notes: [
        open
            ? 'Its fields can still be changed.'
            : 'The answers are part of the page now: they show everywhere '
                  'and can’t be changed.',
      ],
      warnings: [
        if (cut.isNotEmpty)
          'More was written than fits in: ${cut.take(4).join(', ')}'
              '${cut.length > 4 ? ' and ${cut.length - 4} more' : ''}. '
              'Check ${cut.length == 1 ? 'it' : 'them'}.',
        if (pdf.notes.adobeOnly) adobeOnlyWarning,
        if (pdf.notes.signed) signedWarning,
        if (pdf.notes.lost > 0) lostPagesWarning,
      ],
    );
  }

  /// The box's own background and border.
  static List<Op> _frame(PdfReader pdf, int number, double w, double h) {
    final own = pdf.dictOf(PdfRef(number));
    final mark = pdf.dictOf(own?['MK']);
    int? color(String k) {
      final c = pdf.resolve(mark?[k]);
      if (c is! List || c.isEmpty || c.any((v) => v is! num)) return null;
      return _color('${c.join(' ')} ${c.length == 3 ? 'rg' : 'g'}');
    }

    final wide = pdf.resolve(pdf.dictOf(own?['BS'])?['W']);
    final line = wide is num ? wide.toDouble().clamp(0.0, 4.0) : 1.0;
    final back = color('BG'), border = color('BC');
    return [
      if (back != null) FillOp(0, 0, w, h, back),
      if (border != null && line > 0)
        ShapeOp(
          line / 2,
          line / 2,
          w - line,
          h - line,
          'rect',
          line: border,
          lineWidth: line,
        ),
    ];
  }
}

/// What's written in [f]'s box of [w] x [h], and whether all of it fits.
(List<Op>, bool) fieldOps(
  Ink ink,
  FormField f,
  String text,
  double w,
  double h,
) {
  if (text.isEmpty) return (const [], true);
  const font = 'Arial';
  const pad = 2.5;
  final rise = ink.rise(font);
  final tall = rise.up + rise.down;
  final color = f.color == 0xffffff ? 0 : f.color;
  if (f.comb && f.most != null) {
    final each = w / f.most!;
    final size = f.size > 0
        ? math.min(f.size, h * .95)
        : math.min(h * .72, each * 1.2).clamp(4.0, 24.0);
    final foot = (h - tall * size) / 2 + rise.up * size;
    final letters = text.runes.toList();
    return (
      [
        for (final (i, c) in letters.take(f.most!).indexed)
          ...() {
            final l = ink.line(String.fromCharCode(c), size, color: color);
            return l.at(each * i + (each - l.width) / 2, foot, color: color);
          }(),
      ],
      letters.length <= f.most!,
    );
  }
  double at(double width) => switch (f.align) {
    1 => (w - width) / 2,
    2 => w - pad - width,
    _ => pad,
  };
  final room = math.max(4.0, w - 2 * pad);
  if (f.lines) {
    var size = f.size > 0 ? f.size : 12.0;
    var lines = ink.lines(text, size, room, color: color);
    // Smaller until it fits, but never too small to read.
    while (lines.length * size * tall > h - 2 && size > 5) {
      size = math.max(5, size - .5);
      lines = ink.lines(text, size, room, color: color);
    }
    final fit = math.max(1, ((h - 1) / (size * tall)).floor());
    var y = 1.5 + rise.up * size;
    final out = <Op>[];
    for (final l in lines.take(fit)) {
      out.addAll(l.at(at(l.width), y, color: color));
      y += size * tall;
    }
    return (out, lines.length <= fit);
  }
  var size = f.size > 0 ? f.size : (h * .7).clamp(4.0, 12.0);
  size = math.min(size, h / tall);
  var line = ink.line(text, size, color: color);
  if (line.width > room) {
    size = math.max(4, size * room / line.width);
    line = ink.line(text, size, color: color);
  }
  final foot = (h - tall * size) / 2 + rise.up * size;
  return (line.at(at(line.width), foot, color: color), line.width <= room + 1);
}
