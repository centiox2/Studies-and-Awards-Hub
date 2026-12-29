import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:printing/printing.dart';

import 'convert_host.dart';
import 'converter_problem.dart';
import 'iphone_photo.dart';
import 'jpeg.dart';
import 'pictures.dart';
import 'text_reader.dart';

/// Reads a picture with the system's own reader (off the screen's thread),
/// the way up it was taken and no bigger than [maxSide] on its longer side.
Future<Pixels> decodePicture(Uint8List bytes, {int? maxSide}) async {
  if (kIsWeb) return _decodeInBrowser(bytes, maxSide);
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor about;
  try {
    about = await ui.ImageDescriptor.encoded(buffer);
  } catch (_) {
    buffer.dispose();
    final kind = kindOfFile(bytes, '');
    if (kind == FileKind.heic) {
      final jpeg = await iphonePhotoAsJpeg(bytes);
      if (jpeg != null) return decodePicture(jpeg, maxSide: maxSide);
      throw ConverterProblem(iphonePhotoProblem);
    }
    throw ConverterProblem(
      kind == FileKind.tiff
          ? 'TIFF pictures can’t be read here. Save it as JPG or PNG first.'
          : 'This picture can’t be read: it may be damaged.',
    );
  }
  ui.Codec? codec;
  ui.Image? image;
  try {
    final w = about.width, h = about.height;
    if (w * h > ConverterLimits.pixels) {
      throw ConverterProblem(
        'This picture is $w × $h pixels: too big to open here.',
      );
    }
    final side = w > h ? w : h;
    final small = maxSide != null && side > maxSide;
    codec = await about.instantiateCodec(
      targetWidth: small
          ? (w * maxSide / side).round().clamp(1, maxSide)
          : null,
      targetHeight: small
          ? (h * maxSide / side).round().clamp(1, maxSide)
          : null,
    );
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (data == null) {
      throw const ConverterProblem(
        'There isn’t enough free memory for this picture.',
      );
    }
    return Pixels(image.width, image.height, data.buffer.asUint8List());
  } on ConverterProblem {
    rethrow;
  } catch (_) {
    throw const ConverterProblem(
      'This picture can’t be read: it may be damaged.',
    );
  } finally {
    image?.dispose();
    codec?.dispose();
    about.dispose();
    buffer.dispose();
  }
}

/// [bytes] and the size it is the right way up. An iPhone photo this
/// system's reader doesn't know comes back as a JPEG.
Future<(Uint8List, int, int)> pictureFacts(Uint8List bytes) async {
  if (kIsWeb) {
    final (w, h) = await _sizeInBrowser(bytes);
    return (bytes, w, h);
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? about;
  try {
    about = await ui.ImageDescriptor.encoded(buffer);
    final w = about.width, h = about.height;
    if (w * h > ConverterLimits.pixels) {
      throw ConverterProblem('it’s $w × $h pixels, too big to open here.');
    }
    return (bytes, w, h);
  } on ConverterProblem {
    rethrow;
  } catch (_) {
    final kind = kindOfFile(bytes, '');
    final jpeg = kind == FileKind.heic ? await iphonePhotoAsJpeg(bytes) : null;
    if (jpeg != null) return pictureFacts(jpeg);
    throw ConverterProblem(
      kind == FileKind.heic
          ? iphonePhotoProblem
          : kind == FileKind.tiff
          ? 'TIFF pictures can’t be read here. Save it as JPG or PNG first.'
          : 'this picture can’t be read: it may be damaged.',
    );
  } finally {
    about?.dispose();
    buffer.dispose();
  }
}

/// Browsers don't tell a picture's size before it's opened.
Future<(int, int)> _sizeInBrowser(Uint8List bytes) async {
  final image = await _openInBrowser(bytes);
  final size = (image.width, image.height);
  image.dispose();
  return size;
}

Future<ui.Image> _openInBrowser(Uint8List bytes, {int? wide, int? tall}) async {
  final ui.Image image;
  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: wide,
      targetHeight: tall,
    );
    image = (await codec.getNextFrame()).image;
    codec.dispose();
  } catch (_) {
    throw ConverterProblem(switch (kindOfFile(bytes, '')) {
      FileKind.heic => iphonePhotoProblem,
      FileKind.tiff =>
        'TIFF pictures can’t be read here. Save it as JPG or PNG first.',
      _ => 'this picture can’t be read: it may be damaged.',
    });
  }
  if (image.width * image.height > ConverterLimits.pixels) {
    final size = '${image.width} × ${image.height}';
    image.dispose();
    throw ConverterProblem('it’s $size pixels, too big to open here.');
  }
  return image;
}

