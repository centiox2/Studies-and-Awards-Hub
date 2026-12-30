import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../state/app_state.dart';
import '../state/app_visibility.dart';
import '../state/unfinished.dart';
import 'app_diagnostic_log.dart';
import 'app_info.dart';
import 'desktop_shell.dart';
import 'update_installer.dart';
import 'update_package.dart';
import 'uploads.dart';

export 'update_package.dart' show isNewer, versionIn;

/// Where each kind of device gets the app: the public release that CI
/// replaces on every release to main (its name carries the version, e.g.
/// "S&A Hub for Windows 3.0.0 (abc1234)").
({String tag, String file})? get _channel {
  if (kIsWeb) return null;
  return switch (defaultTargetPlatform) {
    TargetPlatform.windows => (tag: 'installer-latest', file: 'SAHubSetup.exe'),
    TargetPlatform.android => (tag: 'android-latest', file: 'SAHub.apk'),
    _ => null,
  };
}

/// This device's app comes from the releases (the web app is always the
/// latest).
bool get updatesHere => _channel != null;

/// Reads what a release offers. Null: GitHub answered, but not with that.
/// Throws when there's no connection. Tests replace it.
final releaseReaderProvider =
    Provider<Future<Map<String, Object?>?> Function(String)>(
      (ref) => (tag) async {
        final client = http.Client();
        try {
          return await readRelease(client, tag);
        } finally {
          client.close();
        }
      },
    );

/// The release with [tag]: from the little file the build puts beside the
/// installer, else from GitHub's API. (The API takes 60 questions an hour
/// from one internet address, which an office or a phone network shares:
/// asked alone, it refused people who were online.)
Future<Map<String, Object?>?> readRelease(
  http.Client client,
  String tag,
) async {
  var reached = false;
  Object? problem;
  for (final (uri, headers) in [
    (releaseDownload(tag, releaseFacts), const <String, String>{}),
    (
      Uri.https('api.github.com', '/repos/$updateRepo/releases/tags/$tag'),
      const {'Accept': 'application/vnd.github+json'},
    ),
  ]) {
    try {
      final r = await client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 15));
      reached = true;
      if (r.statusCode != 200) continue;
      final body = jsonDecode(utf8.decode(r.bodyBytes));
      if (body is Map && versionIn(body['name'] as String?) != null) {
        return body.cast<String, Object?>();
      }
    } on FormatException {
      // A page in place of the file: the other address may do better.
    } catch (e) {
      problem = e;
    }
  }
  return reached ? null : throw problem!;
}

/// Downloads and installs new versions (Windows and Android); null where
/// the person does it.
final updateInstallerProvider = Provider<UpdateInstaller?>(
  (ref) => platformUpdateInstaller(
    cacheFolder: () async => (await getApplicationCacheDirectory()).path,
    ownFolder: () async => (await getApplicationSupportDirectory()).path,
    installedCopy: DesktopShell.isInstalledCopy,
    closeApp: DesktopShell.quit,
  ),
);

enum UpdatePhase {
  /// Nothing newer that's known of.
  none,

  /// Out, for the person to download.
  available,

  /// Being downloaded, quietly.
  downloading,

  /// Downloaded and checked: one click installs it (on Android the phone
  /// asks once more).
  ready,

  /// Chosen: the app is about to close.
  restarting,
}

/// What went wrong last, if anything.
enum UpdateProblem {
  /// GitHub was reached, but didn't say (busy, or a version is just being
  /// put out).
  check,

  /// It wasn't reached.
  offline,
  download,
  install,
}

class UpdateState {
  const UpdateState({
    this.phase = UpdatePhase.none,
    this.version,
    this.download,
    this.progress = 0,
    this.checking = false,
    this.checkedAt,
    this.problem,
    this.hidden = false,
    this.size,
    this.restarts = true,
    this.quiet = false,
  });

  final UpdatePhase phase;

  /// The newer version, and where a browser downloads it.
  final String? version;
  final Uri? download;

