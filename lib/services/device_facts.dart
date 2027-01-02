import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app_info.dart';
import 'error_reporter.dart';
import 'memory_now_stub.dart'
    if (dart.library.io) 'memory_now_io.dart'
    as memory;

/// What this device is and how the app runs on it, for Insights and security
/// › Devices: its memory and processor, how long the app took to open, and
/// how many frames came late. Sent once some minutes after the app opens;
/// asked of the system only then, so it costs nothing while opening.
abstract final class DeviceFacts {
  /// The real app only: a timer that waits would hold up tests.
  static bool enabled = false;

  static const _channel = MethodChannel('sahub/device');

  /// How long after opening: by then it's being worked with.
  static const wait = Duration(minutes: 5);

  /// From the start of the program to the first screen.
  static int? startMs;

  static int _frames = 0;
  static int _late = 0;

  /// A frame that took this long to make is seen as a stutter.
  static const _lateAfter = Duration(milliseconds: 50);

  static void count(List<FrameTiming> timings) {
    for (final t in timings) {
      _frames++;
      if (t.buildDuration + t.rasterDuration > _lateAfter) _late++;
    }
  }

  /// Too few frames say nothing.
  static int? get lateFrames =>
      _frames < 300 ? null : (_late * 1000 / _frames).round();

  static Timer? _timer;
  static bool _sent = false;

  /// Sends them with [send], [wait] from now; once while the app is open.
  static void start(Future<void> Function(Map<String, Object?> facts) send) {
    if (!enabled || _sent) return;
    _timer?.cancel();
    _timer = Timer(wait, () async {
      try {
        await send(await read());
        _sent = true;
      } catch (_) {
        // (At the next start, or sign-in.)
      }
    });
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
  }

  static Future<Map<String, Object?>> read() async {
    var about = const <String, Object?>{};
    try {
      about =
          (await _channel.invokeMapMethod<String, Object?>('facts')) ?? about;
    } on MissingPluginException {
      // (A browser.)
    } on PlatformException {
      // Without them, the rest is still worth knowing.
    }
    String word(String key) => '${about[key] ?? ''}'.trim();
    final maker = word('maker'), model = word('model');
    final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
    final screen = view?.display.size ?? view?.physicalSize;
    return {
      'platform': AppInfo.platform,
      'system': word('system').isEmpty
          ? ErrorReporter.osVersion
          : word('system'),
      // ("HP HP EliteBook": once.)
      'model': model.toLowerCase().startsWith(maker.toLowerCase())
          ? model
          : '$maker $model'.trim(),
      'processor': word('processor'),
      'cores': memory.cores(),
      'memory_mb': about['memory_mb'],
      if (screen != null)
        'screen': '${screen.width.round()} × ${screen.height.round()}',
      'version': AppInfo.version,
      'start_ms': startMs,
      'app_mb': memory.nowMb(),
      'app_peak_mb': memory.peakMb(),
      'late_frames': lateFrames,
    };
  }

  @visibleForTesting
  static void reset() {
    stop();
    _sent = false;
    _frames = _late = 0;
    startMs = null;
  }
}
