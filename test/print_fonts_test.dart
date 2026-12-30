import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;

import 'print_fonts_files.dart';

void main() {
  Future<String> pdfOf(String text) async {
    final doc = pw.Document(theme: filePrintFonts().theme)
      ..addPage(
        pw.Page(
          build: (_) => pw.Column(
            children: [
              pw.Text(text),
              pw.Text(
                text,
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
              ),
            ],
          ),
        ),
      );
    return latin1.decode(await doc.save());
  }

  bool uses(String pdf, String font) =>
      RegExp('/FontName\\s*/[^/ ]*$font').hasMatch(pdf);

  test('everyday words print in Geist alone', () async {
    final pdf = await pdfOf('KSh 1,250 · Zoë Müller – “offer” €');
    expect(uses(pdf, 'Geist'), isTrue);
    expect(uses(pdf, 'Inter'), isFalse);
  });

  test('letters and signs Geist lacks print in Inter', () async {
    final pdf = await pdfOf('₦5,000 ₵20 Nguyễn Thị Ánh');
    expect(uses(pdf, 'Geist'), isTrue);
    expect(uses(pdf, 'Inter'), isTrue);
  });
}
