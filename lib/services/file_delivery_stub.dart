import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Fallback for unsupported targets; replaced by the conditional import.
Future<String?> saveFileBytes({
  required String dialogTitle,
  required String defaultName,
  required List<String> extensions,
  required Uint8List bytes,
  bool fromOthers = false,
}) async {
  throw UnsupportedError('Saving files is not supported on this platform.');
}

Future<Uint8List?> openFileBytes({
  required String dialogTitle,
  required List<String> extensions,
}) async {
  throw UnsupportedError('Opening files is not supported on this platform.');
}

bool get isDesktopFiles => false;

/// Opens [bytes] as [name] in the app the computer uses for that kind of
/// file. False where that isn't possible (then save a copy instead).
Future<bool> launchFileBytes({
  required String name,
  required Uint8List bytes,
}) async => false;

/// What's in [f], which the file chooser gave: read only now, so several
/// chosen at once aren't all in memory together. Null: it can't be read.
Future<Uint8List?> readPicked(PlatformFile f) async => f.bytes;

/// A browser has no path to read later: the chooser reads it.
const pickWithData = true;
