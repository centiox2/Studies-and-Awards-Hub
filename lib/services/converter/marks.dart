import 'dart:math' as math;
import 'dart:typed_data';

import 'convert_host.dart';
import 'converter_jobs.dart';
import 'converter_problem.dart';
import 'ink.dart';
import 'jpeg.dart';
import 'pdf_objects.dart';
import 'pdf_pages.dart';
import 'pdf_reader.dart';
import 'pdf_shrink.dart' show PageDrawer;
import 'pictures.dart';
import 'word/word_ops.dart';
import 'word/word_pdf.dart';
import 'word/zip_parts.dart';

enum MarkKind { signature, text, tick, cross }

/// Something put on a page by hand. Places are parts of the page's width
/// and height (0 to 1), from the top left as it's looked at.
class Mark {
  const Mark(
    this.id,
    this.kind,
    this.page,
    this.x,
    this.y,
    this.width,
    this.height, {
    this.text = '',
    this.picture,
    this.color = 0,
  });
  final int id;
  final MarkKind kind;
  final int page;
  final double x;
  final double y;
  final double width;
  final double height;
  final String text;

  /// The signature: a see-through PNG.
  final Uint8List? picture;
  final int color;

  Mark at(double x, double y, {double? width, double? height, String? text}) =>
      Mark(
        id,
        kind,
        page,
        x,
        y,
        width ?? this.width,
        height ?? this.height,
        text: text ?? this.text,
        picture: picture,
        color: color,
      );
}

/// A box on a page to black out, in the same places as a [Mark].
class Cover {
  const Cover(this.id, this.page, this.x, this.y, this.width, this.height);
  final int id;
  final int page;
  final double x;
  final double y;
  final double width;
  final double height;
}

/// Ink on white (a photo of a signature, on paper) as only the ink, cut to
/// size; null when there's nothing on it.
Pixels? inkOnly(Pixels photo) {
  var px = photo;
  final long = math.max(px.width, px.height);
  if (long > 1200) {
    px = px.resized(
      math.max(1, px.width * 1200 ~/ long),
      math.max(1, px.height * 1200 ~/ long),
    );
  }
  final w = px.width, h = px.height, n = w * h;
  if (w < 8 || h < 8) return null;
  final d = px.rgba;
  final light = Uint8List(n);
  for (var i = 0; i < n; i++) {
    final a = d[4 * i + 3];
    final v =
        (d[4 * i] * 299 + d[4 * i + 1] * 587 + d[4 * i + 2] * 114) ~/ 1000;
    light[i] = 255 - (255 - v) * a ~/ 255;
  }
  // How light the paper is in each part: a photo is never lit evenly.
  final cell = math.max(8, math.max(w, h) ~/ 16);
  final cw = (w / cell).ceil(), ch = (h / cell).ceil();
  final paper = Float64List(cw * ch);
  final counts = Int32List(256);
  for (var cy = 0; cy < ch; cy++) {
    for (var cx = 0; cx < cw; cx++) {
      counts.fillRange(0, 256, 0);
      var all = 0;
      for (var y = cy * cell; y < math.min(h, (cy + 1) * cell); y++) {
        for (var x = cx * cell; x < math.min(w, (cx + 1) * cell); x++) {
          counts[light[y * w + x]]++;
          all++;
        }
      }
      var v = 255, seen = 0;
      while (v > 0 && (seen += counts[v]) < all * .3) {
        v--;
      }
      paper[cy * cw + cx] = v.toDouble();
    }
  }
  double paperAt(int x, int y) {
    final fx = (x / cell - .5).clamp(0.0, cw - 1.0);
    final fy = (y / cell - .5).clamp(0.0, ch - 1.0);
    final x0 = fx.floor(), y0 = fy.floor();
    final x1 = math.min(cw - 1, x0 + 1), y1 = math.min(ch - 1, y0 + 1);
    final u = fx - x0, v = fy - y0;
    return (paper[y0 * cw + x0] * (1 - u) + paper[y0 * cw + x1] * u) * (1 - v) +
        (paper[y1 * cw + x0] * (1 - u) + paper[y1 * cw + x1] * u) * v;
  }

  // How much ink each dot has: nothing up to a tenth darker than the paper.
  final ink = Float64List(n);
  var most = 0.0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = math.max(40.0, paperAt(x, y));
      final v = 1 - light[y * w + x] / p;
      ink[y * w + x] = v;
      if (v > most) most = v;
    }
  }
  if (most < .18) return null;
  final low = math.max(.1, most * .2), high = math.max(low + .1, most * .62);
  var l = w, t = h, r = -1, b = -1;
  final rows = Int32List(h), columns = Int32List(w);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final a = ((ink[y * w + x] - low) / (high - low)).clamp(0.0, 1.0);
      ink[y * w + x] = a;
      if (a > .5) {
        rows[y]++;
        columns[x]++;
      }
    }
  }
  // A speck of dust doesn't make it larger.
  for (var y = 0; y < h; y++) {
    if (rows[y] > 1) {
      t = math.min(t, y);
      b = y;
    }
  }
  for (var x = 0; x < w; x++) {
    if (columns[x] > 1) {
      l = math.min(l, x);
      r = x;
    }
  }
  if (r - l < 4 || b < t) return null;
  l = math.max(0, l - 3);
  t = math.max(0, t - 3);
  r = math.min(w - 1, r + 3);
  b = math.min(h - 1, b + 3);
  final out = Pixels(
    r - l + 1,
    b - t + 1,
    Uint8List((r - l + 1) * (b - t + 1) * 4),
  );
  var o = 0;
  for (var y = t; y <= b; y++) {
    for (var x = l; x <= r; x++) {
      final i = y * w + x;
      final a = ink[i];
      // The pen's own colour, without the paper mixed in at its edges.
      for (var k = 0; k < 3; k++) {
        final p = paperAt(x, y);
        final c = a <= 0 ? 0.0 : (d[4 * i + k] - p * (1 - a)) / a;
        out.rgba[o + k] = c.clamp(0, 235).round();
      }
      out.rgba[o + 3] = (a * 255).round();
      o += 4;
    }
  }
  return out;
}

