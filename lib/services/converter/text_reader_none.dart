import 'dart:typed_data';

import 'converter_problem.dart';
import 'text_line.dart';

/// Whether this device can read what's in a picture.
bool get readsPictures => false;

Future<List<List<ReadLine>>> readPictures(List<Uint8List> jpegs) async =>
    throw const ConverterProblem(
      'Text in pictures can’t be read in the browser. Use the app on Windows '
      'or a phone.',
    );
