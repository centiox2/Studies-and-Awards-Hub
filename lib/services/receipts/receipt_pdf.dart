import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../design/app_theme.dart';
import '../../repositories/revenue_repository.dart';
import '../todo_model.dart' show cutText;
import 'amount_words.dart';
import 'receipt_details.dart';

/// Everything printed on one receipt.
class ReceiptData {
  const ReceiptData({
    required this.number,
    required this.issuedAt,
    required this.paidAt,
    required this.payer,
    required this.amountCents,
    required this.currency,
    this.purpose = '',
    this.method = '',
    this.code = '',
    this.issuedBy = '',
    this.replaces = '',
    this.sample = false,
  });

  /// From a payment: its payer, method and transaction code read from the
  /// note. [payer] overrides the name read from the note; [amountCents]
  /// and [currency] are what the receipt was numbered for.
  factory ReceiptData.fromEntry(
    RevenueEntry entry, {
    required String number,
    required DateTime issuedAt,
    required int amountCents,
    required String currency,
    required String payer,
    String issuedBy = '',
    String replaces = '',
  }) {
    final method = paymentMethodOf(entry.note);
    return ReceiptData(
      number: number,
      issuedAt: issuedAt,
      paidAt: entry.createdAt,
      payer: payer,
      amountCents: amountCents,
      currency: currency,
      purpose: entry.purpose,
      method: method == 'Not noted' ? '' : method,
      code: transactionCodeOf(entry.note) ?? '',
      issuedBy: issuedBy,
      replaces: replaces,
    );
  }

  /// "RCT-000123" (or "SAMPLE").
  final String number;
  final DateTime issuedAt;
  final DateTime paidAt;
  final String payer;

  /// Above zero: refunds don't get receipts.
  final int amountCents;
  final String currency;
  final String purpose;
  final String method;
  final String code;

  /// Who made the receipt.
  final String issuedBy;

  /// "RCT-000041" when this receipt replaces an earlier one (the payment's
  /// amount was changed); empty otherwise.
  final String replaces;

  /// A preview from Settings: marked so it can't pass for a real one.
  final bool sample;

  /// The amount as printed: "KSh 12,500.00".
  String get amount =>
      '$currency ${NumberFormat('#,##0.00').format(amountCents / 100)}';

  String get words => amountInWords(amountCents, currency);

  /// A file name for it: "Receipt RCT-000123 Jane Wanjiru.pdf".
  String get fileName {
    final who = payer
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final short = cutText(who, 40).trim();
    return 'Receipt $number${short.isEmpty ? '' : ' $short'}.pdf';
  }
}

/// The app's fonts and logo, loaded once for every receipt.
class ReceiptAssets {
  const ReceiptAssets({
    required this.regular,
    required this.medium,
    required this.bold,
    this.logo,
  });

  final ByteData regular;
  final ByteData medium;
  final ByteData bold;
  final Uint8List? logo;

  static Future<ReceiptAssets> load() async {
    // One at a time: loading them together came back empty in tests.
    final regular = await rootBundle.load('assets/fonts/Inter-400.ttf');
    final medium = await rootBundle.load('assets/fonts/Inter-500.ttf');
    final bold = await rootBundle.load('assets/fonts/Inter-700.ttf');
    // The logo is a nice-to-have: without it the receipt still prints.
    Uint8List? logo;
    try {
      logo = (await rootBundle.load(Dt.logoAsset)).buffer.asUint8List();
    } catch (_) {
      logo = null;
    }
    return ReceiptAssets(
      regular: regular,
      medium: medium,
      bold: bold,
      logo: logo,
    );
  }
}

/// Whether the receipt's font (Inter, as bundled) can draw every letter of
/// [text]: Latin with its accented letters, punctuation and currency
/// signs. Names in other scripts (Arabic, Chinese, Amharic…) can't be
/// printed.
bool printableOnReceipt(String text) {
  for (final r in text.runes) {
    final ok =
        (r >= 0x20 && r <= 0x7E) || // Basic Latin
        r == 0x0A ||
        (r >= 0xA0 && r <= 0x24F) || // Latin-1, Latin Extended-A and B
        (r >= 0x2000 && r <= 0x206F) || // General Punctuation
        (r >= 0x20A0 && r <= 0x20CF); // Currency Symbols
    if (!ok) return false;
  }
  return true;
}

/// Most lines of the address printed.
const receiptAddressLines = 4;

const _navy = PdfColor.fromInt(0xFF001A45);
const _gold = PdfColor.fromInt(0xFFF5B400);
const _ink = PdfColor.fromInt(0xFF1F2023);
const _grey = PdfColor.fromInt(0xFF66656E);
const _line = PdfColor.fromInt(0xFFE6E6E9);
const _shade = PdfColor.fromInt(0xFFF6F7F9);

