import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../app_info.dart';
import 'usage_words.dart';

/// Counts how the app is used (docs/app-insights.md): which pages, for how
/// long, which buttons, the way from page to page, and forms opened but
/// never saved. Only the names the app's own source gives its parts are
/// kept ([usageWords]), never what someone typed or whom it was about.
///
/// Nothing is counted until an admin has switched it on, which the server
/// says ([start]). What's counted is a few small numbers in memory, sent
/// together every couple of minutes while the app is being used.
abstract final class Usage {
  /// Sends a batch; what the server answers says whether to go on.
  static Future<Object?> Function(Map<String, Object?> batch)? _send;

  /// Nothing pressed or moved for this long: they're doing something else,
  /// and the time isn't counted.
  static const idle = Duration(minutes: 3);
  static const every = Duration(minutes: 2);
  static const _maxSteps = 400;
  static const _maxCounts = 400;

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  static bool get on => _send != null;

  static String _code = '';
  static int _batch = 0;
  static DateTime _began = DateTime(0);
  static DateTime _last = DateTime(0);
  static bool _away = false;
  static String _page = '';

  /// Milliseconds on the page not yet counted, and altogether.
  static int _pageMs = 0;
  static int _activeMs = 0;

  static final _counts = <(String, String), (int, int)>{};
  static final _steps = <List<Object>>[];

  /// A batch that didn't arrive: sent again, as it is, before the next.
  static Map<String, Object?>? _waiting;
  static Timer? _timer;
  static Future<void>? _sending;

  /// Starts a visit: on [page], sending with [send].
  static void start(
    Future<Object?> Function(Map<String, Object?> batch) send, {
    String page = '',
  }) {
    stop();
    _send = send;
    final random = Random.secure();
    _code = List.generate(
      14,
      (_) => 'abcdefghjkmnpqrstuvwxyz23456789'[random.nextInt(31)],
    ).join();
    _began = _last = now();
    if (page.isNotEmpty) Usage.page(page);
  }

  /// Forgets what wasn't sent ([flush] first to keep it).
  static void stop() {
    _send = null;
    _timer?.cancel();
    _timer = null;
    _waiting = null;
    _counts.clear();
    _steps.clear();
    _batch = 0;
    _page = '';
    _pageMs = _activeMs = 0;
    _away = false;
  }

  /// Something moved or was pressed (every pointer event comes here: only
  /// sums).
  static void touch() {
    if (_send == null || _away) return;
    final at = now();
    final gap = at.difference(_last);
    if (gap < const Duration(seconds: 1)) return;
    final counted = gap > idle ? idle : gap;
    _pageMs += counted.inMilliseconds;
    _activeMs += counted.inMilliseconds;
    if (gap > idle) {
      _step('away', '', _last.add(idle));
      _step('back', '', at);
    }
    _last = at;
  }

  static void page(String name) {
    if (_send == null || name == _page) return;
    touch();
    _countPage();
    if (_page.isNotEmpty) _count('move', '$_page>$name');
    _page = name;
    _count('page', name);
    _step('page', name);
  }

  /// A control with [key] was pressed.
  static void tap(String key) {
    if (_send == null) return;
    touch();
    final word = wordOf(key);
    if (word == null) return;
    if (_page.isNotEmpty) _count('feature', '$_page/$word');
    _step('tap', word);
  }

  /// A window, menu or page opened ([what]) or closed.
  static void opened(String what) => _step('open', what);
  static void closed(String what) => _step('close', what);

  /// Someone was shown that something didn't work.
  static void problem() => _step('error', '');

  /// An error in the app itself.
  static void crashed() => _step('crash', '');

  /// The app stood still for [seconds].
  static void slow(int seconds) => _step('slow', '$seconds');

