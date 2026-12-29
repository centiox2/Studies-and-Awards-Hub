import 'dart:math' as math;
import 'dart:typed_data';

import 'convert_host.dart';
import 'converter_jobs.dart';
import 'converter_problem.dart';
import 'ink.dart';
import 'pdf_crypt.dart';
import 'pdf_objects.dart';
import 'pdf_pages.dart';
import 'pdf_reader.dart';
import 'pictures.dart';
import 'sheet/sheet_job.dart';
import 'word/word_job.dart';
import 'word/word_ops.dart';
import 'word/word_pdf.dart';
import 'word/zip_parts.dart';

/// Any file here as a PDF: itself, or made into one.
Future<({Uint8List bytes, List<String> warnings})> asPdf(
  ConvertHost host,
  SourceFile f,
) async {
  if (f.kind == FileKind.pdf) {
    return (bytes: f.read(), warnings: const <String>[]);
  }
  final ConvertJob job = f.kind == FileKind.word
      ? WordJob([f])
      : f.kind.table
      ? SheetJob([f])
      : BuildPdfJob(
          [f],
          [
            (f.baseName, const [PageChoice(0)]),
          ],
        );
  final made = (await job.run(host)).single;
  return (bytes: made.bytes, warnings: made.warnings);
}

/// Does [one] for each file, each with its part of the progress.
Future<List<ConvertedFile>> _each(
  ConvertHost host,
  List<SourceFile> files,
  Future<ConvertedFile> Function(ConvertHost host, SourceFile f) one,
) async => [
  for (final (i, f) in files.indexed)
    await one(
      files.length == 1
          ? host
          : PartHost(host, i / files.length, (i + 1) / files.length, f.name),
      f,
    ),
];

/// A password put on files, or taken off PDFs opened with theirs.
class PasswordJob extends ConvertJob {
  const PasswordJob(this.files, this.password);

  final List<SourceFile> files;

  /// Null: taken off.
  final String? password;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) =>
      _each(host, files, (host, f) async {
        final own = await asPdf(PartHost(host, 0, .6), f);
        host.progress(.7, password == null ? 'Unlocking' : 'Locking');
        final pdf = PdfReader(own.bytes);
        final word = password;
        return ConvertedFile(
          '${f.baseName}${word == null ? ' (no password)' : ' (locked)'}.pdf',
          rewritePdf(pdf, lock: word == null ? null : PdfLock(word)),
          before: f.bytes.length,
          pages: pdf.pages.length,
          password: word,
          notes: [
            if (word == null)
              'Anyone can open it now.'
            else
              'It asks for the password each time it’s opened. Send the '
                  'password another way than the file.',
          ],
          warnings: [
            ...own.warnings,
            if (word != null)
              'Nobody can get in without the password, also not here. Keep '
                  'the original.',
            if (pdf.notes.signed) signedWarning,
          ],
        );
      });
}

/// Where a stamp or number goes.
enum InkPlace {
  topLeft('Top left'),
  topRight('Top right'),
  bottomLeft('Bottom left'),
  bottomCentre('Bottom middle'),
  bottomRight('Bottom right'),
  across('Large, across the page');

  const InkPlace(this.label);
  final String label;
}

/// How page numbers are written.
enum NumberWay {
  plain('1'),
  of('1 of 9'),
  page('Page 1 of 9');

  const NumberWay(this.label);
  final String label;

  String text(int n, int all) => switch (this) {
    plain => '$n',
    of => '$n of $all',
    page => 'Page $n of $all',
  };
}

/// Page numbers and a stamp, on every page or the first.
class StampJob extends ConvertJob {
  const StampJob(
    this.files, {
    this.numbers,
    this.numberPlace = InkPlace.bottomCentre,
    this.from = 1,
    this.stamp = '',
    this.under = '',
    this.color = 0xb3261e,
    this.place = InkPlace.topRight,
    this.firstOnly = false,
  });

  final List<SourceFile> files;
  final NumberWay? numbers;
  final InkPlace numberPlace;

  /// What the first page is numbered.
  final int from;

  /// "CERTIFIED COPY", and a smaller line under it ("Office, 3 May 2027").
  final String stamp;
  final String under;
  final int color;
  final InkPlace place;

