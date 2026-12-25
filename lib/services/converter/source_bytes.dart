/// Reads a chosen file where the conversion runs, so it isn't kept in memory
/// before or after.
library;

export 'source_bytes_none.dart' if (dart.library.io) 'source_bytes_io.dart';
