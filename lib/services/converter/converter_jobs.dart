import 'dart:math' as math;
import 'dart:typed_data';

import 'convert_host.dart';
import 'converter_problem.dart';
import 'jpeg.dart';
import 'pdf_pages.dart';
import 'pdf_reader.dart';
import 'pdf_shrink.dart';
import 'pdf_tools.dart' show asPdf;
import 'pictures.dart';
import 'source_bytes.dart';
import 'text_line.dart';

/// A file to convert.
class SourceFile {
  const SourceFile(this.name, this.bytes, this.kind, {this.path});
  final String name;

  /// Empty when it's read from [path] once its turn comes.
  final Uint8List bytes;
  final FileKind kind;
  final String? path;

  /// Its contents, not kept.
  Uint8List read() => bytes.isEmpty && path != null ? readSource(path!) : bytes;

  String get baseName => baseNameOf(name);
}

/// "Passport scan" from "C:\...\Passport scan.pdf".
String baseNameOf(String name) {
  final short = name.split(RegExp(r'[\\/]')).last;
  final dot = short.lastIndexOf('.');
  final base = (dot > 0 ? short.substring(0, dot) : short).trim();
  return base.isEmpty ? 'File' : base;
}

/// A file made by the converter, kept in memory until it's saved.
class ConvertedFile {
  const ConvertedFile(
    this.name,
    this.bytes, {
    this.before = 0,
    this.notes = const [],
    this.warnings = const [],
    this.pages,
    this.width,
    this.height,
    this.password,
    this.text,
  });

  final String name;
  final Uint8List bytes;

  /// What opens it, to look at it here.
  final String? password;

  /// What's written in it, to copy.
  final String? text;

  /// How big what it's made from was.
  final int before;

  /// Said plainly under the result.
  final List<String> notes;

  /// The same, for what the person should check before sending it.
  final List<String> warnings;
  final int? pages;
  final int? width;
  final int? height;

  bool get isPdf => name.toLowerCase().endsWith('.pdf');
}

/// Something to do with files, run away from the screen ([ConvertRunner]).
abstract class ConvertJob {
  const ConvertJob();
  Future<List<ConvertedFile>> run(ConvertHost host);
}

/// Part of a longer job's progress.
class PartHost implements ConvertHost {
  PartHost(this.host, this.from, this.to, [this.name]);
  final ConvertHost host;
  final double from;
  final double to;
  final String? name;

  @override
  Future<Pixels> decode(Uint8List bytes, {int? maxSide}) =>
      host.decode(bytes, maxSide: maxSide);
  @override
  Future<int> openPdf(Uint8List bytes) => host.openPdf(bytes);
  @override
  Future<Pixels> render(int pdf, int page, double scale) =>
      host.render(pdf, page, scale);
  @override
  Future<(Pixels, double, double, double)> words(
    String text, {
    bool bold = false,
    bool italic = false,
    int color = 0,
  }) => host.words(text, bold: bold, italic: italic, color: color);
  @override
  Future<Uint8List> font(String name) => host.font(name);
  @override
  Future<List<List<ReadLine>>> read(List<Uint8List> jpegs) => host.read(jpegs);
  @override
  void progress(double done, String doing) => host.progress(
    from + (to - from) * done.clamp(0, 1),
    name == null ? doing : '$name: $doing',
  );
}

/// The paper pictures go on.
enum PagePaper {
  a4('A4', 595.28, 841.89),
  letter('US Letter', 612, 792),
  fit('Same shape as the picture', 0, 0);

  const PagePaper(this.label, this.width, this.height);
  final String label;
  final double width;
  final double height;
}

/// A page in a new PDF: a page of a PDF or a picture, or all pages of a Word
/// file or table ([page] null).
class PageChoice {
  const PageChoice(this.file, {this.page, this.turn = 0});
  final int file;
  final int? page;
  final int turn;
}

/// PDFs and pictures put together, split, reordered or turned.
class BuildPdfJob extends ConvertJob {
  const BuildPdfJob(
    this.files,
    this.parts, {
    this.paper = PagePaper.a4,
    this.margin = 0,
    this.fullQuality = false,
    this.room = 400 * 1000 * 1000,
  });

  final List<SourceFile> files;

  /// Each new file: its name (without .pdf) and pages.
  final List<(String name, List<PageChoice> pages)> parts;
  final PagePaper paper;

