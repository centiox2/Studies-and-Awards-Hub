import 'dart:io';

/// Deletes the copy the camera left for this app.
Future<void> deletePhotoFile(String path) async {
  try {
    await File(path).delete();
  } catch (_) {
    // Android clears it by itself in time.
  }
}
