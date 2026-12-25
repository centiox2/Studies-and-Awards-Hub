import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../file_delivery.dart';
import 'converter_jobs.dart';
import 'converter_problem.dart';

/// Several files go into one folder of the person's choosing.
bool get savesToFolder => Platform.isWindows;

/// Files can be handed to another app (WhatsApp, Gmail).
bool get sharesFiles => Platform.isAndroid;

/// Files open in the computer's own app for them.
bool get opensFiles => Platform.isWindows;

const _share = MethodChannel('sahub/share_out');

Future<Uint8List> readFileAt(String path) => File(path).readAsBytes();

/// Saves [file] where the person says; where, or null when they changed
/// their mind. A file in [originals] (what it was made from) is never
/// written over.
Future<String?> saveConverted(
  ConvertedFile file, {
  Set<String> originals = const {},
}) async {
  final dot = file.name.lastIndexOf('.');
  final ending = dot > 0 ? file.name.substring(dot + 1) : '';
  if (!Platform.isWindows) {
    return saveFileBytes(
      dialogTitle: 'Save ${file.name}',
      defaultName: file.name,
      extensions: [if (ending.isNotEmpty) ending],
      bytes: file.bytes,
    );
  }
  var target = await FilePicker.platform.saveFile(
    dialogTitle: 'Save ${file.name}',
    fileName: file.name,
    type: FileType.custom,
    allowedExtensions: [if (ending.isNotEmpty) ending],
  );
  if (target == null) return null;
  final asked = target;
  target = withEnding(target, ending);
  final chosen = p.canonicalize(target);
  if (originals.any((o) => p.canonicalize(o) == chosen)) {
    throw const ConverterProblem(
      'That’s the original file, which is never written over. Choose '
      'another name.',
    );
  }
  // Windows asked about the name as it was typed, not about this one.
  if (target != asked && File(target).existsSync()) {
    throw ConverterProblem(
      'There’s already a “${p.basename(target)}” there. Choose another name.',
    );
  }
  try {
    await File(target).writeAsBytes(file.bytes, flush: true);
  } on FileSystemException {
    throw const ConverterProblem(
      'It couldn’t be saved there. If a file by that name is open, close it '
      'or choose another name.',
    );
  }
  return target;
}

/// [path] ending in .[ending], whatever other dots are in it ("Mr. Khan").
String withEnding(String path, String ending) =>
    ending.isEmpty || path.toLowerCase().endsWith('.${ending.toLowerCase()}')
    ? path
    : '$path.$ending';

/// Android's file chooser hands over copies: gone once they've been read.
/// (Files on a computer are read where they are, and left alone.)
Future<void> forgetPicked(Iterable<String> paths) async {
  if (!Platform.isAndroid) return;
  for (final path in paths) {
    try {
      await File(path).delete();
    } on FileSystemException {
      // Gone already.
    }
  }
}

/// Whether what's chosen are copies (see [forgetPicked]).
bool get picksCopies => Platform.isAndroid;

/// Saves [files] in a folder; how many, or null when none was chosen. A
/// name that's taken gets a number: nothing there is written over.
Future<int?> saveAllToFolder(List<ConvertedFile> files) async {
  final folder = await FilePicker.platform.getDirectoryPath(
    dialogTitle: 'Save ${files.length} files in',
  );
  if (folder == null) return null;
  var saved = 0;
  for (final f in files) {
    final base = p.basenameWithoutExtension(f.name);
    final ending = p.extension(f.name);
    var target = File(p.join(folder, f.name));
    for (var i = 2; await target.exists(); i++) {
      target = File(p.join(folder, '$base ($i)$ending'));
    }
    try {
      await target.writeAsBytes(f.bytes, flush: true);
    } on FileSystemException {
      throw ConverterProblem(
        saved == 0
            ? 'Files can’t be saved in that folder. Choose another.'
            : 'Only $saved of ${files.length} could be saved: the folder '
                  'may be full.',
      );
    }
    saved++;
  }
  return saved;
}

Future<bool> openConverted(ConvertedFile file) =>
    launchFileBytes(name: file.name, bytes: file.bytes);

/// Hands [files] to another app. The copies it reads are deleted the next
/// time something is shared, or after a day.
Future<bool> shareConverted(List<ConvertedFile> files) async {
  if (!Platform.isAndroid) return false;
  final dir = Directory(
    p.join((await getTemporaryDirectory()).path, 'converted'),
  );
  await clearSharedCopies();
  await dir.create(recursive: true);
  final paths = <String>[];
  for (final (i, f) in files.indexed) {
    // Each in its own folder: the other app shows the name.
    final own = await Directory(p.join(dir.path, '$i')).create();
    final safe = f.name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_');
    final file = File(p.join(own.path, safe));
    await file.writeAsBytes(f.bytes, flush: true);
    paths.add(file.path);
  }
  return await _share.invokeMethod<bool>('files', paths) ?? false;
}

/// Deletes copies made for sharing before.
Future<void> clearSharedCopies() async {
  if (!Platform.isAndroid) return;
  try {
    final dir = Directory(
      p.join((await getTemporaryDirectory()).path, 'converted'),
    );
    if (await dir.exists()) await dir.delete(recursive: true);
  } on FileSystemException {
    // Still being read: next time.
  }
}