  /// Round pictures, in points.
  final double margin;

  /// Pictures exactly as they are, instead of made right for paper.
  final bool fullQuality;

  /// How many bytes of new files may be held at once.
  final int room;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) async {
    final pdfs = <int, PdfReader>{};
    final out = <ConvertedFile>[];
    final all = parts.fold(0, (n, p) => n + p.$2.length);
    var done = 0, held = 0;
    for (final (name, pages) in parts) {
      final sources = <PageSource>[];
      final used = <int>{};
      final more = <String>{};
      for (final p in pages) {
        host.progress(.05 + .85 * done++ / math.max(1, all), 'Adding pages');
        used.add(p.file);
        final f = files[p.file];
        if (p.page != null) {
          final pdf = pdfs[p.file] ??= PdfReader(f.bytes);
          sources.add(PdfPageSource(pdf, p.page!, turn: p.turn));
        } else if (!f.kind.picture) {
          final part = PartHost(
            host,
            .05 + .85 * (done - 1) / math.max(1, all),
            .05 + .85 * done / math.max(1, all),
            f.name,
          );
          final made = await asPdf(part, f);
          more.addAll([for (final w in made.warnings) '${f.name}: $w']);
          final pdf = PdfReader(made.bytes);
          sources.addAll([
            for (var i = 0; i < pdf.pages.length; i++)
              PdfPageSource(pdf, i, turn: p.turn),
          ]);
        } else {
          sources.add(await _picture(host, f, p.turn));
        }
      }
      host.progress(.92, 'Writing the PDF');
      final notes = [for (final i in used) ?pdfs[i]?.notes];
      final bytes = buildPdf(sources, title: name);
      held += bytes.length;
      if (held > room && parts.length > 1) {
        throw const ConverterProblem(
          'These parts together are more than fits in memory at once. Take '
          'some pages out and do it in two goes, or make bigger parts.',
        );
      }
      out.add(
        ConvertedFile(
          '$name.pdf',
          bytes,
          before: parts.length > 1
              ? 0
              : used.fold(0, (n, i) => n + files[i].bytes.length),
          pages: sources.length,
          warnings: [
            ...more,
            if (notes.any((n) => n.adobeOnly)) adobeOnlyWarning,
            if (notes.any((n) => n.signed)) signedWarning,
            if (notes.any((n) => n.lost > 0)) lostPagesWarning,
          ],
        ),
      );
    }
    return out;
  }

  Future<JpegPageSource> _picture(
    ConvertHost host,
    SourceFile f,
    int turn,
  ) async {
    (double, double) page(int w, int h) {
      if (paper == PagePaper.fit) {
        final s = 841.89 / math.max(w, h);
        return (w * s + 2 * margin, h * s + 2 * margin);
      }
      return w > h ? (paper.height, paper.width) : (paper.width, paper.height);
    }

    final facts = f.kind == FileKind.jpeg ? JpegFacts.read(f.bytes) : null;
    final own = facts?.turn;
    if (fullQuality &&
        facts != null &&
        own != null &&
        (facts.channels != 4 || facts.adobe)) {
      final t = (own + turn) % 360;
      final side = t % 180 != 0;
      final (w, h) = page(
        side ? facts.height : facts.width,
        side ? facts.width : facts.height,
      );
      return JpegPageSource(
        jpeg: JpegFacts.stripped(f.bytes),
        pixelWidth: facts.width,
        pixelHeight: facts.height,
        gray: facts.channels == 1,
        cmyk: facts.channels == 4,
        width: w,
        height: h,
        margin: margin,
        turn: t,
      );
    }
    // 200 dots an inch on A4: sharp on paper and on screen.
    final px = await host.decode(f.bytes, maxSide: fullQuality ? 6000 : 2340);
    px.onWhite();
    final t = turn % 360;
    final side = t % 180 != 0;
    final (w, h) = page(
      side ? px.height : px.width,
      side ? px.width : px.height,
    );
    final gray = px.gray;
    return JpegPageSource(
      jpeg: encodeJpeg(px, quality: fullQuality ? 92 : 80, gray: gray),
      pixelWidth: px.width,
      pixelHeight: px.height,
      gray: gray,
      width: w,
      height: h,
      margin: margin,
      turn: t,
    );
  }
}

const adobeOnlyWarning =
    'This is an Adobe form that only Adobe Reader shows in full. Open it '
    'there and print it to a PDF first, then use that copy.';
