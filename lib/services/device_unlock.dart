import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth_windows/local_auth_windows.dart';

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

  static const _android = MethodChannel('sahub/unlock');

  static bool get _onAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool get _onWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// Whether there is one here at all.
  bool get here => _onAndroid || _onWindows;

  /// Whether it's set up on this device.
  Future<bool> available() async {
    try {
      if (_onAndroid) {
        return await _android.invokeMethod<bool>('available') ?? false;
      }
      if (_onWindows) return await LocalAuthWindows().isDeviceSupported();
    } catch (_) {
      // Then it can't be used.
    }
    return false;
  }

  /// Asks, with [title] over it.
  Future<UnlockAnswer> ask(String title) async {
    try {
      if (_onAndroid) {
        final said = await _android.invokeMethod<String>('ask', {
          'title': title,
        });
        return switch (said) {
          'yes' => UnlockAnswer.yes,
          'no' => UnlockAnswer.no,
          _ => UnlockAnswer.cannot,
        };
      }
      if (_onWindows) {
        final ok = await LocalAuthWindows().authenticate(
          localizedReason: title,
          authMessages: const [],
        );
        return ok ? UnlockAnswer.yes : UnlockAnswer.no;
      }
    } catch (_) {
      return UnlockAnswer.cannot;
    }
    return UnlockAnswer.cannot;
  }
}

final deviceUnlockProvider = Provider<DeviceUnlock>(
  (ref) => const DeviceUnlock(),
);