  /// How much is downloaded, 0 to 1.
  final double progress;
  final bool checking;

  /// When GitHub last answered.
  final DateTime? checkedAt;
  final UpdateProblem? problem;

  /// "Not now" was chosen for this version: Settings still offers it.
  final bool hidden;

  /// How big it is, in bytes, when the app could download it itself but
  /// waits for Wi-Fi or to be asked ([UpdateCheckNotifier.download]).
  final int? size;

  /// Installing it closes the app and opens it again by itself.
  final bool restarts;

  /// Android installs it without asking: when it's chosen, or by itself once
  /// the app hasn't been used for a while.
  final bool quiet;

  /// Said in the line above the page. A check or download that failed isn't.
  bool get offered =>
      !hidden && (phase == UpdatePhase.available || phase == UpdatePhase.ready);

  UpdateState copyWith({
    UpdatePhase? phase,
    String? version,
    Uri? download,
    double? progress,
    bool? checking,
    DateTime? checkedAt,
    UpdateProblem? Function()? problem,
    bool? hidden,
    int? size,
    bool? quiet,
  }) => UpdateState(
    phase: phase ?? this.phase,
    version: version ?? this.version,
    download: download ?? this.download,
    progress: progress ?? this.progress,
    checking: checking ?? this.checking,
    checkedAt: checkedAt ?? this.checkedAt,
    problem: problem == null ? this.problem : problem(),
    hidden: hidden ?? this.hidden,
    size: size ?? this.size,
    restarts: restarts,
    quiet: quiet ?? this.quiet,
  );
}

/// A newer version for this device. Checked at start and every six hours
/// while the window can be seen (the real app only: tests and browsers
/// never ask by themselves). It's then downloaded and checked in the
/// background (a phone on mobile data is asked first), and offered once it's
/// ready to install. On Windows nothing is installed until the person says
/// so; where Android allows it ([UpdateState.quiet]) it also goes in by
/// itself once the app has been out of sight for a while with nothing left
/// unfinished. "Not now" hides the offer of that version on this device.
final updateCheckProvider = NotifierProvider<UpdateCheckNotifier, UpdateState>(
  UpdateCheckNotifier.new,
);

class UpdateCheckNotifier extends Notifier<UpdateState> {
  static const every = Duration(hours: 6);

  /// After a check or download that failed, a few times; then [every].
  static const retryAfter = Duration(minutes: 30);
  static const maxRetries = 3;

  /// Installs of one version that may fail before it's left to the person.
  static const maxInstalls = 2;

  static const _laterKey = 'update.later';

  /// "version:times": installs begun. Cleared once that version runs.
  static const _installsKey = 'update.installs';

  /// Set by main() for the real app.
  static bool enabled = false;

  Timer? _timer;
  Timer? _retry;
  Timer? _away;
  int _retries = 0;
  Future<void>? _running;
  DateTime? _triedAt;

  /// What [UpdatePhase.ready] installs.
  UpdatePackage? _ready;

  UiPrefs get _prefs => ref.read(uiPrefProvider);

  @override
  UpdateState build() {
    ref.onDispose(() {
      _timer?.cancel();
      _retry?.cancel();
      _away?.cancel();
    });
    if (!enabled || _channel == null) return const UpdateState();
    _timer = Timer.periodic(every, (_) => _checkIfDue());
    ref.listen(appVisibleProvider, (_, visible) {
      _away?.cancel();
      if (visible) {
        // A download that didn't get through while away: now, not later.
        state.problem == UpdateProblem.download ? check() : _checkIfDue();
        unawaited(_askQuiet());
      } else {
        unawaited(_whenAway());
      }
    });
    Future.microtask(check);
    return const UpdateState();
  }

  /// Not while the window is hidden: when it's opened again.
  void _checkIfDue() {
    final tried = _triedAt;
    if (!ref.read(appVisibleProvider)) return;
    if (tried != null &&
        DateTime.now().difference(tried) < every - const Duration(minutes: 1)) {
      return;
    }
    check();
  }