/// The page size for [paper], portrait.
PdfPageFormat receiptFormat(ReceiptPaper paper) =>
    paper == ReceiptPaper.a4 ? PdfPageFormat.a4 : PdfPageFormat.a5;

/// One receipt on one page: the business at the top, who paid and how much
/// (in figures and in words), what for and how, who made it, and the
/// closing line.
Future<Uint8List> receiptToPdf(
  ReceiptData r,
  ReceiptDetails details,
  ReceiptAssets assets,
) {
  final a4 = details.paper == ReceiptPaper.a4;
  // A5 is the A4 layout at about 70%: every size scales together.
  final k = a4 ? 1.0 : 0.78;
  double s(double v) => v * k;
  final medium = pw.Font.ttf(assets.medium);
  final doc = pw.Document(
    title: 'Receipt ${r.number}',
    author: details.displayName,
    creator: Dt.appName,
    theme: pw.ThemeData.withFont(
      base: pw.Font.ttf(assets.regular),
      bold: pw.Font.ttf(assets.bold),
    ),
  );
  // Long texts are cut (and lines limited) so the page never pushes the
  // signature and closing line off the bottom.
  String cut(String t, int max) {
    final v = t.trim().replaceAll(RegExp(r'\s+'), ' ');
    return v.length <= max ? v : '${cutText(v, max - 1).trimRight()}…';
  }

  pw.Widget text(String t, pw.TextStyle style, {int lines = 1, int? max}) =>
      pw.Text(
        cut(t, max ?? 70 * lines),
        style: style,
        maxLines: lines,
        overflow: pw.TextOverflow.clip,
      );

  final day = DateFormat('d MMMM y');
  final time = DateFormat('HH:mm');
  pw.TextStyle label() => pw.TextStyle(
    fontSize: s(8),
    color: _grey,
    letterSpacing: 0.6,
    font: medium,
  );

  pw.Widget row(String name, String value, {bool last = false}) => pw.Container(
    padding: pw.EdgeInsets.symmetric(vertical: s(7)),
    decoration: last
        ? null
        : const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: _line, width: 0.6)),
          ),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(
          width: s(130),
          child: pw.Text(
            name,
            style: pw.TextStyle(fontSize: s(9.5), color: _grey),
          ),
        ),
        pw.Expanded(
          child: text(
            value,
            pw.TextStyle(fontSize: s(9.5), color: _ink, font: medium),
            lines: 2,
            max: 120,
          ),
        ),
      ],
    ),
  );

  final rows = <(String, String)>[
    if (r.purpose.isNotEmpty) ('Payment for', r.purpose),
    ('Payment date', '${day.format(r.paidAt)}, ${time.format(r.paidAt)}'),
    if (r.method.isNotEmpty) ('Paid by', r.method),
    if (r.code.isNotEmpty) ('Transaction code', r.code),
    if (r.replaces.isNotEmpty) ('Replaces', 'Receipt ${r.replaces}'),
  ];

  final header = pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      if (details.showLogo && assets.logo != null) ...[
        pw.Container(
          width: s(46),
          height: s(46),
          child: pw.Image(pw.MemoryImage(assets.logo!), fit: pw.BoxFit.contain),
        ),
        pw.SizedBox(width: s(12)),
      ],
      pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            text(
              details.displayName,
              pw.TextStyle(
                fontSize: s(15),
                fontWeight: pw.FontWeight.bold,
                color: _navy,
              ),
              lines: 2,
              max: ReceiptDetails.nameMax,
            ),
            for (final l in details.addressLines.take(receiptAddressLines)) ...[
              pw.SizedBox(height: s(2)),
              text(l, pw.TextStyle(fontSize: s(8.5), color: _grey), max: 80),
            ],
            if (details.contactLine.isNotEmpty) ...[
              pw.SizedBox(height: s(2)),
              text(
                details.contactLine,
                pw.TextStyle(fontSize: s(8.5), color: _grey),
                lines: 2,
                max: 160,
              ),
            ],
            if (details.taxPin.trim().isNotEmpty) ...[
              pw.SizedBox(height: s(2)),
              text(
                'PIN ${details.taxPin.trim()}',
                pw.TextStyle(fontSize: s(8.5), color: _grey),
                max: 60,
              ),
            ],
          ],
        ),
      ),
      pw.SizedBox(width: s(12)),
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Text(
            'RECEIPT',
            style: pw.TextStyle(
              fontSize: s(9),
              letterSpacing: 2.4,
              fontWeight: pw.FontWeight.bold,
              color: _gold,
            ),
          ),
          pw.SizedBox(height: s(3)),
          pw.Text(
            r.number,
            style: pw.TextStyle(
              fontSize: s(14),
              fontWeight: pw.FontWeight.bold,
              color: _ink,
            ),
          ),
          pw.SizedBox(height: s(2)),
          pw.Text(
            'Issued ${day.format(r.issuedAt)}',
            style: pw.TextStyle(fontSize: s(8.5), color: _grey),
          ),
          if (r.replaces.isNotEmpty) ...[
            pw.SizedBox(height: s(2)),
            pw.Text(
              'Replaces ${r.replaces}',
              style: pw.TextStyle(fontSize: s(8.5), color: _ink, font: medium),
            ),
          ],
        ],
      ),
    ],
  );

  final amountBox = pw.Container(
    padding: pw.EdgeInsets.fromLTRB(s(16), s(14), s(16), s(14)),
    decoration: pw.BoxDecoration(
      color: _shade,
      borderRadius: pw.BorderRadius.circular(s(6)),
      border: pw.Border.all(color: _line, width: 0.6),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text('AMOUNT RECEIVED', style: label()),
        pw.SizedBox(height: s(4)),
        pw.Text(
          r.amount,
          style: pw.TextStyle(
            fontSize: s(24),
            fontWeight: pw.FontWeight.bold,
            color: _navy,
          ),
        ),
        pw.SizedBox(height: s(4)),
        text(
          r.words,
          pw.TextStyle(fontSize: s(9), color: _ink),
          lines: 3,
          max: 260,
        ),
      ],
    ),
  );

  final signature = pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.end,
    children: [
      pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            text(
              r.issuedBy.isEmpty ? ' ' : r.issuedBy,
              pw.TextStyle(fontSize: s(10), color: _ink, font: medium),
              max: 60,
            ),
            pw.SizedBox(height: s(4)),
            pw.Container(height: 0.8, color: _ink),
            pw.SizedBox(height: s(3)),
            pw.Text('ISSUED BY', style: label()),
          ],
        ),
      ),
      pw.SizedBox(width: s(28)),
      pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(height: s(14)),
            pw.Container(height: 0.8, color: _ink),
            pw.SizedBox(height: s(3)),
            pw.Text('SIGNATURE AND STAMP', style: label()),
          ],
        ),
      ),
    ],
  );

  final footer = pw.Column(
    children: [
      pw.Container(height: 0.6, color: _line),
      pw.SizedBox(height: s(8)),
      if (details.footer.trim().isNotEmpty) ...[
        pw.Text(
          cut(details.footer, ReceiptDetails.footerMax),
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(fontSize: s(9), color: _ink),
          maxLines: 3,
          overflow: pw.TextOverflow.clip,
        ),
        pw.SizedBox(height: s(4)),
      ],
      pw.Text(
        cut('Receipt ${r.number} · ${details.displayName}', 110),
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(fontSize: s(7.5), color: _grey),
        maxLines: 1,
        overflow: pw.TextOverflow.clip,
      ),
    ],
  );

  doc.addPage(
    pw.Page(
      pageFormat: receiptFormat(details.paper),
      margin: pw.EdgeInsets.fromLTRB(s(44), s(40), s(44), s(34)),
      build: (_) {
        final body = pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            // The brand's gold edge along the top.
            pw.Container(height: s(4), color: _gold),
            pw.SizedBox(height: s(18)),
            header,
            pw.SizedBox(height: s(22)),
            pw.Text('RECEIVED FROM', style: label()),
            pw.SizedBox(height: s(4)),
            text(
              r.payer.trim().isEmpty ? '—' : r.payer,
              pw.TextStyle(
                fontSize: s(17),
                fontWeight: pw.FontWeight.bold,
                color: _ink,
              ),
              lines: 2,
              max: 80,
            ),
            pw.SizedBox(height: s(14)),
            amountBox,
            pw.SizedBox(height: s(12)),
            for (final (i, (name, value)) in rows.indexed)
              row(name, value, last: i == rows.length - 1),
            pw.Spacer(),
            signature,
            pw.SizedBox(height: s(22)),
            footer,
          ],
        );
        if (!r.sample) return body;
        return pw.Stack(
          children: [
            body,
            pw.Positioned.fill(
              child: pw.Center(
                child: pw.Transform.rotateBox(
                  angle: 0.5,
                  child: pw.Text(
                    'SAMPLE',
                    style: pw.TextStyle(
                      fontSize: s(84),
                      fontWeight: pw.FontWeight.bold,
                      color: const PdfColor(0.84, 0.86, 0.9, 0.55),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
  return doc.save();
}