  /// The stamp on the first page only.
  final bool firstOnly;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) =>
      _each(host, files, (host, f) async {
        final own = await asPdf(PartHost(host, 0, .4), f);
        final pdf = PdfReader(own.bytes);
        final out = PdfDocumentWriter();
        final ink = Ink(host);
        final writer = WordPdf(host, HeldParts(), into: out);
        final n = pdf.pages.length;
        final pages = <PageSource>[];
        for (final (i, p) in pdf.pages.indexed) {
          host.progress(.4 + .5 * i / n, 'Page ${i + 1} of $n');
          final ops = await ink.ready(
            () => [
              if (stamp.trim().isNotEmpty && (i == 0 || !firstOnly))
                ...stampOps(
                  ink,
                  p.width,
                  p.height,
                  stamp.trim(),
                  under.trim(),
                  place,
                  color,
                ),
              if (numbers case final way?)
                ..._number(
                  ink,
                  p.width,
                  p.height,
                  way.text(from + i, from + n - 1),
                ),
            ],
          );
          pages.add(
            PdfPageSource(
              pdf,
              i,
              ink: ops.isEmpty
                  ? null
                  : await writer.drawing(ops, p.width, p.height),
            ),
          );
        }
        writer.finish();
        host.progress(.95, 'Writing the PDF');
        final bytes = buildPdf(pages, title: f.baseName, into: out);
        return ConvertedFile(
          '${f.baseName} (${stamp.trim().isEmpty ? 'numbered' : 'stamped'})'
          '.pdf',
          bytes,
          before: f.bytes.length,
          pages: n,
          warnings: [
            ...own.warnings,
            if (pdf.notes.adobeOnly) adobeOnlyWarning,
            if (pdf.notes.signed) signedWarning,
            if (pdf.notes.lost > 0) lostPagesWarning,
          ],
        );
      });

  List<Op> _number(Ink ink, double w, double h, String text) {
    final size = (math.min(w, h) / 60).clamp(7.0, 14.0);
    final line = ink.line(text, size, color: 0x333333);
    final m = math.min(w, h) * .045;
    final x = switch (numberPlace) {
      InkPlace.topLeft || InkPlace.bottomLeft => m,
      InkPlace.topRight || InkPlace.bottomRight => w - m - line.width,
      _ => (w - line.width) / 2,
    };
    final top =
        numberPlace == InkPlace.topLeft || numberPlace == InkPlace.topRight;
    return line.at(x, top ? m * .7 + size : h - m * .7, color: 0x333333);
  }
}

/// A rubber stamp, on a page of [w] x [h].
List<Op> stampOps(
  Ink ink,
  double w,
  double h,
  String text,
  String under,
  InkPlace place,
  int color,
) {
  final short = math.min(w, h);
  if (place == InkPlace.across) {
    // From corner to corner, as wide as the page has room for.
    final angle = math.atan2(h, w);
    final one = ink.line(text.toUpperCase(), 100, bold: true, color: color);
    final room = math.sqrt(w * w + h * h) * .68;
    final size = math.min(100 * room / math.max(1, one.width), short * .22);
    final big = ink.line(text.toUpperCase(), size, bold: true, color: color);
    final small = under.isEmpty
        ? null
        : ink.line(under, size * .28, color: color);
    return [
      FadeOp(.2, [
        TurnOp(w / 2, h / 2, -angle * 180 / math.pi, [
          ...big.at(-big.width / 2, size * .35, color: color),
          if (small != null)
            ...small.at(-small.width / 2, size * .82, color: color),
        ]),
      ]),
    ];
  }
  var size = short / 34;
  var line = ink.line(text.toUpperCase(), size, bold: true, color: color);
  final most = w * .6;
  if (line.width > most) {
    size *= most / line.width;
    line = ink.line(text.toUpperCase(), size, bold: true, color: color);
  }
  var low = size * .62;
  var small = under.isEmpty ? null : ink.line(under, low, color: color);
  if (small != null && small.width > most) {
    low *= most / small.width;
    small = ink.line(under, low, color: color);
  }
  final padX = size * .85, padY = size * .6;
  final width = math.max(line.width, small?.width ?? 0) + 2 * padX;
  final height =
      size * .78 + 2 * padY + (small == null ? 0 : low * .78 + size * .42);
  final m = short * .04;
  final x = switch (place) {
    InkPlace.topLeft || InkPlace.bottomLeft => m,
    InkPlace.bottomCentre => (w - width) / 2,
    _ => w - m - width,
  };
  final y = place == InkPlace.topLeft || place == InkPlace.topRight
      ? m
      : h - m - height;
  final first = y + padY + size * .76;
  return [
    // White behind it, so it reads over a page's own writing.
    FadeOp(.8, [ShapeOp(x, y, width, height, 'roundRect', fill: 0xffffff)]),
    ShapeOp(
      x,
      y,
      width,
      height,
      'roundRect',
      line: color,
      lineWidth: size * .13,
    ),
    ShapeOp(
      x + size * .2,
      y + size * .2,
      width - size * .4,
      height - size * .4,
      'roundRect',
      line: color,
      lineWidth: size * .04,
    ),
    ...line.at(x + (width - line.width) / 2, first, color: color),
    if (small != null)
      ...small.at(
        x + (width - small.width) / 2,
        first + size * .42 + low * .78,
        color: color,
      ),
  ];
}

/// The bytes of a PDF opened with [password], as if it never had one.
Uint8List unlockPdf((Uint8List, String) of) {
  final (bytes, password) = of;
  if (password.isEmpty) throw const PdfPasswordProblem();
  return rewritePdf(PdfReader(bytes, password: password));
}
