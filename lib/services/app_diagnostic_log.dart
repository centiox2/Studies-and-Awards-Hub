import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/common.dart' show SqliteException;

import 'app_info.dart';
import 'cloud/cloud_api.dart' show CloudException;

enum DiagnosticArea {
  app('App'),
  storage('Storage'),
  cloud('Cloud'),
  crash('Crash');

  const DiagnosticArea(this.label);
  final String label;
}

enum DiagnosticEvent {
  startup('App started'),
  lifecycle('App lifecycle'),
  memoryPressure('Memory pressure', error: true),

  /// The app takes much more of the computer's memory than before
  /// ("812mb").
  memoryHigh('High memory use', warning: true),
  pageOpened('Page opened'),
  settingsOpened('Settings section opened'),
  sessionChanged('Session changed'),
  storageReady('Local database opened', area: DiagnosticArea.storage),

  /// How long start-up took: to the database, and to the first screen
  /// (e.g. "storage_180ms.screen_640ms").
  startupTimed('Start-up time'),
  localDataChanged('Local data changed', area: DiagnosticArea.storage),
  backupStarted('Automatic backup started', area: DiagnosticArea.storage),
  backupSaved('Automatic backup saved', area: DiagnosticArea.storage),
  backupFailed(
    'Automatic backup failed',
    area: DiagnosticArea.storage,
    error: true,
  ),
  syncChanged('Cloud sync', area: DiagnosticArea.cloud),
  syncFailed('Cloud sync failed', area: DiagnosticArea.cloud, error: true),
  syncCompleted('Cloud sync finished', area: DiagnosticArea.cloud),
  realtime('Live connection', area: DiagnosticArea.cloud),
  rpcStarted('Cloud request started', area: DiagnosticArea.cloud),
  rpcSucceeded('Cloud request completed', area: DiagnosticArea.cloud),
  rpcFailed('Cloud request failed', area: DiagnosticArea.cloud, error: true),

  /// A request that worked but took over [AppDiagnosticLog.slowRequest].
  rpcSlow('Slow cloud request', area: DiagnosticArea.cloud, warning: true),

  /// The background checks (badge, lists…) that worked, counted rather
  /// than listed one by one.
  routineSummary('Routine checks', area: DiagnosticArea.cloud),

  /// A button or other keyed control pressed (its key, never its words).
  tapped('Tapped'),
  routeOpened('Opened'),
  routeClosed('Closed'),

  /// Frames that took too long to draw (stutter), per page.
  slowFrames('Slow frames', warning: true),

  /// An error message someone was shown (its type and code).
  errorShown('Error shown', warning: true),
  reportRequested('AI report requested'),
  reportQueued('AI report accepted', area: DiagnosticArea.cloud),
  reportRequestFailed(
    'AI report request failed',
    area: DiagnosticArea.cloud,
    error: true,
  ),
  reportReady('AI report ready', area: DiagnosticArea.cloud),
  reportFailed('AI report failed', area: DiagnosticArea.cloud, error: true),
  handled('Handled problem', error: true),
  flutterError('Flutter error', area: DiagnosticArea.crash, error: true),
  unhandledError('Unhandled error', area: DiagnosticArea.crash, error: true),

  /// The last run stopped without being closed: a crash, or the computer
  /// went off.
  ended('Closed unexpectedly', area: DiagnosticArea.crash, error: true),

  /// It stood still for seconds.
  frozen('App stood still', area: DiagnosticArea.crash, error: true),
  startupError('Startup error', area: DiagnosticArea.crash, error: true);

  const DiagnosticEvent(
    this.label, {
    this.area = DiagnosticArea.app,
    this.error = false,
    this.warning = false,
  });
  final String label;
  final DiagnosticArea area;
  final bool error;

  /// Worth a look, though nothing failed outright.
  final bool warning;

  /// An error or a warning.
  bool get problem => error || warning;
}

class DiagnosticEntry {
  const DiagnosticEntry(this.at, this.event, this.detail, this.version);

  final DateTime at;
  final DiagnosticEvent event;
  final String detail;
  final String version;

  static String timestamp(DateTime at) {
    final local = at.toUtc().add(const Duration(hours: 3)).toIso8601String();
    return '${local.substring(0, 23).replaceFirst('T', ' ')} EAT';
  }

  String get asText => [
    '${timestamp(at)} · v$version · ${event.area.label} · ${event.label}',
    if (detail.isNotEmpty) detail,
  ].join('\n');

  List<Object> get _json => [at.toIso8601String(), event.name, detail, version];
}

class DiagnosticRequest {
  DiagnosticRequest._(this._operation, this._id);
  final String _operation;
  final int _id;
  final _elapsed = Stopwatch()..start();

