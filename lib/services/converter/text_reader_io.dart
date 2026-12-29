import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../windows_ocr.dart';
import 'converter_problem.dart';
import 'jpeg.dart';
import 'text_line.dart';

/// Whether this device can read what's in a picture.
bool get readsPictures => Platform.isAndroid || Platform.isWindows;

/// What's written in each of [jpegs]. They're on the device's disk only
/// while they're read.
Future<List<List<ReadLine>>> readPictures(List<Uint8List> jpegs) async {
  if (jpegs.isEmpty) return const [];
  if (!readsPictures) {
    throw const ConverterProblem(
      'Text in pictures can’t be read on this device.',
    );
  }
  final dir = await Directory.systemTemp.createTemp('sa_read_');
  try {
    final paths = <String>[];
    for (final (i, j) in jpegs.indexed) {
      final f = File('${dir.path}${Platform.pathSeparator}$i.jpg');
      await f.writeAsBytes(j, flush: true);
      paths.add(f.path);
    }
    return Platform.isWindows
        ? await _onWindows(paths)
        : await _onPhone(paths, jpegs);
  } on WindowsOcrException catch (e) {
    throw ConverterProblem(e.message);
  } on FileSystemException {
    throw const ConverterProblem(
      'There’s no room on this device to read the page. Free some space.',
    );
  } finally {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Still held for a moment; the system clears it.
    }
  }
}

Future<List<List<ReadLine>>> _onWindows(List<String> paths) async => [
  for (final r in await readTextsOnWindows(paths, places: true))
    if (r.error != null)
      throw const ConverterProblem('Windows couldn’t read this page.')
    else
      placedLines(r.text ?? ''),
];

/// Lines as Windows hands them over: where it is, then the words.
List<ReadLine> placedLines(String text) {
  final line = RegExp(r'^(-?\d+) (-?\d+) (\d+) (\d+) (.*)$');
  return [
    for (final l in text.split('\n'))
      if (line.firstMatch(l.trimRight()) case final m?)
        ReadLine(
          m[5]!,
          int.parse(m[1]!) / 10000,
          int.parse(m[2]!) / 10000,
          int.parse(m[3]!) / 10000,
          int.parse(m[4]!) / 10000,
        ),
  ];
}

Future<List<List<ReadLine>>> _onPhone(
  List<String> paths,
  List<Uint8List> jpegs,
) async {
  final reader = TextRecognizer(script: TextRecognitionScript.latin);
  try {
    final out = <List<ReadLine>>[];
    for (final (i, path) in paths.indexed) {
      final size = JpegFacts.read(jpegs[i])!;
      final read = await reader.processImage(InputImage.fromFilePath(path));
      out.add([
        for (final b in read.blocks)
          for (final l in b.lines)
            ReadLine(
              l.text,
              l.boundingBox.left / size.width,
              l.boundingBox.top / size.height,
              l.boundingBox.width / size.width,
              l.boundingBox.height / size.height,
            ),
      ]);
    }
    return out;
  } finally {
    await reader.close();
  }
}
