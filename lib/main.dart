import 'dart:async' show Timer;
import 'dart:io' show Directory, File;
import 'dart:ui' show AppExitResponse;

import 'widgets/motion.dart';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'config/cloud_config.dart';
import 'database/database_bootstrap.dart';
import 'design/app_theme.dart';
import 'repositories/auth_repository.dart';
import 'repositories/revenue_repository.dart';
import 'services/app_diagnostic_log.dart';
import 'services/device_facts.dart';
import 'services/diagnostic_trail.dart';
import 'services/opened_notes.dart';
import 'services/os_version.dart';
import 'services/app_info.dart';
import 'services/alert_sound.dart';
import 'services/app_links.dart';
import 'services/backup_crypto.dart';
import 'services/backup_service.dart';
import 'services/database_key_store.dart';
import 'services/daily_reports_service.dart';
import 'services/desktop_alerts.dart';
import 'services/undo_handlers.dart';
import 'services/desktop_shell.dart';
import 'services/memory_saver.dart';
import 'services/settings_keeper.dart';
import 'services/home_widget.dart';
import 'services/phone_alerts.dart';
import 'services/error_reporter.dart';
import 'services/run_watch.dart';
import 'services/session_secrets.dart';
import 'services/update_check.dart';
import 'services/closing.dart';
import 'state/providers.dart';
import 'widgets/detail_pane.dart';
import 'widgets/typed_text.dart';
import 'services/spell_check.dart';
import 'widgets/parts/password_field.dart';
import 'widgets/drifting_drawings.dart';

/// From launch: how long the database and the first screen took (noted in
/// the device log, Settings › Problems).
final _launch = Stopwatch()..start();

/// The steps before the first screen, each with when it was done: which one
/// to look at when the app opens slowly somewhere.
final _steps = <String>[];
void _done(String step) => _steps.add('${step}_${_launch.elapsedMilliseconds}');

Future<void> main() async {
  AppBinding();
  // Sync with the online database (Supabase) when this build was given its
  // details. Tests leave this off.
  CloudConfig.active = CloudConfig.configured;
  // What's in the system's secure storage takes a while on some devices:
  // asked for now, needed once the settings are read.
  final keys = kIsWeb ? null : DatabaseKeyStore();
  keys?.read().ignore();
  final secrets = SessionSecrets.load();
  // Before anything reads the settings: put right if they were damaged.
  await _keepSettings();
  _done('settings');
  // Unexpected errors go online (Settings › Problems); "What's new" after
  // an update.
  await AppDiagnosticLog.initialize();
  _done('log');
  ErrorReporter.install();
  // Taps, dialogs and stutter, so a problem comes with what led to it.
  DiagnosticTrail.install();
  ErrorReporter.osVersion = osVersion();
  await _watchRun();
  _done('run');
  WidgetsBinding.instance.addObserver(_DiagnosticLifecycle());
  AppDiagnosticLog.record(
    DiagnosticEvent.startup,
    '${AppInfo.platform}.session_${AppDiagnosticLog.session}',
  );
  AppDiagnosticLog.record(
    DiagnosticEvent.syncChanged,
    CloudConfig.active ? 'configured' : 'offline_build',
  );
  AppInfo.showWhatsNew = true;
  HomeShell.settles = const Duration(seconds: 4);
  DeviceFacts.enabled = true;
  OpenedNotes.enabled = true;
  DriftingDrawings.moves = true;
  // A new version: downloaded quietly (Windows), then said in one line
  // (not in tests).
  UpdateCheckNotifier.enabled = true;
  // Windows: notifications in the corner of the screen, also while the
  // window is minimised or in the tray (and starting with Windows).
  final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  // Android: the phone's notifications, also with the app closed.
  final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  DesktopAlerts.enabled = windows || android;
  PhoneAlerts.enabled = android;
  AlertSounds.enabled = true;
  HomeWidget.enabled = android;
  DesktopShell.enabled = windows;
  // Updating never closes the app over something typed without asking.
  if (windows || android) TypedText.watch();
  // sahub:// links (a task, student, client or page) open the app there.
  AppLinks.enabled = windows || android;
  AppSpellCheck.enabled = windows || android;
  // Tablets: bigger buttons, and records open beside the list.
  TouchScreen.enabled =
      !kIsWeb && (android || defaultTargetPlatform == TargetPlatform.iOS);
  // (Browsers have no notifications of their own here: a tab in the
  // background makes its sound.)
  ReportBadgeNotifier.checkWhileHidden = windows || kIsWeb;
  GraphicsCache.enabled = windows;
  if (windows) {
    MemoryNotes.active = MemoryNotes(write: AppDiagnosticLog.flush)..start();
  }
  // (Smaller still once the settings are read, if they ask for it.)
  PaintingBinding.instance.imageCache.maximumSizeBytes = Lighter.pictureBytes;
  // Recorded with each revenue change, so the history says where it came
  // from.
  RevenueRepository.deviceLabel = kIsWeb
      ? 'Web browser'
      : switch (defaultTargetPlatform) {
          TargetPlatform.windows => 'Windows PC',
          TargetPlatform.android => 'Android phone',
          TargetPlatform.iOS => 'iPhone',
          TargetPlatform.macOS => 'Mac',
          TargetPlatform.linux => 'Linux PC',
          TargetPlatform.fuchsia => 'This device',
        };

  await _start(keys, secrets);
}

