import 'dart:typed_data';

import 'jpeg.dart';

/// What a conversion asks of the app around it: reading pictures and drawing
/// PDF pages need the system, the rest is done by itself.
abstract class ConvertHost {
  /// [bytes] (JPEG, PNG, WebP ...) as pixels, the way up it was taken; made
  /// smaller so neither side is over [maxSide].
  Future<Pixels> decode(Uint8List bytes, {int? maxSide});

  /// Keeps a PDF for [render]; the number to call it by.
  Future<int> openPdf(Uint8List bytes);

  /// Page [page] (from 0) at [scale] pixels a point, on white.
  Future<Pixels> render(int pdf, int page, double scale);

  /// How far along (0 to 1) and what it's doing now.
  void progress(double done, String doing);
}
