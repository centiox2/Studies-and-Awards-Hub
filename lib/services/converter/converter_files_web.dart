import 'dart:typed_data';

import '../file_delivery.dart';
import 'converter_jobs.dart';

/// Several files go into one folder of the person's choosing.
bool get savesToFolder => false;

/// Files can be handed to another app (WhatsApp, Gmail).
bool get sharesFiles => false;

/// Files open in the computer's own app for them.
bool get opensFiles => false;

Future<Uint8List> readFileAt(String path) =>
    throw UnsupportedError('Files are picked in the browser');

/// Saves [file] where the person says; where, or null when they changed
/// their mind. (A browser puts it with its downloads.)
Future<String?> saveConverted(
  ConvertedFile file, {
  Set<String> originals = const {},
}) {
  final dot = file.name.lastIndexOf('.');
  return saveFileBytes(
    dialogTitle: 'Save ${file.name}',
    defaultName: file.name,
    extensions: [if (dot > 0) file.name.substring(dot + 1)],
    bytes: file.bytes,
  );
}

/// Saves [files] in a folder; how many, or null when none was chosen.
Future<int?> saveAllToFolder(List<ConvertedFile> files) async => null;

Future<bool> openConverted(ConvertedFile file) async => false;

Future<bool> shareConverted(List<ConvertedFile> files) async => false;

Future<void> forgetPicked(Iterable<String> paths) async {}

bool get picksCopies => false;
