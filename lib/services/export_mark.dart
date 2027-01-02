import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:intl/intl.dart';

import 'app_info.dart';
import 'opened_notes.dart';
import 'spreadsheet_text.dart';

/// Who takes data out of the app, on every file it makes for the office:
/// lists and reports as Excel or PDF. (Receipts and the File converter's
/// files are for clients: they carry nothing.)
abstract final class ExportMark {
  /// The signed-in person's name; empty with nobody signed in by name.
  static String by = '';

  /// "Printed by Ellis Otieno, 30 Dec 2026, 14:05".
  static String line(String what, {DateTime? at}) => [
    if (by.isEmpty) what else '$what by $by',
    DateFormat('d MMM y, HH:mm').format(at ?? DateTime.now()),
  ].join(by.isEmpty ? ' ' : ', ');

  static const sheet = 'About this file';
}

/// [excel] as a file. Its last sheet says who made it and when.
Uint8List exportedWorkbook(Excel excel, {DateTime? now}) {
  if (ExportMark.by.isNotEmpty) {
    final about = excel[ExportMark.sheet];
    for (final (i, line) in [
      ExportMark.line('Exported', at: now),
      'From S&A Hub ${AppInfo.version}, for use inside Studies and Awards '
          'Limited',
    ].indexed) {
      about.updateCell(
        CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: i),
        spreadsheetText(line),
      );
    }
    about.setColumnWidth(0, 70);
  }
  final lines = excel.sheets.values.fold(0, (n, s) => n + s.maxRows);
  final bytes = excel.encode();
  if (bytes == null) throw StateError('Excel export failed.');
  final file = Uint8List.fromList(bytes);
  OpenedNotes.linesIn[file] = lines;
  return file;
}
