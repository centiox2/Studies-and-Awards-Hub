import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'export_actions.dart' show deliverFile;
import 'spreadsheet_text.dart';

/// Any table on screen, ready for Excel: what it is, which filters were
/// applied (so the file says what it holds), the column names and rows.
class ExportTable {
  const ExportTable({
    required this.title,
    required this.headers,
    required this.rows,
    this.filters = const [],
    this.sheet = 'Data',
    this.widths = const {},
  });

  final String title;

  /// "Status: On hold", "Search: kamau": one line each in the file.
  final List<String> filters;
  final List<String> headers;

  /// Cells: int and double stay numbers, DateTime becomes a date, anything
  /// else text (never a formula).
  final List<List<Object?>> rows;
  final String sheet;

  /// Column widths by index, in characters.
  final Map<int, double> widths;
}

final _header = CellStyle(
  bold: true,
  backgroundColorHex: ExcelColor.blue,
  fontColorHex: ExcelColor.white,
);

CellValue _cell(Object? v) => switch (v) {
  final int n => IntCellValue(n),
  final double d => DoubleCellValue(d),
  final DateTime t => DateCellValue(year: t.year, month: t.month, day: t.day),
  _ => spreadsheetText(v),
};

/// [table] as an .xlsx workbook: a title, the date and filters, a blank
/// line, then the header row and the rows.
Uint8List tableToExcel(ExportTable table, {DateTime? now}) {
  final excel = Excel.createExcel();
  final sheet = excel[table.sheet];
  excel.setDefaultSheet(table.sheet);
  if (table.sheet != 'Sheet1') excel.delete('Sheet1');
  var r = 0;
  void row(List<Object?> cells, {CellStyle? style}) {
    for (var c = 0; c < cells.length; c++) {
      sheet.updateCell(
        CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r),
        _cell(cells[c]),
        cellStyle: style,
      );
    }
    r++;
  }

  final day = now ?? DateTime.now();
  row([table.title], style: CellStyle(bold: true, fontSize: 14));
  row([
    'Studies and Awards Limited · S&A Hub · '
        '${DateFormat('dd/MM/yyyy HH:mm').format(day)}',
  ]);
  row([
    table.filters.isEmpty
        ? 'No filters: everything'
        : 'Filters: ${table.filters.join(' · ')}',
  ]);
  r++;
  row(table.headers, style: _header);
  for (final cells in table.rows) {
    row(cells);
  }
  for (final e in table.widths.entries) {
    sheet.setColumnWidth(e.key, e.value);
  }
  final bytes = excel.save(fileName: '${table.sheet}.xlsx');
  if (bytes == null) throw StateError('Excel export failed.');
  return Uint8List.fromList(bytes);
}

/// Saves [table] as `<base>_<yyyyMMdd>.xlsx`.
Future<bool> saveTableAsExcel(
  BuildContext context,
  ExportTable table, {
  required String fileBase,
}) => deliverFile(
  context,
  dialogTitle: 'Save as Excel',
  fileName: '${fileBase}_${DateFormat('yyyyMMdd').format(DateTime.now())}.xlsx',
  extension: 'xlsx',
  bytes: tableToExcel(table),
);
