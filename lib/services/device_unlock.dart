import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What came of asking the device who it is.
enum UnlockAnswer {
  yes,

  /// Closed, or not them.
  no,

  /// The device can't ask: it has no PIN, or Windows Hello isn't set up.
  cannot,
}

/// The device's own way to know its person: fingerprint, face, PIN or
/// Windows Hello. The app never sees any of it, only the answer.
class DeviceUnlock {
  const DeviceUnlock();

  /// DeviceUnlock.kt on Android, unlock.cpp on Windows.
  static const _device = MethodChannel('sahub/unlock');

  /// Whether there is one here at all.
  bool get here =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.windows);

  /// Whether it's set up on this device.
  Future<bool> available() async {
    if (!here) return false;
    try {
      return await _device.invokeMethod<String>('available') == 'yes';
    } catch (_) {
      return false;
    }
  }

  /// Asks, with [title] over it.
  Future<UnlockAnswer> ask(String title) async {
    if (!here) return UnlockAnswer.cannot;
    try {
      final said = await _device.invokeMethod<String>('ask', {'title': title});
      return switch (said) {
        'yes' => UnlockAnswer.yes,
        'no' => UnlockAnswer.no,
        _ => UnlockAnswer.cannot,
      };
    } catch (_) {
      return UnlockAnswer.cannot;
    }
  }
}

final deviceUnlockProvider = Provider<DeviceUnlock>(
  (ref) => const DeviceUnlock(),
);
