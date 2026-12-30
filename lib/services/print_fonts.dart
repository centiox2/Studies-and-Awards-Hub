import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

/// The fonts of printed pages and PDFs: Geist, as in the app, and Inter for
/// the few letters and signs Geist doesn't have (₦, ₵, Vietnamese names).
class PrintFonts {
  const PrintFonts({
    required this.regular,
    required this.medium,
    required this.bold,
    required this.spare,
  });

  final ByteData regular, medium, bold, spare;

  static Future<PrintFonts> load() async {
    // One at a time: loading them together came back empty in tests.
    final regular = await rootBundle.load('assets/fonts/Geist-400.ttf');
    final medium = await rootBundle.load('assets/fonts/Geist-500.ttf');
    final bold = await rootBundle.load('assets/fonts/Geist-700.ttf');
    final spare = await rootBundle.load('assets/fonts/Inter-400.ttf');
    return PrintFonts(
      regular: regular,
      medium: medium,
      bold: bold,
      spare: spare,
    );
  }

  /// A document set in them. The spare font goes in a PDF only when used.
  pw.ThemeData get theme => pw.ThemeData.withFont(
    base: pw.Font.ttf(regular),
    bold: pw.Font.ttf(bold),
    fontFallback: [pw.Font.ttf(spare)],
  );
}