Future<Pixels> _decodeInBrowser(Uint8List bytes, int? maxSide) async {
  var image = await _openInBrowser(bytes);
  final side = image.width > image.height ? image.width : image.height;
  if (maxSide != null && side > maxSide) {
    final wide = (image.width * maxSide / side).round().clamp(1, maxSide);
    final tall = (image.height * maxSide / side).round().clamp(1, maxSide);
    image.dispose();
    image = await _openInBrowser(bytes, wide: wide, tall: tall);
  }
  final data = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  final px = Pixels(image.width, image.height, data!.buffer.asUint8List());
  image.dispose();
  return px;
}

/// Page [page] of [pdf], [dpi] dots an inch, on white paper.
Future<Pixels> drawPdfPage(Uint8List pdf, int page, double dpi) async {
  final Pixels px;
  try {
    final r = await Printing.raster(pdf, pages: [page], dpi: dpi).first;
    px = Pixels(r.width, r.height, r.pixels);
  } catch (_) {
    throw const ConverterProblem(
      'A page of this PDF can’t be drawn on this device.',
    );
  }
  return px..onWhite();
}

/// [text] as the device writes it, 96 pixels tall on nothing.
Future<(Pixels, double, double, double)> drawWords(
  String text, {
  bool bold = false,
  bool italic = false,
  int color = 0,
}) async {
  const size = 96.0;
  final b = ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: size, maxLines: 1))
    ..pushStyle(
      ui.TextStyle(
        color: ui.Color(0xff000000 | color),
        fontSize: size,
        fontWeight: bold ? ui.FontWeight.w700 : ui.FontWeight.w400,
        fontStyle: italic ? ui.FontStyle.italic : ui.FontStyle.normal,
      ),
    )
    ..addText(text);
  final p = b.build()
    ..layout(const ui.ParagraphConstraints(width: double.infinity));
  final wide = p.maxIntrinsicWidth.clamp(1.0, 8000.0);
  final tall = p.height.clamp(1.0, 600.0);
  final up = p.alphabeticBaseline;
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawParagraph(p, ui.Offset.zero);
  final picture = recorder.endRecording();
  final image = await picture.toImage(wide.ceil(), tall.ceil());
  final data = await image.toByteData();
  final px = Pixels(image.width, image.height, data!.buffer.asUint8List());
  image.dispose();
  picture.dispose();
  p.dispose();
  return (px, wide / size, up / size, (tall - up) / size);
}

/// The app's side of a conversion.
class AppConvertHost implements ConvertHost {
  Uint8List? _pdf;
  int _opened = 0;

  @override
  Future<Pixels> decode(Uint8List bytes, {int? maxSide}) =>
      decodePicture(bytes, maxSide: maxSide);

  @override
  Future<int> openPdf(Uint8List bytes) async {
    _pdf = bytes;
    return ++_opened;
  }

  @override
  Future<Pixels> render(int pdf, int page, double scale) {
    final bytes = _pdf;
    if (bytes == null || pdf != _opened) {
      throw StateError('Not the PDF opened last');
    }
    return drawPdfPage(bytes, page, scale * 72);
  }

  @override
  Future<(Pixels, double, double, double)> words(
    String text, {
    bool bold = false,
    bool italic = false,
    int color = 0,
  }) => drawWords(text, bold: bold, italic: italic, color: color);

  @override
  Future<Uint8List> font(String name) async {
    final d = await rootBundle.load('assets/fonts/office/$name.ttf');
    return d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes);
  }

  @override
  Future<List<List<ReadLine>>> read(List<Uint8List> jpegs) =>
      readPictures(jpegs);

  @override
  void progress(double done, String doing) {}
}
