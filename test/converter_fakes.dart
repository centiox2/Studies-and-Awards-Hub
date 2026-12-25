// Made-up pictures and PDFs for the file converter's tests, and a host that
// reads pictures as the app does but draws PDF pages as plain grey sheets
// (the page renderer is part of Windows and Android).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:client_tracker/services/converter/app_convert_host.dart';
import 'package:client_tracker/services/converter/convert_host.dart';
import 'package:client_tracker/services/converter/jpeg.dart';
import 'package:client_tracker/services/converter/pdf_objects.dart';
import 'package:client_tracker/services/converter/pdf_reader.dart';

class TestHost implements ConvertHost {
  final _pdfs = <PdfReader>[];

  @override
  Future<Pixels> decode(Uint8List bytes, {int? maxSide}) =>
      decodePicture(bytes, maxSide: maxSide);

  @override
  Future<int> openPdf(Uint8List bytes) async {
    _pdfs.add(PdfReader(bytes));
    return _pdfs.length - 1;
  }

  @override
  Future<Pixels> render(int pdf, int page, double scale) async {
    final p = _pdfs[pdf].pages[page];
    return photo((p.width * scale).floor(), (p.height * scale).floor());
  }

  @override
  Future<(Pixels, double, double, double)> words(
    String text, {
    bool bold = false,
    bool italic = false,
    int color = 0,
  }) => drawWords(text, bold: bold, italic: italic, color: color);

  @override
  void progress(double done, String doing) {}
}

/// A made-up picture: soft colours, shapes, and [noise] like a camera's.
Pixels photo(int w, int h, {bool gray = false, int noise = 0}) {
  final d = Uint8List(w * h * 4);
  final rnd = math.Random(5);
  var o = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final u = x / w, v = y / h;
      final inside = (u - .5) * (u - .5) + (v - .45) * (v - .45) < .06;
      final n = noise == 0 ? 0 : rnd.nextInt(noise) - noise ~/ 2;
      final r = ((inside ? 205 : 90 + 110 * u) + n).round().clamp(0, 255);
      final g = ((inside ? 160 : 120 + 60 * v) + n).round().clamp(0, 255);
      final b = ((inside ? 130 : 180 - 70 * u) + n).round().clamp(0, 255);
      d[o] = r;
      d[o + 1] = gray ? r : g;
      d[o + 2] = gray ? r : b;
      d[o + 3] = 255;
      o += 4;
    }
  }
  return Pixels(w, h, d);
}

/// How far apart two pictures are, on average, of 255.
double difference(Pixels a, Pixels b) {
  var sum = 0;
  for (var i = 0; i < a.rgba.length; i++) {
    sum += (a.rgba[i] - b.rgba[i]).abs();
  }
  return sum / a.rgba.length;
}

/// [jpeg] with what a phone writes in it: how it was held, and a note.
Uint8List withExif(Uint8List jpeg, {int orientation = 1, String place = ''}) {
  final body = BytesBuilder()
    ..add('Exif'.codeUnits)
    ..add(const [0, 0])
    ..add(const [0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1])
    ..add([1, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0])
    ..add(const [0, 0, 0, 0])
    ..add(place.codeUnits);
  final n = body.length + 2;
  return Uint8List.fromList([
    0xff, 0xd8, 0xff, 0xe1, n >> 8, n & 255, //
    ...body.takeBytes(),
    ...jpeg.skip(2),
  ]);
}

/// A PDF whose pages are black and white noise, which can't be packed.
Uint8List stubbornPdf(int pages) {
  final rnd = math.Random(2);
  final out = PdfDocumentWriter();
  final tree = out.reserve();
  final kids = <PdfRef>[];
  for (var i = 0; i < pages; i++) {
    final picture = out.add(
      PdfStreamObject(
        {
          'Subtype': const PdfName('Image'),
          'Width': 1600,
          'Height': 2200,
          'BitsPerComponent': 1,
          'ColorSpace': const PdfName('DeviceGray'),
        },
        Uint8List.fromList([
          for (var k = 0; k < 200 * 2200; k++) rnd.nextInt(256),
        ]),
      ),
    );
    kids.add(
      out.add({
        'Type': const PdfName('Page'),
        'Parent': tree,
        'MediaBox': [0, 0, 595, 842],
        'Resources': {
          'XObject': {'P': picture},
        },
        'Contents': out.add(
          PdfStreamObject(
            {},
            Uint8List.fromList('q 595 0 0 842 0 0 cm /P Do Q'.codeUnits),
          ),
        ),
      }),
    );
  }
  out.set(tree, {'Type': const PdfName('Pages'), 'Kids': kids, 'Count': pages});
  return out.save(out.add({'Type': const PdfName('Catalog'), 'Pages': tree}));
}

/// A page of made-up writing, as the page renderer would draw it.
Pixels sheet(int w, int h, int page) {
  final d = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
  final rnd = math.Random(page);
  void bar(int x, int y, int wide, int high, int shade) {
    for (var v = y; v < y + high && v < h; v++) {
      for (var u = x; u < x + wide && u < w; u++) {
        final o = (v * w + u) * 4;
        d[o] = d[o + 1] = d[o + 2] = shade;
      }
    }
  }

  final m = w ~/ 10;
  bar(m, m, w ~/ 2, h ~/ 50 + 1, 60);
  for (var y = m * 2; y < h - m; y += h ~/ 34 + 2) {
    if (rnd.nextInt(7) == 0) continue;
    bar(m, y, (w - 2 * m) * (60 + rnd.nextInt(40)) ~/ 100, 1 + h ~/ 200, 150);
  }
  return Pixels(w, h, d);
}
