/// iPhone photos (HEIC) on a system whose pictures reader doesn't know them.
library;

export 'iphone_photo_stub.dart' if (dart.library.io) 'iphone_photo_io.dart';
