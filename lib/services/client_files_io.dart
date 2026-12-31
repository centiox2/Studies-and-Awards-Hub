import 'dart:io';
import 'dart:typed_data';

import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'risky_files.dart';

/// Copies a file, as File Explorer does: pasting it in a chat attaches it.
/// (The clipboard keeps where it is, so the copy stays until the next one.)
Future<bool> copyFileOut(String name, Uint8List bytes) async {
  final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  if (safe.isEmpty || riskyFileName(safe)) return false;
  final all = Directory(
    p.join((await getTemporaryDirectory()).path, 'sa_hub_copied'),
  );
  try {
    if (await all.exists()) await all.delete(recursive: true);
  } on FileSystemException {
    // The one before is still being sent.
  }
  final dir = Directory(
    p.join(all.path, '${DateTime.now().microsecondsSinceEpoch}'),
  );
  await dir.create(recursive: true);
  final file = File(p.join(dir.path, safe));
  await file.writeAsBytes(bytes, flush: true);
  return Pasteboard.writeFiles([file.path]);
}

Future<bool> copyPictureOut(Uint8List png) async {
  await Pasteboard.writeImage(png);
  return true;
}
