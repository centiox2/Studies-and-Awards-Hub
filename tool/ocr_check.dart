// CI check that Windows' built-in text reader works with the app's code:
//   dart run tool/ocr_check.dart test/fixtures/mpesa_sample.png
// Reads a batch (the sample twice, plus a missing file) the way dropping
// several photos does, and fails unless the sample payment is found in both
// and the missing file is reported without stopping the others. Then once more
// with where each line is, as the file converter asks for it.
import 'dart:io';

import 'package:client_tracker/services/converter/text_line.dart';
import 'package:client_tracker/services/payment_text_parser.dart';
import 'package:client_tracker/services/windows_ocr.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Usage: dart run tool/ocr_check.dart <photo.png>');
    exit(64);
  }
  final sample = args.single;
  final results = await readTextsOnWindows([
    sample,
    'does-not-exist.png',
    sample,
  ], onProgress: (done) => stdout.writeln('read $done of 3'));
  var ok = true;
  for (final (i, r) in results.indexed) {
    stdout.writeln('--- photo ${i + 1}: ${r.path} ---');
    if (r.error != null) {
      stdout.writeln('error: ${r.error}');
      continue;
    }
    final found = parsePayments(r.text ?? '');
    stdout.writeln('payments found: ${found.length}');
    ok &= found.length == 1 && found.single.amountCents == 1234500;
  }
  ok &= results[0].error == null && results[2].error == null;
  ok &= results[1].error != null;
  if (!ok) {
    stderr.writeln('Expected Ksh12,345.00 in photos 1 and 3, an error for 2');
    exit(1);
  }
  final again = (await readTextsOnWindows([sample], places: true)).single;
  final lines = placedLines(again.text ?? '');
  for (final l in lines) {
    String at(double v) => v.toStringAsFixed(3);
    stdout.writeln(
      '${at(l.left)} ${at(l.top)} ${at(l.width)} ${at(l.height)} ${l.text}',
    );
  }
  bool inside(ReadLine l) =>
      l.left >= 0 &&
      l.top >= 0 &&
      l.width > 0 &&
      l.height > 0 &&
      l.left + l.width <= 1.01 &&
      l.top + l.height <= 1.01;
  final text = lines.map((l) => l.text).join('\n');
  if (lines.isEmpty ||
      !lines.every(inside) ||
      lines.last.top <= lines.first.top ||
      parsePayments(text).length != 1) {
    stderr.writeln('Expected every line with its place on the photo');
    exit(1);
  }
  stdout.writeln('OK');
}
