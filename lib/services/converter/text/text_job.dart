import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../convert_host.dart';
import '../converter_jobs.dart';
import '../converter_problem.dart';
import '../ink.dart';
import '../jpeg.dart';
import '../pdf_objects.dart';
import '../pdf_pages.dart';
import '../pdf_reader.dart';
import '../pdf_shrink.dart' show PageDrawer;
import '../pdf_tools.dart' show asPdf;
import '../pictures.dart';
import 'docx_writer.dart';
import 'page_layout.dart';
import 'page_reader.dart';

/// The writing in files, to copy or as a Word document. What's only a
/// picture of writing is read by the device.
class TextJob extends ConvertJob {
  const TextJob(this.files, {this.word = false});

  final List<SourceFile> files;

  /// A Word document that looks like the page, instead of plain text.
  final bool word;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) async {
    final out = <ConvertedFile>[];
    for (final (i, f) in files.indexed) {
      out.add(
        await _one(
          files.length == 1
              ? host
              : PartHost(
                  host,
                  i / files.length,
                  (i + 1) / files.length,
                  f.name,
                ),
          f,
        ),
      );
    }
    if (out.every((f) => f.text == null)) {
      throw ConverterProblem(
        files.length == 1
            ? 'No writing was found in it. A sharper or larger picture may help.'
            : 'No writing was found in these. Sharper or larger pictures may '
                  'help.',
      );
    }
    return out;
  }

  Future<ConvertedFile> _one(ConvertHost host, SourceFile f) async {
    final ink = Ink(host);
    final pages = <PageMarks>[];
    PageDrawer? drawer;
    PdfReader? pdf;
    final warnings = <String>[];
    var read = 0, unread = 0;

    Future<void> picture(PageMarks page, Uint8List jpeg) async {
      final lines = (await host.read([jpeg])).single;
      if (lines.isEmpty) {
        unread++;
        return;
      }
      read++;
      page.letters.clear();
      page.rules.clear();
      page.fills.clear();
      addRead(page, lines);
    }

    if (f.kind.picture) {
      host.progress(.1, 'Reading the words');
      final px = await host.decode(f.read(), maxSide: 3500);
      px.onWhite();
      // As if it was on a page as wide (or high) as A4.
      final s = px.width > px.height ? 841.89 : 595.28;
      final page = PageMarks(s, s * px.height / px.width);
      pages.add(page);
      await picture(page, encodeJpeg(px, quality: 90, gray: px.gray));
    } else {
      final own = await asPdf(PartHost(host, 0, .3), f);
      warnings.addAll(own.warnings);
      var it = PdfReader(own.bytes);
      if (it.notes.adobeOnly) warnings.add(adobeOnlyWarning);
      if (it.notes.lost > 0) warnings.add(lostPagesWarning);
      var bytes = own.bytes;
      if (it.notes.drawnOver) {
        // What was filled in becomes part of the page.
        bytes = buildPdf([
          for (var i = 0; i < it.pages.length; i++) PdfPageSource(it, i),
        ], flat: true);
        it = PdfReader(bytes);
      }
      pdf = it;
      final draws = drawer = PageDrawer(host, bytes, it);
      final reader = PageReader(it, ink);
      final n = it.pages.length;
      for (var i = 0; i < n; i++) {
        host.progress(.3 + .5 * i / n, 'Page ${i + 1} of $n');
        final page = await ink.ready(() => reader.page(i));
        pages.add(page);
        if (page.needsReading) {
          final scale = math.min(
            250 / 72,
            math.sqrt(9e6 / (page.width * page.height)),
          );
          final px = await draws.draw(i, scale);
          await picture(page, encodeJpeg(px, quality: 90, gray: px.gray));
        }
      }
    }
    if (read > 0) {
      warnings.add(
        read == pages.length
            ? 'The words were read from a picture. Check names, dates and '
                  'numbers against it.'
            : read == 1
            ? 'One page is a picture: its words were read from it. Check '
                  'names, dates and numbers.'
            : '$read pages are pictures: their words were read from them. '
                  'Check names, dates and numbers.',
      );
    }
    if (unread > 0) {
      warnings.add(
        unread == 1
            ? 'Nothing could be read on one page.'
            : 'Nothing could be read on $unread pages.',
      );
    }
    if (pages.any((p) => p.unknown > 5 && !p.needsReading)) {
      warnings.add(
        'Some letters are in a font that doesn’t say what they are, so they '
        'may be missing.',
      );
    }
    final laid = [for (final p in pages) (p, PageLayout(p).blocks())];
    final text = [
      for (final (p, blocks) in laid)
        [
          textOf(blocks).trimRight(),
          if (p.turned.isNotEmpty) '${p.turned}'.trim(),
        ].where((t) => t.isNotEmpty).join('\n\n'),
    ].join('\n\n').trim();
    if (!word) {
      return ConvertedFile(
        '${f.baseName}.txt',
        utf8.encode(text.replaceAll('\n', '\r\n')),
        text: text.isEmpty ? null : text,
        pages: f.kind.picture ? null : pages.length,
        warnings: warnings,
      );
    }
    final made = <DocxPage>[];
    for (final (i, (p, blocks)) in laid.indexed) {
      host.progress(.8 + .15 * i / laid.length, 'Writing the Word file');
      final pictures = <PictureBlock, Uint8List>{};
      if (pdf != null) {
        Pixels? drawn;
        Iterable<PictureBlock> all(List<Block> l) sync* {
          for (final b in l) {
            if (b is PictureBlock) yield b;
            if (b is TableBlock) {
              for (final c in b.cells) {
                yield* all(c.blocks);
              }
            }
          }
        }

        for (final b in all(blocks)) {
          final bytes = _direct(pdf, b.picture);
          if (bytes != null) {
            pictures[b] = bytes;
            continue;
          }
          // Letters over it would be there twice.
          final over = p.letters
              .where(
                (l) =>
                    l.x > b.picture.left &&
                    l.x < b.picture.left + b.picture.width &&
                    l.y > b.picture.top &&
                    l.y < b.picture.top + b.picture.height,
              )
              .length;
          if (over > 12) continue;
          const scale = 200 / 72;
          drawn ??= await drawer!.draw(
            i,
            math.min(scale, math.sqrt(12e6 / (p.width * p.height))),
          );
          pictures[b] = _cut(drawn, p, b.picture);
        }
      }
      made.add(DocxPage(p.width, p.height, blocks, pictures));
    }
    final drawings = pages.fold(0, (n, p) => n + p.drawings);
    return ConvertedFile(
      '${f.baseName}.docx',
      writeDocx(made, title: f.baseName),
      before: f.bytes.length,
      pages: pages.length,
      text: text.isEmpty ? null : text,
      notes: const [
        'Text, tables and pictures can be changed in Word. The layout is '
            'close, not exact.',
      ],
      warnings: [
        ...warnings,
        if (drawings > 3)
          'Drawn shapes (some logos and charts) aren’t carried over.',
      ],
    );
  }

  /// A photo as it's kept in the PDF, when it's shown just like that.
  static Uint8List? _direct(PdfReader pdf, Placed p) {
    final s = p.stream;
    if (s == null || !p.upright) return null;
    final d = s.dict;
    for (final k in const ['SMask', 'Mask', 'Decode']) {
      if (pdf.resolve(d[k]) != null) return null;
    }
    final (bytes, rest) = pdf.unpackTo(s);
    if (rest.length != 1 || rest.single != 'DCTDecode') return null;
    if (bytes.length > 4000000) return null;
    final facts = JpegFacts.read(bytes);
    if (facts == null || facts.channels == 4) return null;
    final space = pdf.resolve(d['ColorSpace']);
    final kind = space is List && space.isNotEmpty
        ? pdf.resolve(space.first)
        : space;
    if (kind == const PdfName('Separation') ||
        kind == const PdfName('Indexed') ||
        kind == const PdfName('I')) {
      return null;
    }
    return JpegFacts.stripped(bytes);
  }

  static Uint8List _cut(Pixels page, PageMarks p, Placed b) {
    final s = page.width / p.width;
    final l = math.max(0.0, b.left * s), t = math.max(0.0, b.top * s);
    final w = math.min(page.width - l, (b.left + b.width) * s - l);
    final h = math.min(page.height - t, (b.top + b.height) * s - t);
    final px = page.resized(
      math.max(1, w.round()),
      math.max(1, h.round()),
      left: l,
      top: t,
      fromW: math.max(1, w),
      fromH: math.max(1, h),
    );
    return encodeJpeg(px, quality: 90, gray: px.gray);
  }
}
