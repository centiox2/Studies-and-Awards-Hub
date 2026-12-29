import 'dart:math' as math;
import 'dart:typed_data';

import '../convert_host.dart';
import '../converter_jobs.dart';
import '../converter_problem.dart';
import '../ink.dart';
import '../jpeg.dart';
import '../text_line.dart';
import '../word/word_ops.dart';
import '../word/word_pdf.dart';
import '../word/zip_parts.dart';
import 'clean_page.dart';
import 'page_finder.dart';

/// Photos of papers as a scanner would give them: cut to the page, straight,
/// on white paper, and with words that can be searched.
class ScanJob extends ConvertJob {
  const ScanJob(
    this.files, {
    required this.name,
    this.corners = const {},
    this.turns = const {},
    this.look = PageLook.colour,
    this.pictures = false,
    this.twoSides = false,
    this.searchable = true,
    this.room = 400 * 1000 * 1000,
  });

  final List<SourceFile> files;
  final String name;

  /// Per file: where the page is in the picture as it's turned. Looked for
  /// when it isn't given.
  final Map<int, PageCorners> corners;
  final Map<int, int> turns;
  final PageLook look;

  /// A JPG of each page instead of one PDF.
  final bool pictures;

  /// Two to a page, one under the other: both sides of an ID card.
  final bool twoSides;

  /// The words are read, and put unseen over the page.
  final bool searchable;

  /// How many bytes of new files may be held at once.
  final int room;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) async {
    final made = <({Uint8List jpeg, int width, int height})>[];
    var held = 0, before = 0;
    for (final (i, f) in files.indexed) {
      final share = pictures || !searchable ? .9 : .65;
      host.progress(
        share * i / files.length,
        files.length == 1
            ? 'Cleaning the page'
            : 'Cleaning page ${i + 1} of ${files.length}',
      );
      final bytes = f.read();
      before += bytes.length;
      final page = await _page(host, bytes, corners[i], turns[i] ?? 0);
      final gray = page.gray;
      final jpeg = encodeJpeg(
        page,
        quality: look == PageLook.asIs ? 88 : 82,
        gray: gray,
        dpi: 300,
      );
      held += jpeg.length;
      if (held > room && files.length > 1) {
        throw const ConverterProblem(
          'These pages together are more than fits in memory at once. Do '
          'fewer at a time.',
        );
      }
      made.add((jpeg: jpeg, width: page.width, height: page.height));
    }
    if (pictures) {
      final digits = '${made.length}'.length;
      return [
        for (final (i, p) in made.indexed)
          ConvertedFile(
            made.length == 1
                ? '$name.jpg'
                : '$name - page ${'${i + 1}'.padLeft(digits, '0')}.jpg',
            p.jpeg,
            before: files[i].bytes.length,
            width: p.width,
            height: p.height,
          ),
      ];
    }
    final said = <int, List<ReadLine>>{};
    var unread = false;
    if (searchable) {
      const some = 6;
      for (var i = 0; i < made.length; i += some) {
        host.progress(.65 + .2 * i / made.length, 'Reading the words');
        final part = made.sublist(i, math.min(made.length, i + some));
        try {
          final lines = await host.read([for (final p in part) p.jpeg]);
          for (final (k, l) in lines.indexed) {
            said[i + k] = l;
          }
        } on ConverterProblem {
          // The scan itself is what matters.
          unread = true;
          break;
        }
      }
    }
    final ink = Ink(host);
    final parts = HeldParts();
    final pages = <WordPage>[];
    if (twoSides && made.length > 1) {
      for (var i = 0; i < made.length; i += 2) {
        final page = WordPage(PagePaper.a4.width, PagePaper.a4.height);
        pages.add(page);
        final both = made.sublist(i, math.min(made.length, i + 2));
        final tall = page.height / 2;
        for (final (k, p) in both.indexed) {
          // As large as an ID card copied at one and a half times its size.
          final fit = math.min(364 / p.width, (tall - 60) / p.height);
          final w = p.width * fit, h = p.height * fit;
          await _put(
            page,
            ink,
            parts,
            'p${i + k}',
            p.jpeg,
            said[i + k] ?? const [],
            (page.width - w) / 2,
            tall * k + (tall - h) / 2,
            w,
            h,
          );
        }
      }
    } else {
      for (final (i, p) in made.indexed) {
        final (w, h) = paperFor(p.width, p.height);
        final page = WordPage(w, h);
        pages.add(page);
        await _put(
          page,
          ink,
          parts,
          'p$i',
          p.jpeg,
          said[i] ?? const [],
          0,
          0,
          w,
          h,
        );
      }
    }
    host.progress(.9, 'Writing the PDF');
    final bytes = await WordPdf(host, parts).write(pages, title: name);
    return [
      ConvertedFile(
        '$name.pdf',
        bytes,
        before: before,
        pages: pages.length,
        text: _text(said),
        notes: [
          if (said.values.any((l) => l.isNotEmpty))
            'Its words can be searched and copied.',
        ],
        warnings: [
          if (unread) 'Its words couldn’t be read, so it can’t be searched.',
        ],
      ),
    ];
  }

  String? _text(Map<int, List<ReadLine>> said) {
    final all = [
      for (final l in said.values)
        if (l.isNotEmpty) l.map((x) => x.text).join('\n'),
    ].join('\n\n');
    return all.isEmpty ? null : all;
  }

  Future<Pixels> _page(
    ConvertHost host,
    Uint8List bytes,
    PageCorners? where,
    int turn,
  ) async {
    var photo = await host.decode(bytes, maxSide: 4600);
    photo.onWhite();
    if (turn % 360 != 0) photo = photo.turned(turn);
    final at = where ?? findPage(photo) ?? PageCorners.whole;
    final (w, h) = pageSize(photo.width, photo.height, at);
    final flat = at.isWhole
        ? photo.resized(w, h)
        : flatten(photo, at, w, h);
    return cleaned(flat, look);
  }

  static Future<void> _put(
    WordPage page,
    Ink ink,
    HeldParts parts,
    String part,
    Uint8List jpeg,
    List<ReadLine> lines,
    double x,
    double y,
    double w,
    double h,
  ) async {
    parts.parts[part] = jpeg;
    page.back.add(PictureOp(x, y, w, h, part));
    if (lines.isEmpty) return;
    page.main.addAll(await ink.ready(() => unseen(ink, lines, x, y, w, h)));
  }
}