  String get _label => '$_operation · request #$_id';

  void finish({String? failure, String? serverCode}) {
    _elapsed.stop();
    final ms = _elapsed.elapsedMilliseconds;
    final slow = ms >= AppDiagnosticLog.slowRequest.inMilliseconds;
    if (failure == null &&
        !slow &&
        AppDiagnosticLog.routine.contains(_operation)) {
      AppDiagnosticLog._countRoutine(_operation, ms);
      return;
    }
    AppDiagnosticLog._append(
      failure != null
          ? DiagnosticEvent.rpcFailed
          : slow
          ? DiagnosticEvent.rpcSlow
          : DiagnosticEvent.rpcSucceeded,
      [
        _label,
        '$ms ms',
        if (failure != null) AppDiagnosticLog._identifier(failure),
        if (serverCode != null)
          'server code ${AppDiagnosticLog._identifier(serverCode)}',
      ].join(' · '),
    );
  }
}

/// A bounded local timeline. Routine entries accept technical labels and
/// aggregate counts only. Errors contain types and app frames.
abstract final class AppDiagnosticLog {
  static const _key = 'app_diagnostics_v1';
  static const _limit = 1000;
  static const _keepErrors = 100;
  static final _revision = ValueNotifier(0);
  static final _entries = <DiagnosticEntry>[];
  static final _token = RegExp(r'^[a-zA-Z0-9_.-]{1,64}$');
  static SharedPreferences? _prefs;
  static Future<void>? _initialization;
  static Future<void>? _saveInFlight;
  static Timer? _writeTimer;
  static bool _enabled = false;
  static bool _dirty = false;
  static bool _notificationPending = false;
  static int _requestNumber = 0;

  /// This run of the app (a new one each launch), so a report can be
  /// matched to its log.
  static final session = List.generate(
    6,
    (_) => 'abcdefghjkmnpqrstuvwxyz23456789'[Random().nextInt(31)],
  ).join();

  /// The page on screen now (for slow frames and reports).
  static String page = '';

  /// A request slower than this is logged as slow.
  static const slowRequest = Duration(seconds: 2);

  /// Background checks that run every few seconds: when they work (and
  /// aren't slow) they're counted, and summed up every ten minutes, so
  /// they don't push everything else out of the log.
  static const routine = {
    'report_badge',
    'report_list',
    'task_chat',
    'report_files',
    'todo_sync',
    'users_status',
    'ai_summary_access',
    'sync_read_changed',
    'sync_read_rows',
    'report_notifications',
    'user_notify_prefs',
  };
  static final _routine = <String, ({int count, int total, int max})>{};
  static Timer? _routineTimer;

  static void _countRoutine(String operation, int ms) {
    final r = _routine[operation] ?? (count: 0, total: 0, max: 0);
    _routine[operation] = (
      count: r.count + 1,
      total: r.total + ms,
      max: ms > r.max ? ms : r.max,
    );
    _routineTimer ??= Timer(const Duration(minutes: 10), flushRoutine);
  }

  /// Writes the routine checks counted so far as one line.
  static void flushRoutine() {
    _routineTimer?.cancel();
    _routineTimer = null;
    if (_routine.isEmpty) return;
    final line = [
      for (final MapEntry(key: op, value: r) in _routine.entries)
        '$op ×${r.count} · avg ${r.total ~/ r.count} ms · max ${r.max} ms',
    ].join('\n');
    _routine.clear();
    _append(DiagnosticEvent.routineSummary, line);
  }

  /// The last [count] things that happened, oldest first, one short line
  /// each (for a problem report).
  static List<String> trail([int count = 30]) {
    final out = <String>[];
    for (final e in _entries.reversed) {
      if (e.event == DiagnosticEvent.routineSummary) continue;
      final time = DiagnosticEntry.timestamp(e.at).substring(11, 19);
      final first = e.detail.split('\n').first;
      out.add('$time ${e.event.label}${first.isEmpty ? '' : ': $first'}');
      if (out.length == count) break;
    }
    return out.reversed.toList();
  }

  /// A key safe to keep: lower-case words, numbers and dashes (no names,
  /// which start with a capital or have spaces).
  static String? safeKey(String key) {
    if (!_keyShape.hasMatch(key)) return null;
    if (key
        .split(RegExp(r'[-_.:]'))
        .any(
          (part) =>
              part.isNotEmpty &&
              part[0].toUpperCase() == part[0] &&
              part[0].toLowerCase() != part[0],
        )) {
      return null;
    }
    return key;
  }

  static final _noted = Expando<bool>('noted');

  static final _keyShape = RegExp(r'^[a-z][a-zA-Z0-9_.:-]{0,63}$');

