import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:intl/intl.dart';

import 'spreadsheet_text.dart';
import 'students_service.dart';

final _header = CellStyle(
  bold: true,
  backgroundColorHex: ExcelColor.blue,
  fontColorHex: ExcelColor.white,
);

/// The columns a student list is exported with: the basics, then every
/// other column the signed-in person may see of at least one of them.
List<StudentColumn> studentExportColumns(
  List<Student> students,
  StudentsData data,
) => [
  for (final col in data.columns)
    if (!Student.basic.contains(col.name) &&
        (data.shared.contains(col.name) || students.any((s) => s.full)))
      col,
];

/// [students] as a workbook, in the order given, with what the signed-in
/// person may see of each (a column they may not see of someone is left
/// empty). Notes hold the latest entry, as in the list.
Uint8List studentsToExcel(
  List<Student> students,
  StudentsData data, {
  required String title,
  DateTime? today,
}) {
  final now = today ?? DateTime.now();
  final day = DateTime(now.year, now.month, now.day);
  final excel = Excel.createExcel();
  final sheet = excel['Students'];
  excel.setDefaultSheet('Students');
  excel.delete('Sheet1');
  final extra = studentExportColumns(students, data);
  final date = DateFormat('dd/MM/yyyy');

  void row(int r, List<Object?> cells, {CellStyle? style}) {
    for (var c = 0; c < cells.length; c++) {
      final v = cells[c];
      sheet.updateCell(
        CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r),
        v is int ? IntCellValue(v) : spreadsheetText(v),
        cellStyle: style,
      );
    }
  }

  var r = 0;
  row(r++, [title], style: CellStyle(bold: true, fontSize: 14));
  row(r++, ['Studies and Awards Limited · S&A Hub · ${date.format(day)}']);
  r++;
  row(r++, [
    'Student name',
    'Status',
    'Stage',
    'Department',
    'Contact person',
    'Visa stage',
    'Latest note date',
    'No note in $studentFollowUpDays days',
    for (final col in extra) col.name,
  ], style: _header);
  for (final s in students) {
    final seen = s.full;
    row(r++, [
      s.name,
      s.status,
      s.stage.label,
      s.department,
      s.unassigned ? '' : s.contactName,
      s.visa ? 'Yes' : '',
      s.noteDate == null ? '' : date.format(s.noteDate!),
      data.quiet(s, day) ? 'Yes' : '',
      for (final col in extra)
        if (!seen && !data.shared.contains(col.name))
          ''
        else if (col.isCheck)
          s.checked(col.name) ? 'Yes' : ''
        else if (col.isDate && s.date(col.name) != null)
          date.format(s.date(col.name)!)
        else
          s.text(col.name),
    ]);
  }
  sheet.setColumnWidth(0, 28);
  for (final c in [1, 3, 4]) {
    sheet.setColumnWidth(c, 20);
  }
  final bytes = excel.save(fileName: 'students.xlsx');
  if (bytes == null) throw StateError('Excel export failed.');
  return Uint8List.fromList(bytes);
}
