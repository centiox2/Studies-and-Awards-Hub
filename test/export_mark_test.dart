// Lists taken out of the app say who took them, and when.
import 'package:client_tracker/services/export_mark.dart';
import 'package:client_tracker/services/table_export.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => ExportMark.by = '');
  final at = DateTime(2026, 12, 30, 14, 5);
  const table = ExportTable(
    title: 'Students',
    sheet: 'Students',
    headers: ['Name'],
    rows: [
      ['Grace Sample'],
    ],
  );

  test('the line, with and without a name', () {
    expect(ExportMark.line('Printed', at: at), 'Printed 30 Dec 2026, 14:05');
    ExportMark.by = 'Ellis Otieno';
    expect(
      ExportMark.line('Printed', at: at),
      'Printed by Ellis Otieno, 30 Dec 2026, 14:05',
    );
  });

  test('a workbook opens on its data and ends with who made it', () {
    ExportMark.by = 'Ellis Otieno';
    final book = Excel.decodeBytes(tableToExcel(table));
    expect(book.tables.keys, ['Students', ExportMark.sheet]);
    expect(
      '${book.tables[ExportMark.sheet]!.rows.first.first!.value}',
      startsWith('Exported by Ellis Otieno, '),
    );
  });

  test('nobody signed in by name: only the data', () {
    expect(Excel.decodeBytes(tableToExcel(table)).tables.keys, ['Students']);
  });
}