const signedWarning =
    'It was digitally signed. The signature doesn’t count in the new file: '
    'send the original where a signed one is asked for.';

const lostPagesWarning =
    'Some of its pages are damaged and couldn’t be read, so they’re missing '
    'here. Compare it with the original, or download that again.';

/// Files made to fit under a size limit.
class ShrinkJob extends ConvertJob {
  const ShrinkJob(
    this.files,
    this.limit, {
    this.flatten = true,
    this.drawsForms = true,
  });

  final List<SourceFile> files;
  final int limit;

  /// Pages of a PDF may become pictures when nothing else is enough.
  final bool flatten;

  /// Whether this device draws filled-in boxes and notes with a page
  /// (Android's own reader leaves them out).
  final bool drawsForms;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) async {
    final out = <ConvertedFile>[];
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      final part = PartHost(
        host,
        i / files.length,
        (i + 1) / files.length,
        files.length > 1 ? f.name : null,
      );
      out.add(
        f.kind == FileKind.pdf ? await _pdf(part, f) : await _photo(part, f),
      );
    }
    return out;
  }

  Future<ConvertedFile> _pdf(ConvertHost host, SourceFile f) async {
    final notes = PdfReader(f.bytes).notes;
    final kept = flatten && !drawsForms && notes.drawnOver;
    final r = await shrinkPdf(host, f.bytes, limit, flatten: flatten && !kept);
    final pdf = PdfReader(r.bytes);
    final changed = r.way != ShrinkWay.none;
    return ConvertedFile(
      changed ? '${f.baseName} (small).pdf' : f.name,
      r.bytes,
      before: f.bytes.length,
      pages: pdf.pages.length,
      notes: [
        switch (r.way) {
          ShrinkWay.none when r.fits =>
            'Already under ${sizeInWords(limit)}: nothing was changed.',
          ShrinkWay.none => 'Nothing could be made smaller.',
          ShrinkWay.tidied => 'Only repacked: nothing looks different.',
          ShrinkWay.pictures =>
            'The pictures in it were made smaller. Text is untouched.',
          ShrinkWay.flattened =>
            'Its pages were turned into pictures to get this small.',
        },
      ],
      warnings: [
        if (!r.fits && kept)
          'It couldn’t be made smaller than ${sizeInWords(r.bytes.length)}, '
              'which is over ${sizeInWords(limit)}. This device can’t draw its '
              'filled-in boxes and notes, so its pages weren’t made into '
              'pictures: do this one on a computer.'
        else if (!r.fits)
          _tooBig(r.bytes.length, pdf: true),
        if (r.way == ShrinkWay.flattened)
          'Its text is a picture now: it can’t be searched, selected or '
              'filled in. Check that small print can still be read.',
        if (changed && notes.adobeOnly) adobeOnlyWarning,
        if (changed && notes.signed) signedWarning,
        if (changed && notes.lost > 0) lostPagesWarning,
      ],
    );
  }

  String _tooBig(int got, {required bool pdf}) =>
      'It couldn’t be made smaller than ${sizeInWords(got)}, which is over '
      '${sizeInWords(limit)}. '
      '${pdf ? (flatten ? 'Try splitting it into parts.' : 'Allow pages to become pictures, or split it into parts.') : 'Choose a smaller picture size.'}';

  Future<ConvertedFile> _photo(ConvertHost host, SourceFile f) async {
    host.progress(.1, 'Reading the picture');
    final facts = f.kind == FileKind.jpeg ? JpegFacts.read(f.bytes) : null;
    if (facts != null) {
      final plain = JpegFacts.stripped(f.bytes, held: facts.orientation);
      if (plain.length <= limit) {
        return ConvertedFile(
          f.name,
          plain,
          before: f.bytes.length,
          width: facts.orientation > 4 ? facts.height : facts.width,
          height: facts.orientation > 4 ? facts.width : facts.height,
          notes: [
            'Already under ${sizeInWords(limit)}. Only the place and camera '
                'details were taken out.',
          ],
        );
      }
    }
    if (f.bytes.length <= limit) {
      return ConvertedFile(
        f.name,
        f.bytes,
        before: f.bytes.length,
        notes: ['Already under ${sizeInWords(limit)}: nothing was changed.'],
      );
    }
    const most = 4000;
    final px = await host.decode(f.bytes, maxSide: most);
    px.onWhite();
    final r = shrinkPicture(
      px,
      limit,
      onProgress: (d) => host.progress(.2 + .7 * d, 'Making it smaller'),
    );
    final now = JpegFacts.read(r.bytes)!;
    return ConvertedFile(
      '${f.baseName} (small).jpg',
      r.bytes,
      before: f.bytes.length,
      width: now.width,
      height: now.height,
      notes: [
        now.width == px.width && math.max(px.width, px.height) < most
            ? 'Same number of pixels, packed tighter.'
            : 'Now ${now.width} × ${now.height} pixels.',
        'Place and camera details were taken out.',
      ],
      warnings: [if (!r.fits) _tooBig(r.bytes.length, pdf: false)],
    );
  }
}