  /// Opens a form with [open], and counts whether it was saved: by what it
  /// comes back with (something, or true), or by [saved].
  static Future<T?> form<T>(String name, Future<T?> Function() open) async {
    if (_send == null) return open();
    touch();
    _count('form', name);
    _step('form', name);
    final before = _activeMs;
    final result = await open();
    if (_send == null) return result;
    touch();
    _count('form', name, uses: 0, ms: max(0, _activeMs - before));
    if (result != null && result != false) saved(name);
    return result;
  }

  static void saved(String name) {
    if (_send == null) return;
    _count('form_done', name);
    _step('done', name);
  }

  /// Out of sight: what there is goes now.
  static void away() {
    if (_send == null || _away) return;
    touch();
    _step('away', '');
    _away = true;
    unawaited(flush());
  }

  static void back() {
    if (_send == null || !_away) return;
    _away = false;
    _last = now();
    _step('back', '');
  }

  /// The app's own name in [key] (`board-card-123` is board-card); null
  /// when there is none, or it's only what the press landed on beside
  /// everything else (a list, a pane).
  static String? wordOf(String key) {
    if (_background.hasMatch(key)) return null;
    var word = key;
    while (true) {
      if (word.length > 1 && usageWords.contains('\n$word\n')) return word;
      final cut = word.lastIndexOf(RegExp('[-_.:]'));
      if (cut <= 0) return null;
      word = word.substring(0, cut);
    }
  }

  static final _background = RegExp(
    r'(^|-)(scroll|viewport|pane|panel|list|view|body|sheet|dialog|window|page|rows|content|shell)$',
  );

  static void _countPage() {
    if (_page.isNotEmpty && _pageMs > 0) {
      _count('page', _page, uses: 0, ms: _pageMs);
    }
    _pageMs = 0;
  }

  static void _count(String kind, String name, {int uses = 1, int ms = 0}) {
    final had = _counts[(kind, name)];
    if (had == null && _counts.length >= _maxCounts) return;
    _counts[(kind, name)] = ((had?.$1 ?? 0) + uses, (had?.$2 ?? 0) + ms);
    _soon();
  }

  static void _step(String what, String name, [DateTime? at]) {
    if (_send == null || _steps.length >= _maxSteps) return;
    _steps.add([_since(at ?? now()), what, name]);
    _soon();
  }

  static int _since(DateTime at) => max(0, at.difference(_began).inSeconds);

  /// The timer runs only while there's something to send.
  static void _soon() {
    if (_sending != null) return; // looked at again once it's sent
    _timer ??= Timer(every, () {
      _timer = null;
      unawaited(flush());
    });
  }

  /// Sends what has been counted. Without a connection it waits and is
  /// tried again.
  static Future<void> flush() => _sending ??= _flush().whenComplete(() {
    _sending = null;
    if (_send != null && (_waiting != null || _steps.isNotEmpty)) _soon();
  });

  static Future<void> _flush() async {
    final send = _send;
    if (send == null) return;
    _countPage();
    final code = _code;
    // The one that waited, then what came since.
    for (var i = 0; i < 2; i++) {
      final batch = _waiting ??= _take();
      if (batch == null) return;
      try {
        final said = await send(batch);
        // (Signed out meanwhile, or someone else signed in.)
        if (code != _code || _send == null) return;
        _waiting = null;
        if (said is Map && said['on'] != true) return stop();
      } catch (_) {
        return;
      }
    }
  }

  static Map<String, Object?>? _take() {
    _timer?.cancel();
    _timer = null;
    if (_counts.isEmpty && _steps.isEmpty) return null;
    final batch = {
      'code': _code,
      'n': ++_batch,
      'platform': AppInfo.platform.toLowerCase(),
      'version': AppInfo.version,
      'ago': _since(now()),
      'counts': [
        for (final MapEntry(key: (kind, name), value: (uses, ms))
            in _counts.entries)
          [kind, name, uses, (ms / 1000).round()],
      ],
      'steps': [..._steps],
    };
    _counts.clear();
    _steps.clear();
    return batch;
  }
}
