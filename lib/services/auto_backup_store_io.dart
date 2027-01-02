import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

import 'auto_backup_types.dart';
import 'app_diagnostic_log.dart';
import 'backup_service.dart';

/// Windows / Android: one .json file per day in a folder, the last 30 kept.
/// The default folder is `auto_backups` next to the database.
AutoBackupStore createAutoBackupStore({
  required String databaseFile,
  String? folder,
}) {
  if (databaseFile == ':memory:' || databaseFile.isEmpty) {
    return const DisabledAutoBackupStore();
  }
  return _FolderStore(
    folder ?? p.join(p.dirname(databaseFile), 'auto_backups'),
  );
}

/// Lets the user pick another folder (e.g. OneDrive or a USB stick) on
/// desktop. Null when cancelled or not supported.
Future<String?> pickBackupFolder() async {
  if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    return null;
  }
  return FilePicker.platform.getDirectoryPath(
    dialogTitle: 'Folder for automatic backups',
  );
}

class _FolderStore extends AutoBackupStore {
  const _FolderStore(this.folder);

  final String folder;

  static const _prefix = 'client_tracker_backup_';

  @override
  String get location => folder;

  @override
  int get keep => 30;

  @override
  bool get canChooseFolder =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  Future<List<AutoBackupEntry>> list() async {
    final dir = Directory(folder);
    if (!dir.existsSync()) return const [];
    final files =
        dir
            .listSync()
            .whereType<File>()
            .where(
              (f) =>
                  p.basename(f.path).startsWith(_prefix) &&
                  f.path.endsWith('.json'),
            )
            .map(
              (f) => AutoBackupEntry(
                id: f.path,
                savedAt: _savedAt(f),
                bytes: f.lengthSync(),
              ),
            )
            .toList()
          ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return files;
  }

  static final _stamp = RegExp(
    r'(\d{4})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})_(\d{3})\.json$',
  );

  /// When it was saved, from its name: sealing an old backup later (or a
  /// sync tool touching it) changes the file's time, which mustn't make
  /// it the newest one and the next to be kept.
  static DateTime _savedAt(File f) {
    final m = _stamp.firstMatch(p.basename(f.path));
    if (m != null) {
      final n = [for (var i = 1; i <= 7; i++) int.parse(m[i]!)];
      final at = DateTime(n[0], n[1], n[2], n[3], n[4], n[5], n[6]);
      // A real date (not a name changed by hand to something else).
      if (at.month == n[1] && at.day == n[2] && at.hour == n[3]) return at;
    }
    return f.lastModifiedSync();
  }

  @override
  Future<void> save(String name, String json) async {
    Directory(folder).createSync(recursive: true);
    // Written beside it first, then renamed into place: a crash mid-write
    // never leaves a cut-off file that counts as today's backup.
    final before = DateTime.now().subtract(const Duration(hours: 1));
    for (final left in Directory(folder).listSync().whereType<File>()) {
      // (One the app was closed in the middle of.)
      final name = p.basename(left.path);
      if (name.startsWith(_prefix) &&
          name.endsWith('.json.tmp') &&
          left.lastModifiedSync().isBefore(before)) {
        _forget(left);
      }
    }
    final target = File(p.join(folder, name));
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(json, flush: true);
    await tmp.rename(target.path);
    final all = await list();
    for (final old in all.skip(keep)) {
      _forget(File(old.id));
    }
  }

  static void _forget(File old) {
    try {
      old.deleteSync();
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Old backup not deleted', e, s);
    }
  }

  @override
  Future<void> rewrite(String id, String text) async {
    if (!p.isWithin(folder, id)) return;
    // Over the old contents, so the plain text isn't left in the file's
    // blocks (best effort on SSDs and synced folders).
    File(id).writeAsStringSync(text, flush: true);
  }

  @override
  Future<String?> beginning(String id) async {
    if (!p.isWithin(folder, id)) return null;
    final f = File(id);
    return f.existsSync() ? beginningOf(f) : null;
  }

  @override
  Future<String?> read(String id) async {
    // Only files inside the backup folder.
    if (!p.isWithin(folder, id)) return null;
    final f = File(id);
    return f.existsSync() ? f.readAsStringSync() : null;
  }
}