  /// A trail entry built by the app from safe parts (keys, counts, page
  /// names), for [DiagnosticTrail].
  static void recordTrail(DiagnosticEvent event, String detail) =>
      _append(event, detail);

  /// An error message shown to someone at [where]: its type, and its code
  /// when it came from the online database.
  static void noteShown(String where, Object error) {
    // Shown again as the screen redraws: noted once.
    try {
      if (_noted[error] == true) return;
      _noted[error] = true;
    } catch (_) {}
    final code = error is CloudException ? _identifier(error.code) : null;
    _append(
      DiagnosticEvent.errorShown,
      [
        _identifier(where),
        describeError(error, null).message,
        ?code,
      ].join(' · '),
    );
  }

  static ValueListenable<int> get revision => _revision;

  static List<DiagnosticEntry> get recent =>
      List.unmodifiable(_entries.reversed);

  static String copyText(Iterable<DiagnosticEntry> entries) => [
    'S&A Hub diagnostics · v${AppInfo.version} · ${AppInfo.platform} · '
        'session $session',
    'Copied ${DiagnosticEntry.timestamp(DateTime.now())}',
    for (final entry in entries) entry.asText,
  ].join('\n\n');

  static Future<void> initialize() => _initialization ??= _load();

  static Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _prefs = prefs;
      final raw = prefs.getString(_key);
      if (raw == null) return;
      final decoded = jsonDecode(raw) as List;
      for (final row in decoded.whereType<List>()) {
        if (row.length != 4 || row.last is! String || row[2] is! String) {
          continue;
        }
        final at = DateTime.tryParse('${row[0]}');
        final event = DiagnosticEvent.values
            .where((e) => e.name == row[1])
            .firstOrNull;
        if (at != null && event != null) {
          _entries.add(
            DiagnosticEntry(at, event, row[2] as String, row.last as String),
          );
        }
      }
      _trim();
    } catch (_) {
      // Diagnostics must never prevent the app from opening.
    } finally {
      _enabled = true;
      _revision.value++;
    }
  }

  static String _identifier(String value) =>
      _token.hasMatch(value) ? value : 'unknown';

  static void record(DiagnosticEvent event, [String detail = '']) {
    if (detail.isNotEmpty && !_token.hasMatch(detail)) return;
    if (event == DiagnosticEvent.pageOpened) page = detail;
    _append(event, detail);
  }

  static DiagnosticRequest? request(String operation) {
    if (!_enabled) return null;
    final request = DiagnosticRequest._(
      _identifier(operation),
      ++_requestNumber,
    );
    return request;
  }

  static void syncCompleted({
    required String operation,
    required Duration elapsed,
    required int pending,
    required int held,
    bool? changed,
  }) {
    _append(
      DiagnosticEvent.syncCompleted,
      [
        _identifier(operation),
        '${elapsed.inMilliseconds} ms',
        '$pending pending',
        '$held held back',
        if (changed != null)
          changed ? 'local data updated' : 'no local changes',
      ].join(' · '),
    );
  }

  static ({String message, String stack}) describeError(
    Object error,
    StackTrace? stack, {
    String? where,
  }) {
    // Avoid pulling raw messages into the log, even on failed API and DB calls.
    var message =
        error is FlutterError &&
            error.diagnostics.firstOrNull?.toDescription().startsWith(
                  'A RenderFlex overflowed',
                ) ==
                true
        ? 'Layout overflow'
        : _identifier(error.runtimeType.toString());
    // The database's own number for what went wrong (5: in use, 11:
    // damaged, 13: disk full); its words could hold what was being saved.
    if (error is SqliteException) message += ' ${error.extendedResultCode}';
    // A type mismatch names only types, never anything typed in: kept, so
    // the next one can be traced.
    if (error is TypeError) {
      final text = error.toString();
      final cast = _typeMismatch.firstMatch(text);
      if (cast != null) {
        message += ': ${cast[1]} is not ${cast[2]}';
      } else if (text.contains('Null check operator')) {
        message += ': null check';
      }
    }
    // What was being done ("building TaskDetail", "dispatching
    // notifications for FocusManager"): names of code, never data.
    final doing = _doing.firstMatch(where ?? '');
    if (doing != null) {
      message += ' · while ${doing[1]} ${doing[2]}';
      if (doing[3] != null) message += ' for ${doing[3]}';
    }
    final lines = (stack?.toString() ?? '').split('\n');
    final frames = <String>[];
    for (final line in lines) {
      final at = _frameAt.firstMatch(line);
      if (at == null) continue;
      final name = _frameName.firstMatch(line)?[1];
      frames.add(name == null ? at[0]! : '$name · ${at[0]}');
      if (frames.length == 16) break;
    }
    // Nothing from the app's own code (it went wrong inside Flutter or a
    // package): the first few frames there, so it can still be traced.
    if (frames.isEmpty) {
      for (final line in lines) {
        final at = _packageFrameAt.firstMatch(line);
        if (at == null) continue;
        final name = _frameName.firstMatch(line)?[1];
        frames.add(name == null ? at[0]! : '$name · ${at[0]}');
        if (frames.length == 4) break;
      }
    }
    return (message: message, stack: frames.join('\n'));
  }

  static final _typeMismatch = RegExp(
    r"type '([A-Za-z0-9_<>?, ]{1,80})' is not a subtype of type "
    r"'([A-Za-z0-9_<>?, ]{1,80})'",
  );
  static final _doing = RegExp(
    r'^\s*(?:while\s+)?([a-z]{2,20})\s+([A-Za-z0-9_<>]{1,60})'
    r'(?:\s+for\s+([A-Z][A-Za-z0-9_<>]{1,60}))?',
  );

  /// A frame in Flutter or a package (dart: core frames are left out).
  static final _packageFrameAt = RegExp(
    r'package:[a-z0-9_]+/[a-zA-Z0-9_./]+\.dart(?::\d+(?::\d+)?)?',
  );

  /// Where in the app's own code (release builds may leave out the line).
  static final _frameAt = RegExp(
    r'(?:package:client_tracker/[a-zA-Z0-9_./]+\.dart|main\.dart\.js)(?::\d+(?::\d+)?)?',
  );

  /// The function a frame is in ("_TaskDetailState.build").
  static final _frameName = RegExp(r'^#\d+\s+([A-Za-z0-9_.<>$]{1,80})\s');

  static void recordError(
    DiagnosticEvent event,
    ({String message, String stack}) error,
  ) {
    _append(
      event,
      [error.message, if (error.stack.isNotEmpty) error.stack].join('\n'),
    );
  }

  /// Something that went wrong but the app carried on (a file that
  /// couldn't be deleted, a saved draft that couldn't be read): kept in the
  /// log on this device rather than lost.
  static void noteHandled(String where, Object error, [StackTrace? stack]) {
    final d = describeError(error, stack);
    recordError(DiagnosticEvent.handled, (
      message: '$where: ${d.message}',
      stack: d.stack,
    ));
  }

  static void _trim() {
    var errors = _entries.where((entry) => entry.event.problem).length;
    while (_entries.length > _limit) {
      final preserveError =
          _entries.first.event.problem && errors <= _keepErrors;
      final index = preserveError
          ? _entries.indexWhere((entry) => !entry.event.problem)
          : 0;
      if (_entries.removeAt(index).event.problem) errors--;
    }
  }

  /// How long everyday entries wait to be saved together: each save writes
  /// all of the settings file again (Windows), so not with every tap.
  /// Problems are saved at once, and so is the rest when the app is hidden
  /// or closed.
  static const _writeEvery = Duration(seconds: 3);

  static void _append(DiagnosticEvent event, String detail) {
    if (!_enabled) return;
    // A problem: what the routine checks did up to now goes first.
    if (event.error && _routine.isNotEmpty) flushRoutine();
    final now = DateTime.now().toUtc();
    final last = _entries.lastOrNull;
    if (last?.event == event &&
        last?.detail == detail &&
        now.difference(last!.at) < const Duration(seconds: 5)) {
      return;
    }
    _entries.add(DiagnosticEntry(now, event, detail, AppInfo.version));
    if (_entries.length > _limit) _trim();
    _dirty = true;
    if (!_notificationPending) {
      _notificationPending = true;
      scheduleMicrotask(() {
        _notificationPending = false;
        _revision.value++;
      });
    }
    if (event.error || event == DiagnosticEvent.startup) {
      unawaited(flush());
    } else {
      _writeTimer ??= Timer(_writeEvery, flush);
    }
  }

  static Future<void> flush() async {
    _writeTimer?.cancel();
    _writeTimer = null;
    final prefs = _prefs;
    if (prefs == null) return;
    final pending = _saveInFlight ??= _save(prefs);
    await pending;
    if (identical(_saveInFlight, pending)) _saveInFlight = null;
  }

  static Future<void> _save(SharedPreferences prefs) async {
    try {
      while (_dirty) {
        _dirty = false;
        final saved = await prefs.setString(
          _key,
          jsonEncode(_entries.map((entry) => entry._json).toList()),
        );
        if (!saved) {
          _dirty = true;
          return;
        }
      }
    } catch (_) {
      // The in-memory log remains readable when persistence fails.
      _dirty = true;
    }
  }
}
