/// Reads what's written in pictures, on the device itself: Google's reader
/// on phones, Windows' own on computers. Nothing is uploaded.
library;

export 'text_line.dart';
export 'text_reader_none.dart' if (dart.library.io) 'text_reader_io.dart';
