// The real release app, started for real (its own main(), its own encrypted
// database on the disk, the person kept signed in), to time opening and
// quitting from outside (tool/weight/start.ps1, perf.yml, 'start').
//
// With SAHUB_SEED it only makes a big office's pretend data and stops. Built
// with an online address nothing answers at, so it starts as it does without
// internet; nothing goes online.
import 'dart:async';
import 'dart:io';

import 'package:client_tracker/app.dart' show HomeShell;
import 'package:client_tracker/database/database_bootstrap.dart';
import 'package:client_tracker/main.dart' as app;
import 'package:client_tracker/models/app_user.dart';
import 'package:client_tracker/models/user_role.dart';
import 'package:client_tracker/repositories/auth_repository.dart';
import 'package:client_tracker/services/app_diagnostic_log.dart';
import 'package:client_tracker/services/database_key_store.dart';
import 'package:client_tracker/services/session_secrets.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../../test/perf/perf_data.dart';

final _said = File(Platform.environment['SAHUB_WEIGHT']!);

/// A line: when (the computer's clock, in ms), and what.
void _say(String what) => _said.writeAsStringSync(
  '${DateTime.now().millisecondsSinceEpoch};$what\n',
  mode: FileMode.append,
);

Future<void> main() async {
  if (Platform.environment['SAHUB_SEED'] != null) return _seed();
  _say('dart');
  unawaited(app.main());
  // (Made by main() in its first line.)
  var first = true;
  var home = false;
  bool there(Element from) {
    if (from.widget is HomeShell) return true;
    var found = false;
    from.visitChildren((e) => found = found || there(e));
    return found;
  }

  SchedulerBinding.instance.addPersistentFrameCallback((_) {
    if (home) return;
    final root = WidgetsBinding.instance.rootElement;
    if (root == null) return;
    final now = there(root);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (first) _say('first picture');
      first = false;
      if (now && !home) {
        home = true;
        _say('home');
        _watch();
      }
    });
  });
}

/// How long the app doesn't answer, for the first ten seconds: what a click
/// would wait.
void _watch() {
  final clock = Stopwatch()..start();
  var last = 0, longest = 0, held = 0, settled = 0;
  Timer.periodic(const Duration(milliseconds: 5), (timer) {
    final now = clock.elapsedMilliseconds;
    final gap = now - last;
    if (gap > longest) longest = gap;
    if (gap > 50) {
      held += gap;
      settled = now;
    }
    last = now;
    if (now < 10000) return;
    timer.cancel();
    _say('pauses;$longest;$held;$settled');
    for (final e in AppDiagnosticLog.recent.where(
      (e) => e.event == DiagnosticEvent.startupTimed,
    )) {
      if (DateTime.now().difference(e.at) < const Duration(seconds: 30)) {
        _say('steps;${e.detail}');
      }
    }
    _say('done');
  });
}

Future<void> _seed() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final db = await openAppDatabase(
      platformDataDirectory((await getApplicationSupportDirectory()).path),
      keys: DatabaseKeyStore(),
      rollingBackup: false,
    );
    seedBigOffice(db);
    AuthRepository(db, await SessionSecrets.load()).saveSignIn(
      const AppUser(
        id: 1,
        username: 'somebody',
        fullName: 'Somebody',
        role: UserRole.admin,
      ),
      'pretend',
      token: 'pretend',
      remember: true,
    );
    // (Kept in the background.)
    await Future<void>.delayed(const Duration(seconds: 3));
    db.close();
    _say('seeded');
    exit(0);
  } catch (e, s) {
    _say('failed $e $s'.replaceAll('\n', ' '));
    exit(4);
  }
}