/// Pages of PDFs as pictures, one each.
class PdfToPicturesJob extends ConvertJob {
  const PdfToPicturesJob(
    this.files, {
    this.png = false,
    this.dpi = 200,
    this.only,
    this.drawsForms = true,
    this.room = 400 * 1000 * 1000,
  });

  final List<SourceFile> files;
  final bool png;
  final int dpi;

  /// The pages to do (from 0), or all; for a single file.
  final List<int>? only;

  /// As in [ShrinkJob].
  final bool drawsForms;

  /// How many bytes of pictures may be held at once.
  final int room;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) async {
    final out = <ConvertedFile>[];
    final pdfs = [for (final f in files) PdfReader(f.bytes)];
    final all = only?.length ?? pdfs.fold<int>(0, (n, p) => n + p.pages.length);
    var made = 0;
    for (var i = 0; i < files.length; i++) {
      final pages = pdfs[i].pages;
      final drawer = PageDrawer(host, files[i].bytes, pdfs[i]);
      final digits = '${pages.length}'.length;
      final notes = pdfs[i].notes;
      final warnings = [
        if (notes.adobeOnly) adobeOnlyWarning,
        if (notes.lost > 0) lostPagesWarning,
        if (notes.drawnOver && !drawsForms)
          'Filled-in boxes, stamps and notes may be missing: this device '
              'doesn’t draw them. Check the pictures, or do it on a computer.',
      ];
      for (final n in only ?? List.generate(pages.length, (k) => k)) {
        host.progress(out.length / all, 'Page ${out.length + 1} of $all');
        final p = pages[n];
        final scale = math.min(
          dpi / 72,
          math.sqrt(20e6 / (p.width * p.height)),
        );
        final px = await drawer.draw(n, scale);
        final bytes = png
            ? encodePng(px, dpi: (scale * 72).round())
            : encodeJpeg(
                px,
                quality: 90,
                gray: px.gray,
                dpi: (scale * 72).round(),
              );
        made += bytes.length;
        if (made > room) {
          throw ConverterProblem(
            'These pages make more pictures than fit in memory at once. Do '
            'fewer pages at a time, or choose a lower detail'
            '${png ? ' or JPG' : ''}.',
          );
        }
        out.add(
          ConvertedFile(
            pages.length == 1
                ? '${files[i].baseName}.${png ? 'png' : 'jpg'}'
                : '${files[i].baseName} - page '
                      '${'${n + 1}'.padLeft(digits, '0')}'
                      '.${png ? 'png' : 'jpg'}',
            bytes,
            width: px.width,
            height: px.height,
            warnings: n == (only?.first ?? 0) ? warnings : const [],
          ),
        );
      }
    }
    return out;
  }
}

/// Which part of a picture is kept when its shape changes: the middle of it
/// (0 to 1 each way) and how far in (1: as much as fits).
class PictureCrop {
  const PictureCrop({this.x = .5, this.y = .5, this.zoom = 1});
  final double x;
  final double y;
  final double zoom;

  /// The part of a [w] x [h] picture that fills [toW] x [toH]:
  /// left, top, width, height in its pixels.
  (double, double, double, double) part(int w, int h, int toW, int toH) {
    final s = math.max(toW / w, toH / h) * math.max(1, zoom);
    final pw = toW / s, ph = toH / s;
    return (
      (x * w - pw / 2).clamp(0.0, math.max(0.0, w - pw)),
      (y * h - ph / 2).clamp(0.0, math.max(0.0, h - ph)),
      pw,
      ph,
    );
  }
}

