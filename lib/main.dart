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
import 'services/app_info.dart';
import 'services/error_reporter.dart';
import 'services/session_secrets.dart';
import 'state/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Sync with the online database (Supabase) when this build was given its
  // details. Tests leave this off.
  CloudConfig.active = CloudConfig.configured;
  // Unexpected errors go online (Settings › Problems); "What's new" after
  // an update.
  await AppDiagnosticLog.initialize();
  ErrorReporter.install();
  WidgetsBinding.instance.addObserver(_DiagnosticLifecycle());
  AppDiagnosticLog.record(DiagnosticEvent.startup, AppInfo.platform);
  AppDiagnosticLog.record(
    DiagnosticEvent.syncChanged,
    CloudConfig.active ? 'configured' : 'offline_build',
  );
  AppInfo.showWhatsNew = true;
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

  // path_provider has no web implementation; the browser backend stores its
  // database in IndexedDB and ignores the directory entirely.
  AppDatabase db;
  try {
    var dataDir = '/client_tracker';
    if (!kIsWeb) {
      final legacy = p.join(
        (await getApplicationDocumentsDirectory()).path,
        'ClientTracker',
      );
      dataDir = resolvePlatformDataDirectory(
        legacy,
        platformDataDirectory((await getApplicationSupportDirectory()).path),
      );
    }
    db = await openAppDatabase(dataDir);
    AppDiagnosticLog.record(DiagnosticEvent.storageReady);
  } catch (e, stack) {
    ErrorReporter.record(e, stack, source: DiagnosticEvent.startupError);
    runApp(_StartupErrorApp(error: e));
    return;
  }

  final secrets = await SessionSecrets.load();
  try {
    await SessionSecrets.removeLegacyProfileTokens(
      await SharedPreferences.getInstance(),
    );
  } catch (e, stack) {
    // Retried at the next launch; the app still opens.
    ErrorReporter.record(e, stack);
  }

  // Automatic backups run daily from the app itself (autoBackupProvider).

  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        authRepositoryProvider.overrideWithValue(AuthRepository(db, secrets)),
      ],
      child: const ClientTrackerApp(),
    ),
  );
}

class _DiagnosticLifecycle extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppDiagnosticLog.record(DiagnosticEvent.lifecycle, state.name);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      AppDiagnosticLog.flush();
    }
  }

  @override
  void didHaveMemoryPressure() {
    AppDiagnosticLog.record(DiagnosticEvent.memoryPressure);
  }
}

/// Shown if the database cannot be opened at all. Points the user at the
/// backups instead of crashing silently.
class _StartupErrorApp extends StatelessWidget {
  const _StartupErrorApp({required this.error});

  final Object error;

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
                  'Could not open the database',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: Dt.s8),
                Text(
                  '$error\n\n'
                  '${web ? 'Try reloading the page. Your data is stored in this '
                            'browser (IndexedDB); do not clear site data.' : 'Your data folder contains rolling backups '
                            '(client_tracker.db.bak1 … bak5) and automatic JSON '
                            'backups in the auto_backups folder. Do not delete '
                            'the data folder — restore one of those files.'}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: Dt.textMuted(Theme.of(context))),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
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
