import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Where the next voice message is recorded, in the system's temporary
/// files. Any left behind (the app closed while recording) go first.
Future<String> newVoiceFile() async {
  final dir = Directory(
    p.join((await getTemporaryDirectory()).path, 'sa_hub_voice'),
  );
  if (await dir.exists()) {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // One is still being let go of.
    }
  }
  await dir.create(recursive: true);
  return p.join(dir.path, '${DateTime.now().microsecondsSinceEpoch}.m4a');
}

/// What was recorded, read and not left on the device.
Future<Uint8List> takeVoiceFile(String path) async {
  try {
    return await File(path).readAsBytes();
  } finally {
    await dropVoiceFile(path);
  }
}

Future<void> dropVoiceFile(String path) async {
  try {
    await File(path).delete();
  } on FileSystemException {
    // Gone already, or it goes before the next one.
  }
}
