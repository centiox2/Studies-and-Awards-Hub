import 'dart:io';
import 'dart:typed_data';

import 'converter_problem.dart';

Uint8List readSource(String path) {
  try {
    return File(path).readAsBytesSync();
  } on FileSystemException {
    throw const ConverterProblem(
      'The file can’t be read any more. If it was moved, renamed or deleted, '
      'add it again.',
    );
  }
}
