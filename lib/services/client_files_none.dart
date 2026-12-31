import 'dart:typed_data';

/// The browser can't put files on the clipboard.
Future<bool> copyFileOut(String name, Uint8List bytes) async => false;
Future<bool> copyPictureOut(Uint8List png) async => false;
