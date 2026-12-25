/// The computer's own fonts, so a document looks as it does in Word there.
library;

export 'installed_fonts_none.dart'
    if (dart.library.io) 'installed_fonts_io.dart';
