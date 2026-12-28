import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import 'converter/app_convert_host.dart' show decodePicture;
import 'converter/jpeg.dart' show Pixels, encodeJpeg;

/// Photos under this many bytes are sent as they are.
const _smallEnough = 400 * 1024;

/// The longer side of a photo sent in a conversation: a page of a document
/// is still easy to read.
const _side = 2000;

/// A photo made small enough to send and open quickly (an iPhone's becomes
/// a JPEG, which every device shows). Anything else, and a photo that's
/// small already or can't be read here, comes back as it was.
Future<(String, Uint8List)> smallerPhoto(String name, Uint8List bytes) async {
  final ending = RegExp(
    r'\.(png|jpe?g|webp|bmp|heic|heif)$',
    caseSensitive: false,
  ).firstMatch(name);
  if (ending == null) return (name, bytes);
  final kind = ending.group(1)!.toLowerCase();
  final iphone = kind.startsWith('hei');
  if (!iphone && bytes.length <= _smallEnough) return (name, bytes);
  try {
    final jpeg = await compute(
      _jpeg,
      await decodePicture(bytes, maxSide: _side),
    );
    if (!iphone && jpeg.length >= bytes.length) return (name, bytes);
    return ('${name.substring(0, ending.start)}.jpg', jpeg);
  } catch (_) {
    return (name, bytes);
  }
}

Uint8List _jpeg(Pixels p) {
  p.onWhite();
  return encodeJpeg(p, quality: 82);
}
