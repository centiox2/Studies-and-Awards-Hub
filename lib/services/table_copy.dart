import 'package:flutter/services.dart';

/// Rows of a table as tab-separated text with a heading row: what Excel
/// and Google Sheets paste as cells. Inside a cell a tab becomes a space,
/// a line break keeps the cell in quotes (as Excel copies it), and text
/// that would start a formula (=, +, -, @) gets a ' in front, as in the
/// Excel downloads.
String tableToTsv(List<String> headers, Iterable<List<String>> rows) => [
  headers.map(tsvCell).join('\t'),
  for (final r in rows) r.map(tsvCell).join('\t'),
].join('\n');

final _formulaStart = RegExp(r'^\s*[=+@-]');

/// One cell as [tableToTsv] writes it.
String tsvCell(String value) {
  var t = value
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\t', ' ');
  if (_formulaStart.hasMatch(t)) t = "'$t";
  if (t.contains('\n') || t.startsWith('"')) {
    t = '"${t.replaceAll('"', '""')}"';
  }
  return t;
}

/// Puts [rows] on the clipboard (see [tableToTsv]).
Future<void> copyTable(List<String> headers, List<List<String>> rows) =>
    Clipboard.setData(ClipboardData(text: tableToTsv(headers, rows)));

/// "Copied 12 rows".
String copiedRows(int n) => 'Copied $n ${n == 1 ? 'row' : 'rows'}';
