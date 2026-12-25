import 'dart:math' as math;
import 'dart:typed_data';

import 'convert_host.dart';
import 'converter_problem.dart';
import 'jpeg.dart';
import 'pdf_objects.dart';
import 'pdf_pages.dart';
import 'pdf_reader.dart';

/// How a file got under its limit.
enum ShrinkWay {
  /// Already small enough.
  none,

  /// Only repacked: nothing looks different.
  tidied,

  /// The pictures in it were made smaller; text is untouched.
  pictures,

  /// Its pages became pictures: text can't be selected or searched.
  flattened,
}

class ShrinkResult {
  const ShrinkResult(this.bytes, this.way, {required this.fits});
  final Uint8List bytes;
  final ShrinkWay way;

  /// Under the limit asked for.
  final bool fits;
}

/// Steps from hardly visible to plainly smaller: dots an inch, quality.
const _pictureSteps = [
  (220, 86),
  (200, 80),
  (175, 74),
  (150, 70),
  (130, 63),
  (112, 56),
  (96, 50),
  (80, 42),
  (66, 34),
];

const _pageSteps = [
  (180, 74),
  (160, 68),
  (144, 62),
  (128, 56),
  (112, 50),
  (98, 44),
  (84, 38),
  (72, 32),
];

/// Makes the PDF [data] at most [limit] bytes, losing as little as possible:
/// repacking first, then smaller pictures, and only then (when [flatten])
/// turning pages into pictures. If it can't, the smallest it got to.
Future<ShrinkResult> shrinkPdf(
  ConvertHost host,
  Uint8List data,
  int limit, {
  bool flatten = true,
}) async {
  if (data.length <= limit) {
    return ShrinkResult(data, ShrinkWay.none, fits: true);
  }
  host.progress(.02, 'Reading the PDF');
  final pdf = PdfReader(data);
  final tidy = rewritePdf(pdf);
  if (tidy.length <= limit) {
    return ShrinkResult(tidy, ShrinkWay.tidied, fits: true);
  }
  var best = tidy.length < data.length ? tidy : data;
  var bestWay = tidy.length < data.length ? ShrinkWay.tidied : ShrinkWay.none;

  final pictures = _findPictures(pdf);
  final most = pictures.fold(0, (sum, p) => sum + p.stream.raw.length);
  // Worth trying only if the pictures are what makes it big.
  final canFit = tidy.length - most < limit;
  final share = flatten ? .5 : .95;
  if (pictures.isNotEmpty) {
    var round = 0;
    Future<Uint8List> at(int step) async {
      final (dpi, quality) = _pictureSteps[step];
      final small = <int, PdfStreamObject>{};
      for (var i = 0; i < pictures.length; i++) {
        host.progress(
          math.min(
            share,
            .05 + (share - .05) * (round + i / pictures.length) / 4,
          ),
          'Making the pictures smaller',
        );
        final s = await _smaller(host, pdf, pictures[i], dpi, quality);
        if (s != null) small[pictures[i].number] = s;
      }
      round++;
      return rewritePdf(pdf, change: (n, o) => small[n]);
    }

    final (bytes, fits) = await _firstThatFits(
      _pictureSteps.length,
      limit,
      at,
      // Even the smallest can't: one look at the lightest is enough.
      only: canFit ? null : (flatten ? null : _pictureSteps.length - 1),
      skip: !canFit && flatten,
    );
    if (bytes != null && bytes.length < best.length) {
      best = bytes;
      bestWay = ShrinkWay.pictures;
    }
    if (fits) return ShrinkResult(best, bestWay, fits: true);
  }
  if (!flatten) return ShrinkResult(best, bestWay, fits: false);

  final drawer = PageDrawer(host, data, pdf);
  final pages = pdf.pages;
  var round = 0;
  final (bytes, fits) = await _firstThatFits(_pageSteps.length, limit, (
    step,
  ) async {
    final (dpi, quality) = _pageSteps[step];
    final out = <PageSource>[];
    for (var i = 0; i < pages.length; i++) {
      host.progress(
        math.min(.95, .5 + .45 * (round + i / pages.length) / 4),
        'Turning pages into pictures',
      );
      final p = pages[i];
      out.add(await _pageAsPicture(drawer, i, p.width, p.height, dpi, quality));
    }
    round++;
    return buildPdf(out);
  });
  if (bytes != null && bytes.length < best.length) {
    best = bytes;
    bestWay = ShrinkWay.flattened;
  }
  return ShrinkResult(best, bestWay, fits: fits);
}

