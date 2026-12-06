import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';
import '../state/app_visibility.dart';
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'app_diagnostic_log.dart';

final aiSummaryServiceProvider = Provider(
  (ref) => AiSummaryService(
    ref.read(cloudSyncProvider.notifier).callAsUserWhenReady,
  ),
);

class AiSummaryService {
  AiSummaryService(this.call);
  final Future<Object?> Function(String, [Map<String, Object?>?]) call;
  Future<bool> access() async => await call('ai_summary_access') == true;
  Future<Map<String, dynamic>> read() async =>
      Map<String, dynamic>.from(await call('ai_summary_read') as Map);

  /// Whether asking questions is on, and this person's recent questions
  /// (admins and managers).
  Future<Map<String, dynamic>> askList() async =>
      Map<String, dynamic>.from(await call('ai_ask_list') as Map);

  /// Asks a question about the data; the answer arrives in [askList].
  Future<Map<String, dynamic>> ask(String question) async =>
      Map<String, dynamic>.from(
        await call('ai_ask', {'p_question': question.trim()}) as Map,
      );
  Future<Map<String, dynamic>> settings() async =>
      Map<String, dynamic>.from(await call('ai_summary_settings') as Map);
  Future<Map<String, dynamic>> generate() async {
    AppDiagnosticLog.record(DiagnosticEvent.reportRequested);
    try {
      final result = Map<String, dynamic>.from(
        await call('ai_summary_generate') as Map,
      );
      AppDiagnosticLog.record(DiagnosticEvent.reportQueued);
      return result;
    } catch (_) {
      AppDiagnosticLog.record(DiagnosticEvent.reportRequestFailed);
      rethrow;
    }
  }

  Future<void> save({
    required bool enabled,
    required String model,
    required List<int> users,
    String? key,
  }) async {
    final replacement = key?.trim();
    await call('ai_summary_configure', {
      'p_enabled': enabled,
      'p_model': model,
      'p_user_ids': users,
      if (replacement != null && replacement.isNotEmpty) 'p_key': replacement,
    });
  }
}

/// Checks again after [interval]; while the window is hidden, as soon as
/// it's back instead.
void _refresh(Ref ref, Duration interval) {
  final timer = Timer(interval, () {
    if (!ref.mounted) return;
    if (ref.read(appVisibleProvider)) {
      ref.invalidateSelf();
      return;
    }
    ref.listen(appVisibleProvider, (_, visible) {
      if (visible) ref.invalidateSelf();
    });
  });
  ref.onDispose(timer.cancel);
}

/// How often access to the summary is checked again: it changes only when
/// an admin grants or removes it.
const summaryAccessEvery = Duration(minutes: 10);

/// A request that didn't get through is tried again three times, slowly
/// (5, 10, then 20 seconds on); an answer from the server, or a page that
/// may not be shown, is not. Coming back online loads it again anyway.
Duration? summaryRetry(int count, Object error) =>
    error is CloudException || error is StateError || count >= 3
    ? null
    : Duration(seconds: 5 << count);

final aiSummaryAccessProvider = FutureProvider.autoDispose<bool>((ref) async {
  if (!ref.watch(accountsEnabledProvider) ||
      ref.watch(currentUserProvider.select((user) => user?.id)) == null) {
    return false;
  }
  var failed = false;
  ref.listen(cloudSyncProvider.select((state) => state.phase), (
    previous,
    next,
  ) {
    if (previous != next && next == SyncPhase.live && failed) {
      ref.invalidateSelf();
    }
  });
  try {
    final granted = await ref.watch(aiSummaryServiceProvider).access();
    if (ref.mounted) _refresh(ref, summaryAccessEvery);
    return granted;
  } catch (_) {
    failed = true;
    rethrow;
  }
}, retry: summaryRetry);
final aiSummariesProvider = FutureProvider.autoDispose<Map<String, dynamic>>((
  ref,
) async {
  ref.watch(currentUserProvider.select((user) => user?.id));
  final service = ref.watch(aiSummaryServiceProvider);
  // Rechecking access may replace the Future without changing the grant.
  // Only a change to the effective grant should invalidate a loaded report.
  if (!ref.watch(aiSummaryAccessProvider.select(summaryAccessGranted))) {
    throw StateError('Access has not been assigned.');
  }
  final result = await service.read();
  if (ref.mounted && const {'queued', 'running'}.contains(result['status'])) {
    _refresh(ref, const Duration(seconds: 3));
  }
  return result;
}, retry: summaryRetry);

/// Questions about the data, for admins and managers (the server says who
/// may ask). Looks again every few seconds while one is being answered.
final aiAskProvider = FutureProvider.autoDispose<Map<String, dynamic>>((
  ref,
) async {
  ref.watch(currentUserProvider.select((user) => user?.id));
  if (!ref.watch(aiSummaryAccessProvider.select(summaryAccessGranted))) {
    throw StateError('Access has not been assigned.');
  }
  final result = await ref.watch(aiSummaryServiceProvider).askList();
  final pending = (result['questions'] as List? ?? const [])
      .whereType<Map>()
      .any((q) => const {'queued', 'running'}.contains(q['status']));
  if (ref.mounted && pending) _refresh(ref, const Duration(seconds: 3));
  return result;
}, retry: summaryRetry);

/// What to tell someone whose question wasn't taken.
String askError(Object error) =>
    switch (error is CloudException ? error.code : null) {
      'ask_length' => 'Write a question of 5 to 300 characters.',
      'ask_busy' => 'Your last question is still being answered.',
      'ask_limit' => 'You’ve asked 20 questions today. Try again tomorrow.',
      'ask_not_ready' => 'Asking questions isn’t switched on.',
      'access_denied' => 'Only admins and managers can ask questions.',
      _ => 'The question couldn’t be sent. Check the internet and try again.',
    };

final aiSummarySettingsProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
      ref.watch(currentUserProvider);
      return ref.watch(aiSummaryServiceProvider).settings();
    });

String summaryStatus(Map<String, dynamic> data) {
  if (data['status'] == 'queued' || data['status'] == 'running') {
    return 'A new report is being prepared. The last successful report remains available.';
  }
  if (data['status'] == 'failed') {
    final reason = data['error_message'] as String?;
    return reason == null || reason.isEmpty
        ? 'The latest report could not be generated. Earlier reports remain available.'
        : '$reason Earlier successful reports remain available.';
  }
  if (data['status'] == 'ready') {
    return data['enabled'] == true
        ? 'Today’s summary is ready.'
        : 'Your report is ready. The daily schedule is off.';
  }
  if (data['configured'] != true) {
    return 'Waiting for Admin to configure Gemini in Settings.';
  }
  if (data['enabled'] != true) {
    return 'The daily schedule is off. Admin can generate a report at any time.';
  }
  if (summaryMissed(data)) {
    return data['can_generate'] == true
        ? 'Today’s scheduled report didn’t run. Generate it now. If this '
              'happens again, check the daily-ai-summary function in Supabase.'
        : 'Today’s scheduled report didn’t run. Admin can generate it.';
  }
  return 'The next summary will be prepared after 5 pm (Nairobi), at 5:05 pm.';
}

/// Today's scheduled report should have been made by now and wasn't (the
/// server says so after 5:45 pm Nairobi): shown as a warning.
bool summaryMissed(Map<String, dynamic> data) =>
    data['missed'] == true &&
    data['enabled'] == true &&
    data['configured'] == true &&
    !const {'queued', 'running', 'ready', 'failed'}.contains(data['status']);

bool summaryAccessGranted(AsyncValue<bool> access) =>
    !access.hasError && !access.isReloading && access.value == true;