  /// Out of sight: the phone may install what's ready after a while, unless
  /// that would lose something. The phone forgets it when the app is opened.
  Future<void> _whenAway() async {
    final package = _ready;
    if (package == null ||
        !state.quiet ||
        state.phase != UpdatePhase.ready ||
        ref.read(appVisibleProvider)) {
      return;
    }
    if (Uploads.busy) {
      // Still being sent: once that's done.
      _away?.cancel();
      _away = Timer(const Duration(minutes: 1), _whenAway);
      return;
    }
    if (ref.read(unfinishedProvider)()) return;
    try {
      await ref.read(updateInstallerProvider)?.whenAway(package);
    } catch (e, s) {
      // It stays offered; a file that's no longer right is fetched again.
      AppDiagnosticLog.noteHandled('Update not left to the phone', e, s);
      if (e is UpdateNotGenuine) _ready = null;
    }
  }

  /// Whether the phone (still) installs without asking: allowed in its
  /// settings meanwhile, or it asked after all.
  Future<void> _askQuiet() async {
    if (_ready == null || state.phase != UpdatePhase.ready) return;
    final quiet = await ref.read(updateInstallerProvider)?.quiet() ?? false;
    if (ref.mounted && quiet != state.quiet) {
      state = state.copyWith(quiet: quiet);
    }
  }

  /// Looks for a newer version, and downloads it. One at a time:
  /// asking again meanwhile waits for the same answer.
  Future<void> check() =>
      _running ??= _check().whenComplete(() => _running = null);

  /// Downloads the version that waits for Wi-Fi, over whatever there is.
  Future<void> download() async {
    await _running;
    if (!ref.mounted || state.size == null) return;
    _anyway = true;
    try {
      await check();
    } finally {
      _anyway = false;
    }
  }

  bool _anyway = false;

  Future<void> _check() async {
    final channel = _channel;
    if (channel == null || state.phase == UpdatePhase.restarting) return;
    _retry?.cancel();
    _triedAt = DateTime.now();
    state = state.copyWith(checking: true);
    Map<String, Object?>? release;
    var reached = true;
    try {
      release = await ref.read(releaseReaderProvider)(channel.tag);
    } catch (_) {
      reached = false;
    }
    if (!ref.mounted || state.phase == UpdatePhase.restarting) return;
    final latest = versionIn(release?['name'] as String?);
    if (release == null || latest == null) {
      state = state.copyWith(
        checking: false,
        // One that's ready stays offered, whatever this check met.
        problem: state.phase == UpdatePhase.none
            ? () => reached ? UpdateProblem.check : UpdateProblem.offline
            : null,
      );
      _tryLater();
      return;
    }
    final installer = ref.read(updateInstallerProvider);
    final now = DateTime.now();
    if (!isNewer(latest, AppInfo.version)) {
      _retries = 0;
      _ready = null;
      _prefs.remove(_installsKey);
      state = UpdateState(checkedAt: now);
      try {
        await installer?.cleanUp();
      } catch (_) {
        // Left for the next check.
      }
      return;
    }
    final failed = _installs(latest);
    final found = UpdateState(
      version: latest,
      download: releaseDownload(channel.tag, channel.file),
      checkedAt: now,
      problem: failed > 0 ? UpdateProblem.install : null,
      hidden: _prefs.get(_laterKey) == latest,
      restarts: installer?.restarts ?? true,
    );
    final package = UpdatePackage.from(
      release,
      tag: channel.tag,
      file: channel.file,
    );
    final byItself =
        installer != null &&
        package != null &&
        failed < maxInstalls &&
        await installer.supported();
    if (!ref.mounted || state.phase == UpdatePhase.restarting) return;
    if (!byItself) {
      _retries = 0;
      _ready = null;
      state = found.copyWith(phase: UpdatePhase.available);
      return;
    }
    if (_ready?.sha256 == package.sha256) {
      _retries = 0;
      state = state.copyWith(checking: false, checkedAt: now);
      return;
    }
    if (!_anyway && await installer.costly()) {
      if (!ref.mounted) return;
      _retries = 0;
      _ready = null;
      state = found.copyWith(phase: UpdatePhase.available, size: package.size);
      return;
    }
    if (!ref.mounted) return;
    // One downloaded before this is deleted when the newer one arrives, so
    // it's no longer offered.
    _ready = null;
    state = found.copyWith(phase: UpdatePhase.downloading);
    try {
      await installer.download(
        package,
        onProgress: (done) {
          // Whole per cents: a redraw for each piece would be hundreds.
          if (ref.mounted && done - state.progress >= .01) {
            state = state.copyWith(progress: done);
          }
        },
      );
      final quiet = await installer.quiet();
      if (!ref.mounted) return;
      _retries = 0;
      _ready = package;
      state = found.copyWith(
        phase: UpdatePhase.ready,
        progress: 1,
        quiet: quiet,
      );
      unawaited(_whenAway());
    } catch (e, s) {
      if (e is UpdateNotGenuine) {
        AppDiagnosticLog.noteHandled('Update not genuine', e, s);
      }
      if (!ref.mounted) return;
      state = UpdateState(checkedAt: now, problem: UpdateProblem.download);
      _tryLater();
    }
  }

