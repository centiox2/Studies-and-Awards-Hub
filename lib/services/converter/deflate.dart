/// Unpacking and packing zlib data with a ceiling on what comes out, so a
/// small file that unpacks to gigabytes is stopped early.
library;

export 'deflate_web.dart' if (dart.library.io) 'deflate_io.dart';
