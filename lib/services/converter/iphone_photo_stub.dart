import 'dart:typed_data';

String get iphonePhotoProblem =>
    'iPhone HEIC photos can’t be read in the browser. Use the Windows or '
    'Android app, or save the photo as JPG first.';

/// Not in a browser.
Future<Uint8List?> iphonePhotoAsJpeg(Uint8List heic) async => null;