/// Windows: see [SettingsKeeper].
Future<void> _keepSettings() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
  try {
    final folder = await getApplicationSupportDirectory();
    SettingsKeeper(File(p.join(folder.path, 'shared_preferences.json')))
      ..restore()
      ..watch();
  } catch (e, stack) {
    // The app opens all the same.
    AppDiagnosticLog.noteHandled('settings_keeper', e, stack);
  }
}

/// Windows and Android: see [RunWatch].
Future<void> _watchRun() async {
  if (kIsWeb) return;
  try {
    final folder = await getApplicationSupportDirectory();
    await folder.create(recursive: true);
    RunWatch(File(p.join(folder.path, 'open_run')))
        .start(AppDiagnosticLog.trail());
  } catch (_) {
    // The app opens all the same.
  }
}

/// Opens the database and runs the app (again after a locked database is
/// unlocked or set aside).
Future<void> _start([
  DatabaseKeyStore? keys,
  Future<SessionSecrets>? asked,
]) async {
  // path_provider has no web implementation; the browser backend stores its
  // database in IndexedDB and ignores the directory entirely.
  AppDatabase db;
  var storageMs = 0;
  // Device builds encrypt the database with a key kept in secure storage.
  if (!kIsWeb) keys ??= DatabaseKeyStore();
  String? dbKey;
  try {
    var dataDir = '/client_tracker';
    if (!kIsWeb) {
      dataDir = platformDataDirectory(
        (await getApplicationSupportDirectory()).path,
      );
      if (!Directory(dataDir).existsSync()) {
        // Where versions before 1.9.12 had it.
        dataDir = resolvePlatformDataDirectory(
          p.join(
            (await getApplicationDocumentsDirectory()).path,
            'ClientTracker',
          ),
          dataDir,
        );
      }
    }
    // The rolling copy waits until the window is up (below).
    db = await openAppDatabase(dataDir, keys: keys, rollingBackup: false);
    _done('opened');
    dbKey = await keys?.read();
    AppDiagnosticLog.record(DiagnosticEvent.storageReady);
    storageMs = _launch.elapsedMilliseconds;
  } on DatabaseLockedException catch (e, stack) {
    ErrorReporter.record(e, stack, source: DiagnosticEvent.startupError);
    runApp(_LockedDatabaseApp(path: e.path, keys: keys!));
    return;
  } catch (e, stack) {
    ErrorReporter.record(e, stack, source: DiagnosticEvent.startupError);
    runApp(_StartupErrorApp(error: e));
    return;
  }

  final secrets = await (asked ?? SessionSecrets.load());
  try {
    await SessionSecrets.removeLegacyProfileTokens(
      await SharedPreferences.getInstance(),
    );
  } catch (e, stack) {
    // Retried at the next launch; the app still opens.
    ErrorReporter.record(e, stack);
  }

  // Automatic backups run daily from the app itself (autoBackupProvider).
  // This launch's rolling copy, on a background thread once the app is up.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    DeviceFacts.startMs ??= _launch.elapsedMilliseconds;
    AppDiagnosticLog.record(
      DiagnosticEvent.startupTimed,
      'storage_${storageMs}ms.screen_${_launch.elapsedMilliseconds}ms',
    );
    AppDiagnosticLog.record(DiagnosticEvent.startupTimed, _steps.join('.'));
    Timer(HomeShell.settles, () {
      if (Closing.begun) return;
      startRollingBackup(db.file, key: dbKey);
      // A copy of the database key, sealed for the backup password, stays
      // next to the database in case the key is ever lost.
      if (dbKey != null) {
        BackupService(db, deviceKey: dbKey).saveKeyRecovery(dbKey);
      }
    });
  });

  _done('secrets');
  registerUndoHandlers();
  final app = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      databaseKeyProvider.overrideWithValue(dbKey),
      authRepositoryProvider.overrideWithValue(AuthRepository(db, secrets)),
    ],
  );
  // Closing the app: everything stops (timers, the live connection, what
  // listens), then the database is closed, its journal put away in it.
  Closing.steps = [DesktopShell.hide, app.dispose, db.close];
  runApp(
    UncontrolledProviderScope(container: app, child: const ClientTrackerApp()),
  );
}