/// Signatures, words and ticks put on the pages of a PDF or picture.
class MarkJob extends ConvertJob {
  const MarkJob(this.files, this.marks);

  final List<SourceFile> files;

  /// For each file, in the same order.
  final List<List<Mark>> marks;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) async {
    final out = <ConvertedFile>[];
    for (final (i, f) in files.indexed) {
      if (marks[i].isEmpty) continue;
      out.add(
        await _one(
          PartHost(host, i / files.length, (i + 1) / files.length),
          f,
          marks[i],
        ),
      );
    }
    return out;
  }

  Future<ConvertedFile> _one(
    ConvertHost host,
    SourceFile f,
    List<Mark> marks,
  ) async {
    host.progress(.1, 'Reading ${f.name}');
    final signed = marks.any((m) => m.kind == MarkKind.signature);
    var bytes = f.read();
    final before = bytes.length;
    if (f.kind.picture) {
      bytes = (await BuildPdfJob(
        [f],
        [
          (f.baseName, const [PageChoice(0)]),
        ],
        paper: PagePaper.fit,
      ).run(host)).single.bytes;
    }
    final pdf = PdfReader(bytes);
    final out = PdfDocumentWriter();
    final parts = HeldParts();
    final ink = Ink(host);
    final writer = WordPdf(host, parts, into: out);
    final names = <Uint8List, String>{};
    final pages = <PageSource>[];
    for (final (i, p) in pdf.pages.indexed) {
      final here = [
        for (final m in marks)
          if (m.page == i) m,
      ];
      if (here.isEmpty) {
        pages.add(PdfPageSource(pdf, i));
        continue;
      }
      host.progress(.2 + .6 * i / pdf.pages.length, 'Page ${i + 1}');
      final ops = await ink.ready(
        () => [
          for (final m in here)
            ..._ops(ink, m, p.width, p.height, (picture) {
              final name = names.putIfAbsent(picture, () => 's${names.length}');
              parts.parts[name] ??= picture;
              return name;
            }),
        ],
      );
      pages.add(
        PdfPageSource(
          pdf,
          i,
          ink: await writer.drawing(ops, p.width, p.height),
        ),
      );
    }
    writer.finish();
    host.progress(.9, 'Writing the PDF');
    return ConvertedFile(
      '${f.baseName} (${signed ? 'signed' : 'marked'}).pdf',
      // What was filled in earlier can't be changed under a signature.
      buildPdf(pages, title: f.baseName, into: out, flat: signed),
      before: before,
      pages: pages.length,
      notes: [
        if (signed)
          'A picture of a signature, as on paper. Some offices ask for a '
              'certified digital signature instead: this isn’t one.',
      ],
      warnings: [
        if (pdf.notes.adobeOnly) adobeOnlyWarning,
        if (pdf.notes.signed) signedWarning,
        if (pdf.notes.lost > 0) lostPagesWarning,
      ],
    );
  }

  static List<Op> _ops(
    Ink ink,
    Mark m,
    double w,
    double h,
    String Function(Uint8List picture) part,
  ) {
    final x = m.x * w, y = m.y * h, wide = m.width * w, tall = m.height * h;
    switch (m.kind) {
      case MarkKind.signature:
        return [PictureOp(x, y, wide, tall, part(m.picture!))];
      case MarkKind.tick || MarkKind.cross:
        final size = math.min(wide, tall) * 1.5;
        return [
          SignOp(
            x + wide / 2 - size * .43,
            y + tall / 2 + size * .28,
            m.kind == MarkKind.tick ? '✔' : '✘',
            size,
            m.color,
          ),
        ];
      case MarkKind.text:
        final lines = m.text.split('\n');
        final size = markSize(tall, lines.length);
        final out = <Op>[];
        for (final (i, t) in lines.indexed) {
          out.addAll(
            ink
                .line(t, size, color: m.color)
                .at(x, y + size * (.93 + markStep * i), color: m.color),
          );
        }
        return out;
    }
  }
}

