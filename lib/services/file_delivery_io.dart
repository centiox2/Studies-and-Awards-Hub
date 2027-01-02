import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'risky_files.dart';

/// Saves [bytes] via a native save dialog. Returns the path, or null if the
/// user cancelled. (io platforms: Windows, Android, iOS.) [fromOthers]: a
/// file someone else sent, marked as from the internet on Windows.
Future<String?> saveFileBytes({
  required String dialogTitle,
  required String defaultName,
  required List<String> extensions,
  required Uint8List bytes,
  bool fromOthers = false,
}) async {
  // On Android and iOS the picker hands back a document the app may not be
  // able to open as a path (scoped storage), so it writes the bytes itself.
  // On desktop it returns a path and the file is written here.
  final mobile = Platform.isAndroid || Platform.isIOS;
  final target = await FilePicker.platform.saveFile(
    dialogTitle: dialogTitle,
    fileName: defaultName,
    type: FileType.custom,
    allowedExtensions: extensions,
    bytes: mobile ? bytes : null,
  );
  if (target == null) return null;
  if (!mobile) {
    File(target)
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    // Someone else's file (a task's or Drive's) keeps the internet mark.
    if (fromOthers) await markFromInternet(target);
  }
  return target;
}

/// What's in [f], which the file chooser gave: read only now, so several
/// chosen at once aren't all in memory together. Null: it can't be read.
Future<Uint8List?> readPicked(PlatformFile f) async {
  final bytes = f.bytes;
  final path = f.path;
  if (bytes != null || path == null) return bytes;
  try {
    return await File(path).readAsBytes();
  } on FileSystemException {
    return null;
  }
}

/// The chooser leaves reading to [readPicked].
const pickWithData = false;

/// Opens a user-picked file and returns its bytes, or null if cancelled.
Future<Uint8List?> openFileBytes({
  required String dialogTitle,
  required List<String> extensions,
}) async {
  final picked = await FilePicker.platform.pickFiles(
    dialogTitle: dialogTitle,
    type: FileType.custom,
    allowedExtensions: extensions,
    withData: true,
  );
  // Some platforms return an empty list instead of null on cancel.
  if (picked == null || picked.files.isEmpty) return null;
  final data = picked.files.single.bytes;
  if (data != null) return data;
  final path = picked.files.single.path;
  if (path != null) return File(path).readAsBytesSync();
  return null;
}

/// True when files are real OS files (enables the io-only auto-backups UI
/// copy in Settings).
bool get isDesktopFiles => true;

/// Writes [bytes] as [name] to a folder of this app's in the system's
/// temporary files and opens it in the app the computer uses for that
/// kind of file (Word for .docx, a PDF reader for .pdf, ...). Desktop
/// only; false on a phone (save a copy there instead) or if nothing
/// opened it. A program or script (riskyFileName) is never opened: the
/// caller offers to save it instead, so it can't run by a click.
Future<bool> launchFileBytes({
  required String name,
  required Uint8List bytes,
}) async {
  if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
    return false;
  }
  if (riskyFileName(name)) return false;
  final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  // Checked again as it will be written: the cleaning mustn't make one.
  if (riskyFileName(safe)) return false;
  final all = Directory(
    p.join((await getTemporaryDirectory()).path, 'sa_hub_files'),
  );
  await _clearOld(all);
  final dir = Directory(
    p.join(all.path, '${DateTime.now().microsecondsSinceEpoch}'),
  );
  await dir.create(recursive: true);
  final file = File(p.join(dir.path, safe.isEmpty ? 'file' : safe));
  await file.writeAsBytes(bytes, flush: true);
  await markFromInternet(file.path);
  return launchUrl(Uri.file(file.path));
}

/// Files opened more than a day ago (closed by now) are deleted, so the
/// copies don't pile up in the temporary files. Best effort: one still
/// open in Word just stays until next time.
Future<void> _clearOld(Directory all) async {
  if (!await all.exists()) return;
  final before = DateTime.now().subtract(const Duration(days: 1));
  try {
    await for (final e in all.list()) {
      final made = int.tryParse(p.basename(e.path));
      if (e is! Directory || made == null) continue;
      if (DateTime.fromMicrosecondsSinceEpoch(made).isAfter(before)) continue;
      try {
        await e.delete(recursive: true);
      } on FileSystemException {
        // Still open somewhere.
      }
    }
  } on FileSystemException {
    // The folder went away meanwhile.
  }
}

/// Marks a file as downloaded from the internet (Windows' "Mark of the
/// Web"), so Word and Excel open it in Protected View and block its
/// macros, as they would for an email attachment. Not needed elsewhere;
/// a drive that can't keep the mark (FAT, network) just goes without.
Future<void> markFromInternet(String path) async {
  if (!Platform.isWindows) return;
  try {
    await File('$path:Zone.Identifier')
        .writeAsString('[ZoneTransfer]\r\nZoneId=3\r\n', flush: true);
  } catch (_) {}
}
