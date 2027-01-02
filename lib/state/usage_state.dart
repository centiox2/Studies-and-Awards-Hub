import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/app_diagnostic_log.dart';
import '../services/device_facts.dart';
import '../services/error_reporter.dart';
import '../services/opened_notes.dart';
import '../services/usage/usage.dart';
import 'app_state.dart';
import 'cloud_sync.dart';

/// Counts the app's use while someone is signed in and an admin has it
/// switched on ([Usage], docs/app-insights.md), and sends the error reports
/// that waited once there is a connection. Kept alive by the shell.
final usageWatchProvider = NotifierProvider<UsageWatch, bool?>(UsageWatch.new);

/// Whether it counts; null while the server hasn't said.
class UsageWatch extends Notifier<bool?> {
  @override
  bool? build() {
    final user = ref.watch(currentUserProvider.select((u) => u?.id));
    if (user == null || !ref.watch(accountsEnabledProvider)) return null;
    ref.onDispose(Usage.stop);
    final cloud = ref.read(cloudSyncProvider.notifier);
    OpenedNotes.send = (kind, what, lines) => cloud.callAsUser('opened_note', {
      'p_kind': kind,
      'p_what': what,
      'p_lines': lines,
    });
    DeviceFacts.start(
      (facts) => cloud.callAsUser('device_facts', {'p_facts': facts}),
    );
    ref.onDispose(OpenedNotes.stop);
    ref.onDispose(DeviceFacts.stop);
    final seen = AppLifecycleListener(
      onStateChange: (s) {
        if (s == AppLifecycleState.hidden || s == AppLifecycleState.paused) {
          Usage.away();
        } else if (s == AppLifecycleState.resumed) {
          Usage.back();
        }
      },
    );
    ref.onDispose(seen.dispose);
    ref.listen(cloudSyncProvider.select((s) => s.phase == SyncPhase.live), (
      _,
      live,
    ) {
      if (!live) return;
      unawaited(ErrorReporter.sendWaiting());
      unawaited(OpenedNotes.sendWaiting());
      // (Also when it's off: an app that stays open for days hears of it.)
      if (!Usage.on) unawaited(_ask());
    }, fireImmediately: true);
    return null;
  }

  bool _asking = false;

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    try {
      final said = await ref
          .read(cloudSyncProvider.notifier)
          .callAsUser('usage_state');
      if (ref.mounted) set(said is Map && said['on'] == true);
    } catch (_) {
      // (Asked again when the connection is back.)
    } finally {
      _asking = false;
    }
  }

  /// What the server says, or an admin has just chosen.
  void set(bool on) {
    state = on;
    if (!on) return Usage.stop();
    if (Usage.on) return;
    final cloud = ref.read(cloudSyncProvider.notifier);
    Usage.start(
      (batch) => cloud.callAsUser('usage_add', {'p_batch': batch}),
      page: AppDiagnosticLog.page,
    );
  }
}