  void _tryLater() {
    if (!enabled || _retries >= maxRetries) return;
    _retries++;
    _retry = Timer(retryAfter, check);
  }

  int _installs(String version) {
    final kept = _prefs.get(_installsKey)?.split(':');
    return kept != null && kept.length == 2 && kept.first == version
        ? int.tryParse(kept.last) ?? 0
        : 0;
  }

  /// Installs the version that's ready: the installer starts, then the app
  /// closes, and the installer opens the new one. Comes back only if that
  /// didn't happen (the app carries on, and it's offered again).
  Future<void> install() async {
    final package = _ready;
    final installer = ref.read(updateInstallerProvider);
    if (package == null ||
        installer == null ||
        state.phase != UpdatePhase.ready) {
      return;
    }
    if (!installer.restarts) return _handOver(installer, package);
    state = state.copyWith(phase: UpdatePhase.restarting);
    _prefs.set(
      _installsKey,
      '${package.version}:${_installs(package.version) + 1}',
    );
    try {
      await installer.start(package);
      await installer.closeApp();
      // Closed by now, unless Windows wouldn't.
      await Future<void>.delayed(const Duration(seconds: 15));
      throw const UpdateNotStarted();
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Update not installed', e, s);
      if (!ref.mounted) return;
      final again =
          e is! UpdateNotGenuine && _installs(package.version) < maxInstalls;
      if (!again) _ready = null;
      state = state.copyWith(
        phase: again ? UpdatePhase.ready : UpdatePhase.available,
        problem: () => UpdateProblem.install,
      );
    }
  }

  /// Android: the phone takes over. If it's [UpdateState.quiet] it closes the
  /// app and this doesn't come back. Otherwise it asks, and the version stays
  /// offered, as the person may say no there.
  Future<void> _handOver(
    UpdateInstaller installer,
    UpdatePackage package,
  ) async {
    if (state.quiet) state = state.copyWith(phase: UpdatePhase.restarting);
    try {
      await installer.start(package);
      final quiet = await installer.quiet();
      if (!ref.mounted) return;
      state = state.copyWith(
        phase: UpdatePhase.ready,
        problem: () => null,
        quiet: quiet,
      );
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Update not installed', e, s);
      if (!ref.mounted) return;
      _ready = null;
      state = state.copyWith(
        phase: UpdatePhase.available,
        problem: () => UpdateProblem.install,
      );
    }
  }

  /// Not now: this version isn't offered again on this device (Settings ›
  /// Help still has it).
  void later() {
    final version = state.version;
    if (version == null) return;
    _prefs.set(_laterKey, version);
    state = state.copyWith(hidden: true);
  }
}
