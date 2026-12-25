import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:printing/printing.dart';

import 'convert_host.dart';
import 'converter_problem.dart';
import 'iphone_photo.dart';
import 'jpeg.dart';
import 'pictures.dart';

/// Reads a picture with the system's own reader (off the screen's thread),
/// the way up it was taken and no bigger than [maxSide] on its longer side.
Future<Pixels> decodePicture(Uint8List bytes, {int? maxSide}) async {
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

/// The app's side of a conversion.
class AppConvertHost implements ConvertHost {
  final _pdfs = <Uint8List>[];

  @override
  Future<Pixels> decode(Uint8List bytes, {int? maxSide}) =>
      decodePicture(bytes, maxSide: maxSide);

  @override
  Future<int> openPdf(Uint8List bytes) async {
    _pdfs.add(bytes);
    return _pdfs.length - 1;
  }

  @override
  Future<Pixels> render(int pdf, int page, double scale) =>
      drawPdfPage(_pdfs[pdf], page, scale * 72);

  @override
  void progress(double done, String doing) {}
}