/// Has pages of a PDF drawn. Of a big one, only the page itself is handed
/// over: the system copies what it's given several times over.
class PageDrawer {
  PageDrawer(this.host, this.data, this.pdf);

  final ConvertHost host;
  final Uint8List data;
  final PdfReader pdf;
  int? _whole;
  late bool _apart = data.length > 3000000 && pdf.pages.length > 1;

  Future<Pixels> draw(int page, double scale) async {
    if (_apart) {
      Uint8List? one;
      try {
        one = buildPdf([PdfPageSource(pdf, page)]);
      } catch (_) {
        // The whole file, then.
      }
      if (one != null && one.length < data.length ~/ 2) {
        _whole = null; // Only the last one opened is kept.
        return host.render(await host.openPdf(one), 0, scale);
      }
      // Its pages share everything.
      _apart = false;
    }
    return host.render(_whole ??= await host.openPdf(data), page, scale);
  }
}

/// Page [index] drawn as a JPEG page of the same size.
Future<JpegPageSource> _pageAsPicture(
  PageDrawer drawer,
  int index,
  double width,
  double height,
  int dpi,
  int quality,
) async {
  // A poster-sized page mustn't fill the memory.
  final scale = math.min(dpi / 72, math.sqrt(12e6 / (width * height)));
  final px = await drawer.draw(index, scale);
  final gray = px.gray;
  return JpegPageSource(
    jpeg: encodeJpeg(px, quality: quality, gray: gray),
    pixelWidth: px.width,
    pixelHeight: px.height,
    gray: gray,
    width: width,
    height: height,
  );
}

/// The best of [steps] (0 looks best) that's within [limit], trying few of
/// them; otherwise the smallest.
Future<(Uint8List?, bool)> _firstThatFits(
  int steps,
  int limit,
  Future<Uint8List> Function(int step) make, {
  int? only,
  bool skip = false,
}) async {
  if (skip) return (null, false);
  if (only != null) {
    final b = await make(only);
    return (b, b.length <= limit);
  }
  Uint8List? good, small;
  var low = 0, high = steps - 1;
  while (low <= high) {
    final mid = (low + high) ~/ 2;
    final b = await make(mid);
    if (b.length <= limit) {
      good = b;
      high = mid - 1;
    } else {
      if (small == null || b.length < small.length) small = b;
      low = mid + 1;
    }
  }
  return good != null ? (good, true) : (small, false);
}

class _Picture {
  _Picture(this.number, this.stream, this.width, this.height, this.inches);
  final int number;
  final PdfStreamObject stream;
  final int width;
  final int height;

  /// The longer side as it's shown at its largest.
  final double inches;
}

/// The pictures in [pdf] worth making smaller, and how big each is shown.
List<_Picture> _findPictures(PdfReader pdf) {
  final shown = <int, double>{};
  final streams = <int, PdfStreamObject>{};
  for (final page in pdf.pages) {
    final most = math.max(page.width, page.height) / 72;
    final walk = _ImageWalk(pdf, (ref, side) {
      final o = pdf.load(ref.number);
      if (o is! PdfStreamObject) return;
      streams[ref.number] = o;
      final inches = math.min(math.max(side / 72, .2), math.max(most, .2));
      shown[ref.number] = math.max(shown[ref.number] ?? 0, inches);
    });
    try {
      walk.page(page);
    } on ConverterProblem {
      rethrow;
    } catch (_) {
      // An odd page: the pictures not seen yet stay as they are.
    }
  }
  final out = <_Picture>[];
  streams.forEach((n, s) {
    if (s.raw.length < 12000) return;
    final w = pdf.resolve(s.dict['Width'] ?? s.dict['W']);
    final h = pdf.resolve(s.dict['Height'] ?? s.dict['H']);
    if (w is! int || h is! int || w < 16 || h < 16) return;
    if (w * h > ConverterLimits.pixels) return;
    if (pdf.resolve(s.dict['ImageMask']) == true) return;
    // Pixels of one colour are see-through: a blurred edge would show.
    if (pdf.resolve(s.dict['Mask']) is List) return;
    out.add(_Picture(n, s, w, h, shown[n]!));
  });
  return out;
}