/// Between lines of a text mark, as part of its size.
const markStep = 1.2;

/// How big the letters are in a text mark [tall] points high.
double markSize(double tall, int lines) => tall / (markStep * lines);

/// Details blacked out for good: pages with a box on them become pictures,
/// so nothing is left under it.
class CoverJob extends ConvertJob {
  const CoverJob(this.files, this.covers);

  final List<SourceFile> files;

  /// For each file, in the same order.
  final List<List<Cover>> covers;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) async {
    final out = <ConvertedFile>[];
    for (final (i, f) in files.indexed) {
      if (covers[i].isEmpty) continue;
      final part = PartHost(host, i / files.length, (i + 1) / files.length);
      out.add(
        f.kind.picture
            ? await _picture(part, f, covers[i])
            : await _pdf(part, f, covers[i]),
      );
    }
    return out;
  }

  static void _paint(Pixels px, Iterable<Cover> covers) {
    final w = px.width, h = px.height;
    for (final c in covers) {
      final l = (c.x * w).floor().clamp(0, w);
      final r = ((c.x + c.width) * w).ceil().clamp(0, w);
      final t = (c.y * h).floor().clamp(0, h);
      final b = ((c.y + c.height) * h).ceil().clamp(0, h);
      for (var y = t; y < b; y++) {
        for (var i = (y * w + l) * 4; i < (y * w + r) * 4; i += 4) {
          px.rgba[i] = px.rgba[i + 1] = px.rgba[i + 2] = 0;
          px.rgba[i + 3] = 255;
        }
      }
    }
  }

  Future<ConvertedFile> _picture(
    ConvertHost host,
    SourceFile f,
    List<Cover> covers,
  ) async {
    host.progress(.2, 'Blacking out');
    final bytes = f.read();
    final px = await host.decode(bytes, maxSide: 5000);
    px.onWhite();
    _paint(px, covers);
    return ConvertedFile(
      '${f.baseName} (blacked out).jpg',
      encodeJpeg(px, quality: 90, gray: px.gray),
      before: bytes.length,
      width: px.width,
      height: px.height,
      notes: const ['What was under the boxes is gone from this copy.'],
    );
  }

  Future<ConvertedFile> _pdf(
    ConvertHost host,
    SourceFile f,
    List<Cover> covers,
  ) async {
    host.progress(.05, 'Reading ${f.name}');
    final original = f.read();
    var bytes = original;
    var pdf = PdfReader(bytes);
    final notes = pdf.notes;
    if (notes.drawnOver) {
      // Notes, stamps and what's filled in become part of the page first, so
      // they're blacked out with it and nothing is left beside it.
      bytes = buildPdf(
        [for (var i = 0; i < pdf.pages.length; i++) PdfPageSource(pdf, i)],
        flat: true,
        flatNotes: true,
      );
      pdf = PdfReader(bytes);
    }
    final drawer = PageDrawer(host, bytes, pdf);
    final pages = <PageSource>[];
    var drawn = 0;
    for (final (i, p) in pdf.pages.indexed) {
      host.progress(.1 + .8 * i / pdf.pages.length, 'Page ${i + 1}');
      final here = [
        for (final c in covers)
          if (c.page == i) c,
      ];
      final only = here.isEmpty ? usedOnly(pdf, i) : null;
      if (here.isEmpty && only != null) {
        pages.add(PdfPageSource(pdf, i, pictures: only));
        continue;
      }
      final scale = math.min(200 / 72, math.sqrt(14e6 / (p.width * p.height)));
      final px = await drawer.draw(i, scale);
      _paint(px, here);
      drawn++;
      final gray = px.gray;
      pages.add(
        JpegPageSource(
          jpeg: encodeJpeg(px, quality: 84, gray: gray),
          pixelWidth: px.width,
          pixelHeight: px.height,
          gray: gray,
          width: p.width,
          height: p.height,
        ),
      );
    }
    host.progress(.95, 'Writing the PDF');
    final made = buildPdf(pages);
    return ConvertedFile(
      '${f.baseName} (blacked out).pdf',
      made,
      before: original.length,
      pages: pages.length,
      notes: [
        'What was under the boxes is gone from this copy, also when it’s '
            'copied or searched.',
        if (drawn == 1)
          'That page is a picture now.'
        else
          '$drawn pages are pictures now.',
      ],
      warnings: [
        'Look through it before you send it: the same detail may be '
            'somewhere else too, such as in the file’s name.',
        if (notes.adobeOnly) adobeOnlyWarning,
        if (notes.signed) signedWarning,
        if (notes.lost > 0) lostPagesWarning,
      ],
    );
  }
}