/// [lines] written unseen over the picture they're in, letter over letter.
List<Op> unseen(
  Ink ink,
  List<ReadLine> lines,
  double x,
  double y,
  double w,
  double h,
) {
  final out = <Op>[];
  for (final l in lines) {
    final text = l.text.trim();
    final wide = l.width * w, tall = l.height * h;
    // Written up the side: its box says nothing about its letters.
    if (text.isEmpty || wide <= 1 || tall <= 1 || tall > wide * 3) continue;
    final size = (tall * .85).clamp(2.0, 200.0);
    final line = ink.line(text, size);
    if (line.width <= 0) continue;
    final stretch = wide / line.width;
    var at = x + l.left * w;
    final foot = y + (l.top + l.height * .8) * h;
    for (final c in line.chunks) {
      final face = c.face;
      if (face != null) {
        out.add(
          TextOp(
            at,
            foot,
            face,
            c.size,
            c.glyphs,
            [for (final v in c.widths) v * stretch],
            c.text,
            0,
            scale: stretch,
            hidden: true,
          ),
        );
      }
      at += c.width * stretch;
    }
  }
  return out;
}

/// The paper a page of this shape is on, in points.
(double, double) paperFor(int width, int height) {
  final shape = math.max(width, height) / math.min(width, height);
  var long = 841.89, short = long / shape;
  if ((shape - 1.4142).abs() < .05) {
    short = 595.28;
  } else if ((shape - 1.2941).abs() < .02) {
    long = 792;
    short = 612;
  } else if (short > 595.28) {
    // Squarer than A4: no wider than A4 is.
    long = 595.28 * shape;
    short = 595.28;
  }
  return width > height ? (long, short) : (short, long);
}