/// [p] at [dpi] and [quality], or null when that isn't smaller (or it's a
/// kind that's best left alone).
Future<PdfStreamObject?> _smaller(
  ConvertHost host,
  PdfReader pdf,
  _Picture p,
  int dpi,
  int quality,
) async {
  final Pixels px;
  final side = math.max(p.width, p.height);
  final most = math.min(side, math.max(32, (p.inches * dpi).round()));
  final (bytes, rest) = pdf.unpackTo(p.stream);
  if (rest.length == 1 && rest.single == 'DCTDecode') {
    final facts = JpegFacts.read(bytes);
    if (facts == null || (facts.channels != 1 && facts.channels != 3)) {
      return null;
    }
    // Ink (Separation) and palettes aren't what they look like by themselves.
    final space = pdf.resolve(p.stream.dict['ColorSpace']);
    if (_channelsOf(pdf, space) != facts.channels) return null;
    final decode = pdf.resolve(p.stream.dict['Decode']);
    if (decode is List && !_plainDecode(decode)) return null;
    try {
      px = await host.decode(JpegFacts.stripped(bytes), maxSide: most);
    } on ConverterProblem {
      return null;
    }
  } else if (rest.isEmpty) {
    final raw = _rawPicture(pdf, p, bytes);
    if (raw == null) return null;
    final f = most / side;
    px = f >= 1
        ? raw
        : raw.resized(
            math.max(1, (p.width * f).round()),
            math.max(1, (p.height * f).round()),
          );
  } else {
    return null; // Fax and JPEG 2000 scans: already small.
  }
  final gray = px.gray;
  final jpeg = encodeJpeg(px, quality: quality, gray: gray);
  if (jpeg.length >= p.stream.raw.length * .95) return null;
  return PdfStreamObject(
    {...p.stream.dict}
      ..remove('Length')
      ..remove('DecodeParms')
      ..remove('DP')
      ..remove('Decode')
      ..remove('Intent')
      ..['Width'] = px.width
      ..['Height'] = px.height
      ..['BitsPerComponent'] = 8
      ..['ColorSpace'] = PdfName(gray ? 'DeviceGray' : 'DeviceRGB')
      ..['Filter'] = const PdfName('DCTDecode'),
    jpeg,
  );
}

bool _plainDecode(List<Object?> d) {
  for (var i = 0; i + 1 < d.length; i += 2) {
    if (d[i] != 0 || d[i + 1] != 1) return false;
  }
  return true;
}

