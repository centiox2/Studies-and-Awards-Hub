/// The phone's own document scanner, where there is one.
library;

export 'page_scanner_none.dart' if (dart.library.io) 'page_scanner_io.dart';