/// Pictures in another format or size.
class PictureJob extends ConvertJob {
  const PictureJob(
    this.files, {
    this.png = false,
    this.longSide,
    this.exact,
    this.whole = false,
    this.crops = const {},
    this.turns = const {},
    this.limit,
    this.dpi,
    this.room = 400 * 1000 * 1000,
  });

  final List<SourceFile> files;
  final bool png;

  /// The longer side at most this many pixels.
  final int? longSide;

  /// Exactly this size.
  final (int, int)? exact;

  /// With [exact]: all of the picture, with white at the sides, instead of
  /// cutting off what doesn't fit.
  final bool whole;

  /// Per file: the part to keep, and degrees to turn first.
  final Map<int, PictureCrop> crops;
  final Map<int, int> turns;

  /// At most this many bytes (JPG only).
  final int? limit;
  final int? dpi;

  /// How many bytes of new files may be held at once.
  final int room;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) async {
    final out = <ConvertedFile>[];
    var held = 0;
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      host.progress(i / files.length, f.name);
      const most = 6000;
      var px = await host.decode(f.bytes, maxSide: most);
      final reduced = math.max(px.width, px.height) == most;
      final turn = turns[i] ?? 0;
      if (turn != 0) px = px.turned(turn);
      final notes = <String>[];
      final clear = png && exact == null && px.seeThrough;
      if (!clear) px.onWhite();
      if (exact case (final w, final h)?) {
        if (whole) {
          final s = math.max(px.width / w, px.height / h);
          px = px.resized(
            w,
            h,
            left: (px.width - w * s) / 2,
            top: (px.height - h * s) / 2,
            fromW: w * s,
            fromH: h * s,
          );
        } else {
          final (l, t, pw, ph) = (crops[i] ?? const PictureCrop()).part(
            px.width,
            px.height,
            w,
            h,
          );
          if (pw < w * .85) {
            notes.add(
              'The picture has fewer pixels than this size needs, so it may '
              'look soft.',
            );
          }
          px = px.resized(w, h, left: l, top: t, fromW: pw, fromH: ph);
        }
      } else if (longSide != null &&
          longSide! < math.max(px.width, px.height)) {
        final s = longSide! / math.max(px.width, px.height);
        final w = math.max(1, (px.width * s).round());
        final h = math.max(1, (px.height * s).round());
        px = clear ? px.resizedClear(w, h) : px.resized(w, h);
      } else if (reduced) {
        notes.add('A very large picture: its longer side is $most pixels now.');
      }
      final still = clear && px.seeThrough;
      Uint8List bytes;
      final warnings = <String>[];
      if (png) {
        bytes = encodePng(px, alpha: still, dpi: dpi);
        if (limit != null && bytes.length > limit!) {
          warnings.add(
            'It’s ${sizeInWords(bytes.length)}, over '
            '${sizeInWords(limit!)}. JPG makes it much smaller.',
          );
        }
      } else {
        final gray = px.gray;
        bytes = encodeJpeg(px, quality: 92, gray: gray, dpi: dpi);
        if (limit != null && bytes.length > limit!) {
          var from = 30, to = 91;
          var fits = false;
          var smallest = bytes;
          while (from <= to) {
            final q = (from + to) ~/ 2;
            final b = encodeJpeg(px, quality: q, gray: gray, dpi: dpi);
            if (b.length <= limit!) {
              bytes = b;
              fits = true;
              from = q + 1;
            } else {
              if (b.length < smallest.length) smallest = b;
              to = q - 1;
            }
          }
          if (!fits) {
            bytes = smallest;
            warnings.add(
              'At this size it can’t get under ${sizeInWords(limit!)}: this '
              'is ${sizeInWords(bytes.length)}. Choose a smaller size.',
            );
          }
        }
      }
      held += bytes.length;
      if (held > room && files.length > 1) {
        throw ConverterProblem(
          'These pictures together are more than fits in memory at once. Do '
          'fewer at a time${png ? ', or choose JPG' : ''}.',
        );
      }
      notes.add('Place and camera details were taken out.');
      final ext = png ? 'png' : 'jpg';
      final same = f.name.toLowerCase() == '${f.baseName}.$ext'.toLowerCase();
      out.add(
        ConvertedFile(
          '${f.baseName}${same ? ' (new)' : ''}.$ext',
          bytes,
          before: f.bytes.length,
          width: px.width,
          height: px.height,
          notes: notes,
          warnings: warnings,
        ),
      );
    }
    return out;
  }
}
