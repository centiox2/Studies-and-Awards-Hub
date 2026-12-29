import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'converter_problem.dart';

const _channel = MethodChannel('sahub/scan');

/// Whether papers can be scanned with this device's camera.
bool get scansPages => Platform.isAndroid;

/// Opens the scanner; the pages (JPEG), or none when it was closed.
Future<List<Uint8List>> scanPages() async {
  final List<String>? paths;
  try {
    paths = await _channel.invokeListMethod<String>('scan');
  } on PlatformException catch (e) {
    throw ConverterProblem(
      e.code == 'copy'
          ? 'The pages couldn’t be read. Free some space on this phone and '
                'scan again.'
          // No Google services, too little memory, or still being fetched.
          : 'The scanner didn’t open. It’s fetched the first time, so check '
                'the internet and try again. You can also take photos of the '
                'pages and add those: they’re cleaned the same way.',
      detail: 'scan: ${e.code} ${e.message}',
    );
  }
  final pages = <Uint8List>[];
  try {
    for (final p in paths ?? const <String>[]) {
      pages.add(await File(p).readAsBytes());
    }
  } on FileSystemException {
    throw const ConverterProblem(
      'The pages couldn’t be read. Scan them again.',
    );
  } finally {
    for (final p in paths ?? const <String>[]) {
      try {
        await File(p).delete();
      } on FileSystemException {
        // Cleared the next time the app opens.
      }
    }
  }
  return pages;
}