/// An unpacked picture's pixels, for the common kinds: 8 bits of grey or
/// colour, or numbers into a palette.
Pixels? _rawPicture(PdfReader pdf, _Picture p, Uint8List d) {
  final depth = pdf.resolve(
    p.stream.dict['BitsPerComponent'] ?? p.stream.dict['BPC'],
  );
  if (depth is! int || depth == 1 || depth == 16) return null;
  final decode = pdf.resolve(p.stream.dict['Decode']);
  if (decode is List && !_plainDecode(decode)) return null;
  var space = pdf.resolve(p.stream.dict['ColorSpace'] ?? p.stream.dict['CS']);
  Uint8List? palette;
  int? channels;
  if (space is List && space.length >= 4) {
    final kind = pdf.resolve(space.first);
    if (kind == const PdfName('Indexed') || kind == const PdfName('I')) {
      final table = pdf.resolve(space[3]);
      palette = table is PdfText
          ? table.bytes
          : table is PdfStreamObject
          ? pdf.unpack(table)
          : null;
      if (palette == null) return null;
      channels = 1;
      space = pdf.resolve(space[1]);
    }
  }
  final base = _channelsOf(pdf, space);
  if (base == null) return null;
  channels ??= base;
  if (depth != 8 && channels != 1) return null;
  final row = (p.width * channels * depth + 7) ~/ 8;
  if (d.length < row * p.height) return null;
  final out = Uint8List(p.width * p.height * 4);
  var o = 0;
  final most = (1 << depth) - 1;
  for (var y = 0; y < p.height; y++) {
    final from = y * row;
    for (var x = 0; x < p.width; x++) {
      int r, g, b;
      if (channels == 3) {
        final i = from + x * 3;
        r = d[i];
        g = d[i + 1];
        b = d[i + 2];
      } else {
        final bit = x * depth;
        final v = (d[from + (bit >> 3)] >> (8 - depth - (bit & 7))) & most;
        if (palette != null) {
          final i = v * base;
          if (i + base > palette.length) {
            r = g = b = 0;
          } else {
            r = palette[i];
            g = base == 3 ? palette[i + 1] : r;
            b = base == 3 ? palette[i + 2] : r;
          }
        } else {
          r = g = b = v * 255 ~/ most;
        }
      }
      out[o] = r;
      out[o + 1] = g;
      out[o + 2] = b;
      out[o + 3] = 255;
      o += 4;
    }
  }
  return Pixels(p.width, p.height, out);
}

int? _channelsOf(PdfReader pdf, Object? space) {
  if (space is PdfName) {
    return switch (space.value) {
      'DeviceRGB' || 'RGB' => 3,
      'DeviceGray' || 'G' => 1,
      _ => null,
    };
  }
  if (space is List && space.isNotEmpty) {
    final kind = pdf.resolve(space.first);
    if (kind == const PdfName('CalRGB')) return 3;
    if (kind == const PdfName('CalGray')) return 1;
    if (kind == const PdfName('ICCBased') && space.length > 1) {
      final n = pdf.resolve(pdf.dictOf(space[1])?['N']);
      return n == 3 || n == 1 ? n! as int : null;
    }
    if (space.length == 1) return _channelsOf(pdf, kind);
  }
  return null;
}

/// Follows a page's drawing to see how large each picture is put on it.
class _ImageWalk {
  _ImageWalk(this.pdf, this.found);

  final PdfReader pdf;
  final void Function(PdfRef image, double longSide) found;
  int _steps = 0;

  void page(PdfPageInfo page) {
    final c = pdf.resolve(page.dict['Contents']);
    final parts = BytesBuilder();
    for (final s in c is List ? c : [c]) {
      final o = pdf.resolve(s);
      if (o is! PdfStreamObject) continue;
      parts
        ..add(pdf.unpack(o) ?? Uint8List(0))
        ..addByte(10);
    }
    _run(
      parts.takeBytes(),
      pdf.dictOf(page.dict['Resources']) ?? const {},
      const [1, 0, 0, 1, 0, 0],
      0,
    );
    // A picture named but not seen drawn (by a pattern, say).
    final all = pdf.dictOf(pdf.dictOf(page.dict['Resources'])?['XObject']);
    for (final x in all?.values ?? const <Object?>[]) {
      if (x is PdfRef && !_seen.contains(x.number) && _isImage(x)) {
        found(x, math.max(page.width, page.height));
      }
    }
  }

  final _seen = <int>{};
  bool _isImage(Object? x) =>
      pdf.dictOf(x)?['Subtype'] == const PdfName('Image');