class _DiagnosticLifecycle extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppDiagnosticLog.record(DiagnosticEvent.lifecycle, state.name);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      RunWatch.active?.closed();
      AppDiagnosticLog.flushRoutine();
      AppDiagnosticLog.flush();
      MemoryNotes.active?.hidden(true);
    } else {
      RunWatch.active?.open();
      MemoryNotes.active?.hidden(false);
    }
  }

  /// The window is being closed.
  @override
  Future<AppExitResponse> didRequestAppExit() async {
    RunWatch.active?.closed();
    if (await DesktopShell.finishSending()) {
      await Closing.run();
      return AppExitResponse.exit;
    }
    RunWatch.active?.open();
    return AppExitResponse.cancel;
  }

  @override
  void didHaveMemoryPressure() {
    AppDiagnosticLog.record(DiagnosticEvent.memoryPressure);
  }
}

/// Shown if the database cannot be opened at all. Points the user at the
/// backups instead of crashing silently.
class _StartupErrorApp extends StatefulWidget {
  const _StartupErrorApp({required this.error});

  final Object error;

  @override
  State<_StartupErrorApp> createState() => _StartupErrorAppState();
}

class _StartupErrorAppState extends State<_StartupErrorApp> {
  bool _busy = false;

  Future<void> _again() async {
    setState(() => _busy = true);
    // (Another app takes this one's place, or this one again with what's
    // wrong now.)
    await _start();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final web = isWebDatabase;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(Dt.s32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(Dt.rLg),
                  ),
                  child: Icon(
                    Icons.error_outline,
                    size: 24,
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
                const SizedBox(height: Dt.s16),
                Text(
                  'Couldn’t open the database',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: Dt.s8),
                Text(
                  '${widget.error}\n\n'
                  '${web ? 'Try reloading the page. Your data is stored in this '
                            'browser (IndexedDB); do not clear site data.' : 'Your data folder contains rolling backups '
                            '(client_tracker.db.bak1 … bak5) and automatic JSON '
                            'backups in the auto_backups folder. Do not delete '
                            'the data folder — restore one of those files.'}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: Dt.textMuted(Theme.of(context))),
                ),
                const SizedBox(height: Dt.s16),
                FilledButton.icon(
                  key: const ValueKey('startup-again'),
                  label: Text(_busy ? 'Opening…' : 'Try again'),
                  icon: const Icon(Icons.refresh),
                  onPressed: _busy ? null : _again,
                ),
                const SizedBox(height: Dt.s8),
                TextButton.icon(
                  label: const Text('Copy diagnostics'),
                  icon: const Icon(Icons.copy),
                  onPressed: () => Clipboard.setData(
                    ClipboardData(
                      text: AppDiagnosticLog.copyText(AppDiagnosticLog.recent),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The database is encrypted and this device's key doesn't open it: the
/// key can be recovered with the backup password, or the file set aside so
/// the app starts with an empty database (and fills again from online).
class _LockedDatabaseApp extends StatefulWidget {
  const _LockedDatabaseApp({required this.path, required this.keys});

  final String path;
  final DatabaseKeyStore keys;

  @override
  State<_LockedDatabaseApp> createState() => _LockedDatabaseAppState();
}

class _LockedDatabaseAppState extends State<_LockedDatabaseApp> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final key = await BackupService.recoverKey(widget.path, _password.text);
      await widget.keys.save(key);
      await _start();
    } on BackupCryptoException catch (e) {
      setState(
        () => _error = e.code == 'wrong_password'
            ? 'That isn’t the backup password.'
            : 'The key’s recovery copy is damaged.',
      );
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startOver(BuildContext context) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Start with an empty database?'),
        content: const Text(
          'The locked database is kept in the data folder (renamed, not '
          'deleted), but the app starts empty. Data that was synced online '
          'comes back after signing in; anything only on this device can '
          'be brought back by restoring a backup.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Start empty'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      setAsideLockedDatabase(widget.path);
      await _start();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final recoverable = BackupService.hasKeyRecovery(widget.path);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Padding(
                padding: const EdgeInsets.all(Dt.s32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.lock_outline, size: 40),
                    const SizedBox(height: Dt.s16),
                    Text(
                      'The database is locked',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: Dt.s8),
                    Text(
                      recoverable
                          ? 'This device’s data is encrypted, and its key '
                                'is missing from this computer’s secure '
                                'storage. Enter the backup password to '
                                'unlock it.'
                          : 'This device’s data is encrypted, and its key '
                                'is missing from this computer’s secure '
                                'storage. No backup password was set when '
                                'it was encrypted, so it can’t be unlocked '
                                'here.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: Dt.s16),
                    if (recoverable) ...[
                      PasswordField(
                        key: const ValueKey('locked-password'),
                        controller: _password,
                        enabled: !_busy,
                        label: 'Backup password',
                        errorText: _error,
                        onSubmitted: (_) => _unlock(),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        key: const ValueKey('locked-unlock'),
                        onPressed: _busy ? null : _unlock,
                        child: Text(_busy ? 'Unlocking…' : 'Unlock'),
                      ),
                      const SizedBox(height: 8),
                    ] else if (_error != null) ...[
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                    ],
                    TextButton(
                      key: const ValueKey('locked-start-over'),
                      onPressed: _busy ? null : () => _startOver(context),
                      child: const Text('Start with an empty database'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
