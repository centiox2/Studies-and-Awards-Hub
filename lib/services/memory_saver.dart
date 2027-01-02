import 'dart:async';
import 'dart:io' show ProcessInfo;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_visibility.dart';
import '../state/providers.dart' show databaseProvider;
import 'app_diagnostic_log.dart';
import 'desktop_shell.dart';

/// Gives memory back while nobody is looking. Hidden for [after] (in the
/// tray, or minimised), the app goes *dormant*: only the current page is
/// kept ([KeptPages.dormant]), pictures are let go, the drawing engine's
/// cache is emptied and Windows is told it can take the rest back. Shown
/// again, it wakes at once (pages are built again as they're opened).
///
/// Notifications and sync carry on: they don't live in the pages.
final dormantProvider = NotifierProvider<Dormancy, bool>(Dormancy.new);

/// Settings › Appearance › Lighter on this device, for a slow computer or
/// phone: nothing moves (app.dart and [AppBinding]), only the page before is
/// kept open, and the picture and drawing caches are half the size.
abstract final class Lighter {
  static bool _on = false;
  static bool get on => _on;

  /// Pictures no longer on the screen: half of what's usual (100 MB) is
  /// plenty for avatars, news photos and files.
  static int get pictureBytes => (_on ? 24 : 48) << 20;

  /// At start, and when the setting changes.
  static void set(bool on) {
    _on = on;
    PaintingBinding.instance.imageCache.maximumSizeBytes = pictureBytes;
    GraphicsCache.inUse();
  }
}

/// Flutter's own movements (pages and windows opening, ripples) follow this
/// rather than MediaQuery: they're cut short too when [Lighter] is on, as
/// they are when the device itself asks for less motion.
class AppBinding extends WidgetsFlutterBinding {
  @override
  bool get disableAnimations => Lighter.on || super.disableAnimations;
}

class Dormancy extends Notifier<bool> {
  /// How long the window stays hidden before memory is given back: a quick
  /// minimise and back costs nothing.
  static Duration get after =>
      Lighter.on ? const Duration(seconds: 30) : const Duration(minutes: 2);

  /// Open, but someone works in another program: what was drawn is let go
  /// after this long. It's drawn again when it changes.
  static const unused = Duration(minutes: 1);

  Timer? _timer;
  Timer? _trim;
  Timer? _rest;

  @override
  bool build() {
    ref.onDispose(() {
      _timer?.cancel();
      _trim?.cancel();
      _rest?.cancel();
    });
    ref.listen(appInFrontProvider, (_, front) {
      _rest?.cancel();
      if (!front) {
        _rest = Timer(unused, () {
          if (!ref.mounted || state) return;
          GraphicsCache.empty();
          GraphicsCache.inUse();
        });
      }
    });
    ref.listen(appVisibleProvider, (before, visible) {
      _timer?.cancel();
      _trim?.cancel();
      if (visible) {
        if (state) {
          state = false;
          GraphicsCache.inUse();
        }
        return;
      }
      // Nothing is drawn while the window is hidden: one frame, so the
      // pages hear they're hidden and pause (they catch up when shown).
      SchedulerBinding.instance.scheduleForcedFrame();
      _timer = Timer(after, _sleep);
    });
    return false;
  }

  void _sleep() {
    if (!ref.mounted || ref.read(appVisibleProvider)) return;
    state = true;
    // The other pages go in this frame…
    SchedulerBinding.instance.scheduleForcedFrame();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!ref.mounted || !state) return;
      // …then their pictures and the engine's drawing cache…
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      GraphicsCache.empty();
      // …the pages of the database kept at hand…
      if (ref.exists(databaseProvider)) {
        try {
          ref.read(databaseProvider).raw.execute('PRAGMA shrink_memory;');
        } catch (_) {
          // Busy, or closed: they stay.
        }
      }
      // …and, a moment later (once they're freed), Windows takes back
      // what isn't being used.
      _trim?.cancel();
      _trim = Timer(const Duration(seconds: 5), () {
        if (ref.mounted && state) unawaited(DesktopShell.trimMemory());
      });
    });
  }
}

/// Notes in the device log (Settings › Problems) when the app's memory has
/// climbed, written to the disk at once: after a computer has frozen and
/// been switched off, it shows whether the app was growing, and on which
/// page.
class MemoryNotes {
  MemoryNotes({int Function()? measure, this.write})
    : _measure = measure ?? (() => ProcessInfo.currentRss);

  final int Function() _measure;
  final Future<void> Function()? write;

  static const _mb = 1 << 20;

  /// Below this nothing is noted; above it, each further [step].
  static const from = 700 * _mb;
  static const step = 150 * _mb;

  int _noted = from - step;
  Timer? _timer;

  /// The one main() started, if any.
  static MemoryNotes? active;

  void start() => _every(const Duration(seconds: 5));

  /// Hidden, hardly anything happens: a look a minute is enough.
  void hidden(bool on) =>
      _every(on ? const Duration(minutes: 1) : const Duration(seconds: 5));

  void _every(Duration time) {
    _timer?.cancel();
    _timer = Timer.periodic(time, (_) => look());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void look() {
    final now = _measure();
    // Well down again: the next climb is noted too.
    if (now < _noted - step) _noted = now < from ? from - step : now;
    if (now < _noted + step) return;
    _noted = now;
    AppDiagnosticLog.record(DiagnosticEvent.memoryHigh, '${now ~/ _mb}mb');
    unawaited(write?.call());
  }
}

/// The drawing engine keeps textures it may draw again. By default it may
/// keep twelve screens' worth; on a 3000×2000 screen that's about 290 MB,
/// which on a laptop's shared graphics memory comes out of the RAM. Six
/// screens' worth is plenty for scrolling back and forth.
abstract final class GraphicsCache {
  /// Set by main() on Windows.
  static bool enabled = false;

  static int get _inUseBytes {
    final display = PlatformDispatcher.instance.displays.firstOrNull;
    final size = display?.size;
    final pixels = size == null
        ? 1920 * 1080
        : (size.width * size.height).round();
    final screens = Lighter.on ? 3 : 6;
    return (pixels * 4 * screens).clamp(
      (Lighter.on ? 24 : 48) << 20,
      (Lighter.on ? 80 : 160) << 20,
    );
  }

  /// The cap while the window is showing.
  static void inUse() => _set(_inUseBytes);

  /// Dormant: nothing kept (it fills again as the window is drawn).
  static void empty() => _set(0);

  static void _set(int bytes) {
    if (!enabled) return;
    unawaited(
      SystemChannels.skia
          .invokeMethod<void>('Skia.setResourceCacheMaxBytes', bytes)
          .catchError((_) {
            // A renderer without this cache: nothing to set.
          }),
    );
  }
}
