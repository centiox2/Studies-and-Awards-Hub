import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'alert_sound.dart';
import 'desktop_shell.dart';
import 'push_setup.dart';

/// Windows (windows/runner/alert_sound.cpp) and Android (PushSetup.kt).
/// Both keep quiet on silent or Do not disturb unless [anyway].
Future<bool> playAlertSound(
  AlertSound sound, {
  double volume = 1,
  bool anyway = false,
}) async {
  switch (defaultTargetPlatform) {
    case TargetPlatform.windows:
      final wav = await rootBundle.load(sound.asset);
      return await DesktopShell.channel.invokeMethod<bool>('playSound', {
            'wav': atVolume(Uint8List.sublistView(wav), volume),
            'anyway': anyway,
          }) ??
          false;
    case TargetPlatform.android:
      return await PushSetup.channel.invokeMethod<bool>('playSound', {
            'name': sound.name,
            'volume': volume,
            'anyway': anyway,
          }) ??
          false;
    default:
      return false;
  }
}
