import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:web/web.dart' as web;

import 'alert_sound.dart';

/// Browsers: allowed once the page has been clicked or typed in; before
/// that (or with the tab muted) nothing is heard.
Future<bool> playAlertSound(
  AlertSound sound, {
  double volume = 1,
  bool anyway = false,
}) async {
  final audio = web.HTMLAudioElement()
    ..src = ui_web.assetManager.getAssetUrl(sound.asset)
    ..volume = volume;
  try {
    await audio.play().toDart;
    return true;
  } catch (_) {
    return false;
  }
}
