import 'dart:io';
import 'dart:typed_data';

import 'package:client_tracker/services/print_fonts.dart';

/// The fonts of printed pages, read straight from the project's files.
PrintFonts filePrintFonts() {
  ByteData font(String name) =>
      ByteData.sublistView(File('assets/fonts/$name.ttf').readAsBytesSync());
  return PrintFonts(
    regular: font('Geist-400'),
    medium: font('Geist-500'),
    bold: font('Geist-700'),
    spare: font('Inter-400'),
  );
}
