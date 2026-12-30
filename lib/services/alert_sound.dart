/// The sound of a notification: which one (Settings › Notifications, kept
/// on this device), when it plays, and Android's channels for it.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';
import '../models/notify_settings.dart';
import 'kept_notify_settings.dart';
import 'alert_sound_native.dart'
    if (dart.library.js_interop) 'alert_sound_web.dart'
    as impl;

/// The device's own notification sound, as every other app's, or one of
/// ours, made by tool/make_sounds.dart: assets/sounds/NAME.wav and
/// Android's res/raw/sahub_NAME.wav. Android keeps the sound a channel was
/// made with, so to change one, add it under a new name.
enum AlertSound {
  system('System sound'),
  chime('Chime'),
  marimba('Marimba'),
  bell('Bell'),
  pop('Pop'),
  off('No sound');

  const AlertSound(this.label);
  final String label;

  /// (A browser has no notification sound of its own.)
  String get asset => 'assets/sounds/${this == system ? chime.name : name}.wav';

  /// Android's channel for notifications with this sound (push-sender sends
  /// to it once this phone has registered it).
  String get channel => 'sahub_alerts_v2_$name';

  static AlertSound of(String? name) =>
      values.where((s) => s.name == name).firstOrNull ?? system;
}

/// Android: the second and later ones of a burst, and to-dos due in quiet
/// hours. No sound, and nothing across the top of the screen.
const quietChannel = 'sahub_quiet';

const alertSoundPref = 'notify.sound';
AlertSound alertSoundOf(UiPrefs prefs) =>
    AlertSound.of(prefs.get(alertSoundPref));

/// A softer sound with S&A Hub open and in front (on unless switched off).
const alertSoundInFrontPref = 'notify.sound.front';
bool alertSoundInFront(UiPrefs prefs) =>
    prefs.get(alertSoundInFrontPref) != 'off';

/// Plays a sound; false when the device wouldn't (on silent, Do not
/// disturb, or a browser before the first click). [anyway]: the person
/// asked to hear it now.
typedef AlertPlayer = Future<bool> Function(
  AlertSound sound, {
  double volume,
  bool anyway,
});

/// The device's player, in the real app only (main() turns it on): nothing
/// plays in tests unless they put in their own.
final alertPlayerProvider = Provider<AlertPlayer?>(
  (ref) => AlertSounds.enabled ? impl.playAlertSound : null,
);

final alertSoundsProvider = Provider<AlertSounds>(AlertSounds.new);

class AlertSounds {
  AlertSounds(this._ref);
  final Ref _ref;

  /// Set by main() for the real app.
  static bool enabled = false;

  /// What arrives within this of the last sound is part of the same burst.
  static const gap = Duration(seconds: 4);
  static const frontVolume = .35;

  DateTime? _last;

  /// A notification was shown: its sound, unless switched off, in quiet
  /// hours, or one has only just played. [front]: the app is open and in
  /// front (softer, with a switch of its own).
  Future<bool> alert({required bool front, DateTime? now}) async {
    final prefs = _ref.read(uiPrefProvider);
    final sound = alertSoundOf(prefs);
    if (sound == AlertSound.off || (front && !alertSoundInFront(prefs))) {
      return false;
    }
    final at = now ?? DateTime.now();
    final NotifySettings? settings = keptNotifySettings(
      prefs,
      _ref.read(currentUserProvider)?.id,
    );
    if (settings?.quietAt(at) ?? false) return false;
    final last = _last;
    if (last != null && at.difference(last).abs() < gap) return false;
    _last = at;
    return _play(sound, volume: front ? frontVolume : 1);
  }

  /// Settings › Preview: always, as loud as it will be.
  Future<bool> preview(AlertSound sound) => sound == AlertSound.off
      ? Future.value(false)
      : _play(sound, anyway: true);

  Future<bool> _play(
    AlertSound sound, {
    double volume = 1,
    bool anyway = false,
  }) async {
    try {
      return await _ref
              .read(alertPlayerProvider)
              ?.call(sound, volume: volume, anyway: anyway) ??
          false;
    } catch (_) {
      // No speaker, or an older window: the notification still shows.
      return false;
    }
  }
}

/// A 16-bit WAV (as tool/make_sounds.dart writes them) at [volume] of its
/// loudness: Windows plays a sound in memory as it is.
Uint8List atVolume(Uint8List wav, double volume) {
  if (volume >= 1 || wav.length < 44) return wav;
  final out = Uint8List.fromList(wav);
  final data = ByteData.sublistView(out);
  for (var i = 44; i + 1 < out.length; i += 2) {
    data.setInt16(
      i,
      (data.getInt16(i, Endian.little) * volume).round(),
      Endian.little,
    );
  }
  return out;
}
