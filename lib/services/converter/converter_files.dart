/// Saving, opening and sharing what the converter made.
library;

export 'converter_files_web.dart'
    if (dart.library.io) 'converter_files_io.dart';