  static List<double> _times(List<double> a, List<double> b) => [
    a[0] * b[0] + a[1] * b[2],
    a[0] * b[1] + a[1] * b[3],
    a[2] * b[0] + a[3] * b[2],
    a[2] * b[1] + a[3] * b[3],
    a[4] * b[0] + a[5] * b[2] + b[4],
    a[4] * b[1] + a[5] * b[3] + b[5],
  ];

  void _run(
    Uint8List content,
    PdfDictMap resources,
    List<double> start,
    int depth,
  ) {
    final objects = pdf.dictOf(resources['XObject']) ?? const {};
    var now = start;
    final saved = <List<double>>[];
    final args = <Object?>[];
    final lexer = PdfLexer(content);
    while (true) {
      lexer.skipSpace();
      if (lexer.atEnd || _steps++ > 3000000) return;
      final o = lexer.object();
      if (o is! PdfWord) {
        if (args.length < 40) args.add(o);
        continue;
      }
      switch (o.word) {
        case 'q':
          saved.add(now);
        case 'Q':
          if (saved.isNotEmpty) now = saved.removeLast();
        case 'cm':
          if (args.length >= 6 && args.every((a) => a is num)) {
            now = _times([
              for (final a in args.skip(args.length - 6))
                (a! as num).toDouble(),
            ], now);
          }
        case 'Do':
          final name = args.lastOrNull;
          final x = name is PdfName ? objects[name.value] : null;
          if (x is PdfRef) {
            final d = pdf.dictOf(x);
            if (_isImage(x)) {
              _seen.add(x.number);
              final w = math.sqrt(now[0] * now[0] + now[1] * now[1]);
              final h = math.sqrt(now[2] * now[2] + now[3] * now[3]);
              found(x, math.max(w, h));
            } else if (d?['Subtype'] == const PdfName('Form') && depth < 4) {
              final form = pdf.resolve(x);
              final m = pdf.resolve(d!['Matrix']);
              if (form is PdfStreamObject) {
                _run(
                  pdf.unpack(form) ?? Uint8List(0),
                  pdf.dictOf(d['Resources']) ?? resources,
                  m is List && m.length == 6 && m.every((v) => v is num)
                      ? _times([for (final v in m) (v! as num).toDouble()], now)
                      : now,
                  depth + 1,
                );
              }
            }
          }
        case 'BI':
          // A small picture written in the page: skip to its end.
          var i = lexer.pos;
          while (i + 3 < content.length &&
              !(PdfLexer.isSpace(content[i]) &&
                  content[i + 1] == 0x45 &&
                  content[i + 2] == 0x49 &&
                  PdfLexer.isSpace(content[i + 3]))) {
            i++;
          }
          lexer.pos = math.min(content.length, i + 3);
      }
      args.clear();
    }
  }
}

/// A photo as a JPEG of at most [limit] bytes: a little less quality first,
/// then smaller. Below [smallest] pixels a side it stops trying.
ShrinkResult shrinkPicture(
  Pixels px,
  int limit, {
  int smallest = 320,
  void Function(double done)? onProgress,
}) {
  final gray = px.gray;
  Uint8List? last;
  var step = 0;
  final side = math.max(px.width, px.height);
  for (final part in const [1.0, .8, .64, .5, .4, .3, .22, .16]) {
    if (part < 1 && side * part < smallest) break;
    onProgress?.call(step++ / 8);
    final p = part == 1
        ? px
        : px.resized(
            math.max(1, (px.width * part).round()),
            math.max(1, (px.height * part).round()),
          );
    // Would even the lowest quality at this size do?
    final low = encodeJpeg(p, quality: 55, gray: gray);
    last = low;
    if (low.length > limit) continue;
    var good = low;
    var from = 56, to = 92;
    while (from <= to) {
      final q = (from + to) ~/ 2;
      final b = encodeJpeg(p, quality: q, gray: gray);
      if (b.length <= limit) {
        good = b;
        from = q + 1;
      } else {
        to = q - 1;
      }
    }
    return ShrinkResult(good, ShrinkWay.pictures, fits: true);
  }
  return ShrinkResult(last!, ShrinkWay.pictures, fits: false);
}
