import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'jpeg_encoder.dart';

/// The longest side of a profile photo, in pixels.
const profilePhotoSize = 256;

/// The most a profile photo may be after shrinking (the server takes up
/// to 64 KB).
const profilePhotoMaxBytes = 60 * 1024;

/// Why a picture couldn't be made into a profile photo.
class ProfilePhotoException implements Exception {
  const ProfilePhotoException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Lets the person choose a picture; its bytes, or null when they didn't.
/// Tests set [debugPick] to stand in for the file chooser.
Future<Uint8List?> pickProfilePicture() async {
  if (debugPick case final pick?) return pick();
  final picked = await FilePicker.platform.pickFiles(
    dialogTitle: 'Choose a photo',
    type: FileType.image,
    withData: true,
  );
  final file = picked?.files.firstOrNull;
  if (file == null) return null;
  if (file.size > 25 * 1024 * 1024) {
    throw const ProfilePhotoException(
      'That picture is too big. Choose one under 25 MB.',
    );
  }
  return file.bytes;
}

/// Stands in for the file chooser in tests.
Future<Uint8List?> Function()? debugPick;

/// [picture] (any kind Flutter reads: JPEG, PNG, WebP, GIF, BMP…) cut to
/// a square from its middle, shrunk to [size] pixels at most and saved as
/// a JPEG of [maxBytes] at most (a lower quality, then smaller, when it
/// would be bigger). See-through parts become white.
Future<Uint8List> squareProfilePhoto(
  Uint8List picture, {
  int size = profilePhotoSize,
  int maxBytes = profilePhotoMaxBytes,
}) async {
  ui.Image image;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(picture);
    // Decoded no bigger than needed: a phone's 12-megapixel photo would
    // otherwise take a lot of memory.
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) {
        final short = math.min(w, h);
        if (short <= size * 2) return ui.TargetImageSize(width: w, height: h);
        final scale = size * 2 / short;
        return ui.TargetImageSize(
          width: (w * scale).round(),
          height: (h * scale).round(),
        );
      },
    );
    image = (await codec.getNextFrame()).image;
    codec.dispose();
  } catch (_) {
    throw const ProfilePhotoException(
      'That file isn’t a picture S&A Hub can read. Try a JPEG or PNG.',
    );
  }
  try {
    var side = math.min(size, math.min(image.width, image.height));
    for (var attempt = 0; attempt < 4; attempt++) {
      final rgba = await _square(image, side);
      for (final quality in const [86, 76, 66, 56]) {
        final jpeg = encodeJpeg(rgba, side, side, quality: quality);
        if (jpeg.length <= maxBytes) return jpeg;
      }
      side = (side * 0.75).round();
    }
    throw const ProfilePhotoException(
      'That picture couldn’t be made small enough. Try another one.',
    );
  } finally {
    image.dispose();
  }
}

/// The middle square of [image], [side] pixels across, as RGBA bytes.
Future<Uint8List> _square(ui.Image image, int side) async {
  final short = math.min(image.width, image.height).toDouble();
  final src = Rect.fromLTWH(
    (image.width - short) / 2,
    (image.height - short) / 2,
    short,
    short,
  );
  final dst = Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble());
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawRect(dst, Paint()..color = const Color(0xFFFFFFFF))
    ..drawImageRect(
      image,
      src,
      dst,
      Paint()..filterQuality = FilterQuality.medium,
    );
  final picture = recorder.endRecording();
  final small = await picture.toImage(side, side);
  picture.dispose();
  try {
    final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) {
      throw const ProfilePhotoException('The picture couldn’t be read.');
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    small.dispose();
  }
}
