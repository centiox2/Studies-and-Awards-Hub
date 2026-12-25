import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'camera_photo_stub.dart'
    if (dart.library.io) 'camera_photo_io.dart'
    as files;

/// Whether this device has a camera app to take a photo with (Android).
bool get cameraPhotoSupported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

final cameraPhotoProvider = Provider<CameraPhoto>((_) => const CameraPhoto());

/// Photos from the phone's or tablet's own camera app. This app never sees
/// the camera itself, so it needs no permission for it.
class CameraPhoto {
  const CameraPhoto();

  /// Large enough to read a page of a document, small enough to send from
  /// a phone.
  static const _options = ImagePickerOptions(
    maxWidth: 2400,
    maxHeight: 2400,
    imageQuality: 85,
  );

  /// Opens the camera. Null: nothing was taken.
  Future<Uint8List?> take() async => _read(
    await ImagePickerAndroid().getImageFromSource(
      source: ImageSource.camera,
      options: _options,
    ),
  );

  /// A photo taken while Android had closed this app to make room for the
  /// camera.
  Future<Uint8List?> lost() async {
    final lost = await ImagePickerAndroid().getLostData();
    return lost.isEmpty ? null : _read(lost.file);
  }

  /// Read, and not left lying about on the device.
  static Future<Uint8List?> _read(XFile? file) async {
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    await files.deletePhotoFile(file.path);
    return bytes.isEmpty ? null : bytes;
  }
}

/// Why no photo could be taken, in words.
String describeCameraError(Object e) =>
    switch (e is PlatformException ? e.code : '') {
      'no_available_camera' => 'No camera app was found on this device.',
      'camera_access_denied' =>
        'The camera isn’t allowed. Turn it on in Android’s Settings › Apps › '
            'S&A Hub › Permissions, then try again.',
      _ => 'The camera didn’t open. Try again.',
    };
