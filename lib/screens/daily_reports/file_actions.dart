import 'dart:typed_data';

import '../../models/daily_report.dart';
import '../../services/file_delivery.dart';

/// Saves a copy of a file someone attached where the person chooses.
Future<void> saveReportFile(ReportFile f, Uint8List bytes) async {
  final name = f.openName;
  final dot = name.lastIndexOf('.');
  await saveFileBytes(
    dialogTitle: 'Save $name',
    defaultName: name,
    extensions: [if (dot > 0) name.substring(dot + 1)],
    bytes: bytes,
    fromOthers: true,
  );
}

/// Hands it to the computer's app for it (or saves it, where that can't be
/// done).
Future<void> openReportFile(ReportFile f, Uint8List bytes) async {
  final opened = await launchFileBytes(name: f.openName, bytes: bytes);
  if (!opened) await saveReportFile(f, bytes);
}
