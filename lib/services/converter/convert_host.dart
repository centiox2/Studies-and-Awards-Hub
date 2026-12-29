import 'dart:typed_data';

import 'jpeg.dart';
import 'text_reader.dart' show ReadLine;

/// What a conversion asks of the app around it: reading pictures and drawing
/// PDF pages need the system, the rest is done by itself.
abstract class ConvertHost {
  /// [bytes] (JPEG, PNG, WebP ...) as pixels, the way up it was taken; made
  /// smaller so neither side is over [maxSide].
  Future<Pixels> decode(Uint8List bytes, {int? maxSide});

  /// Keeps a PDF for [render], instead of the one before it; the number to
  /// call it by.
  Future<int> openPdf(Uint8List bytes);

  /// Page [page] (from 0) at [scale] pixels a point, on white.
  Future<Pixels> render(int pdf, int page, double scale);

  /// [text] written by the device, for letters the converter's fonts don't
  /// have: 96 pixels tall letters on nothing, how wide it is, and how far it
  /// reaches over and under the line, as parts of that size.
  Future<(Pixels, double width, double ascent, double descent)> words(
    String text, {
    bool bold = false,
    bool italic = false,
    int color = 0,
  });

  /// The app's own font [name] (assets/fonts/office): only what a document
  /// uses is ever loaded.
  Future<Uint8List> font(String name);

  /// What's written in each of [jpegs], read by the device.
  Future<List<List<ReadLine>>> read(List<Uint8List> jpegs);

  /// How far along (0 to 1) and what it's doing now.
  void progress(double done, String doing);
}