/// The names of the pictures and drawings page [index] really shows, or null
/// when that can't be told. A page's list can hold those of other pages.
Set<String>? usedOnly(PdfReader pdf, int index) {
  Set<String>? names(Object? content, PdfDictMap resources, int depth) {
    final used = <String>{};
    final all = pdf.dictOf(resources['XObject']) ?? const {};
    final parts = BytesBuilder();
    for (final s in content is List ? content : [content]) {
      final o = pdf.resolve(s);
      if (o is! PdfStreamObject) continue;
      final bytes = pdf.unpack(o);
      if (bytes == null) return null;
      parts
        ..add(bytes)
        ..addByte(10);
    }
    final data = parts.takeBytes();
    // Every name in it: too many is safe to look at, too few isn't kept.
    for (var i = 0; i < data.length; i++) {
      if (data[i] != 0x2f) continue;
      final lexer = PdfLexer(data, i);
      final o = lexer.object();
      if (o is PdfName && all.containsKey(o.value)) used.add(o.value);
      i = math.max(i, lexer.pos - 1);
    }
    for (final n in used) {
      final x = pdf.resolve(all[n]);
      if (x is! PdfStreamObject) continue;
      final inner = pdf.dictOf(x.dict['Resources']);
      final innerAll = pdf.dictOf(inner?['XObject']);
      if (innerAll == null || innerAll.isEmpty) continue;
      if (depth > 6) return null;
      final below = names(x, inner!, depth + 1);
      if (below == null || below.length < innerAll.length) return null;
    }
    return used;
  }

  try {
    final p = pdf.pages[index];
    // Patterns can hold drawings of their own.
    final resources = pdf.dictOf(p.dict['Resources']) ?? const {};
    final patterns = pdf.dictOf(resources['Pattern']);
    if (patterns != null && patterns.isNotEmpty) return null;
    return names(pdf.resolve(p.dict['Contents']), resources, 0);
  } catch (_) {
    return null;
  }
}
