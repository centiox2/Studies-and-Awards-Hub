import 'dart:typed_data';

/// Whether papers can be scanned with this device's camera.
bool get scansPages => false;

/// Opens the scanner; the pages (JPEG), or none when it was closed.
Future<List<Uint8List>> scanPages() async => const [];
