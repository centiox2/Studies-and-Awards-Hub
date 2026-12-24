import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/app_theme.dart';
import '../services/app_info.dart';
import '../services/update_check.dart';
import '../services/uploads.dart';
import 'motion.dart';
import 'typed_text.dart';

/// "Restart": installs the version that's ready. Asks first only if
/// something typed may not be saved; waits for what's still being sent.
/// Everything else (drafts, changes made offline) is already kept on this
/// device and is there when the app opens again.
Future<void> restartToUpdate(BuildContext context, WidgetRef ref) async {
  if (Uploads.busy) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Something is still being saved online. Restart in a moment.',
        ),
      ),
    );
    return;
  }
  final updates = ref.read(updateCheckProvider.notifier);
  final navigator = Navigator.of(context, rootNavigator: true);
  // Leaving a field saves it, where the page saves as you go.
  FocusManager.instance.primaryFocus?.unfocus();
  await Future<void>.delayed(Duration.zero);
  if (!context.mounted) return;
  if (TypedText.waiting) {
    final go = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('update-typed'),
        title: const Text('Restart now?'),
        content: const SizedBox(
          width: 380,
          child: Text(
            'You’ve typed something that may not be saved yet. Save it '
            'first, or restart without it.',
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('update-restart-anyway'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Restart anyway'),
          ),
          FilledButton(
            key: const ValueKey('update-not-yet'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not yet'),
          ),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
  }
  // Over the page until the app closes, so nothing new is started in it.
  var open = true;
  showUpdating(context).whenComplete(() => open = false);
  await updates.install();
  // Still here: it didn't start. The line above the page says so.
  if (open && navigator.mounted) navigator.pop();
}

/// "Updating S&A Hub", over everything, which can't be closed.
Future<void> showUpdating(BuildContext context) => showAppDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => const _Restarting(),
);

class _Restarting extends StatelessWidget {
  const _Restarting();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        key: const ValueKey('update-restarting'),
        title: const Text('Updating ${Dt.appName}'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(Dt.rPill),
                child: const LinearProgressIndicator(minHeight: 6),
              ),
              const SizedBox(height: 12),
              Text(
                'It closes now and opens again by itself in a moment.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: context.clarity.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// How updating stands, in words (Settings › Help › About).
String updateStatusText(UpdateState s, DateTime now) {
  final version = s.version;
  if (s.phase == UpdatePhase.none) {
    if (s.checking) return 'Checking for a new version…';
    if (s.problem == UpdateProblem.check) {
      return 'Couldn’t check for a new version. You may be offline.';
    }
    if (s.problem == UpdateProblem.download) {
      return 'A new version couldn’t be downloaded. It’s tried again later.';
    }
    final at = s.checkedAt;
    if (at == null) return 'Version ${AppInfo.version}.';
    final today =
        at.year == now.year && at.month == now.month && at.day == now.day;
    return 'You have the latest version. Checked '
        '${DateFormat(today ? 'HH:mm' : 'd MMM, HH:mm').format(at)}.';
  }
  return switch (s.phase) {
    UpdatePhase.downloading =>
      'Downloading version $version: ${(s.progress * 100).round()}%.',
    UpdatePhase.ready when s.problem == UpdateProblem.install =>
      'Version $version didn’t finish installing. Restart to try again.',
    UpdatePhase.ready =>
      'Version $version is ready. ${Dt.appName} closes and opens again by '
          'itself.',
    UpdatePhase.restarting => 'Installing version $version…',
    _ when s.problem == UpdateProblem.install =>
      'Version $version couldn’t install by itself. Download it and open '
          'the file.',
    _ =>
      'Version $version is available. Download it, then open the file to '
          'install it. Your data stays.',
  };
}

/// Settings › Help › About: how updating stands, and the one thing to do
/// about it. Nothing in a browser, which always has the latest version.
class UpdateRow extends ConsumerWidget {
  const UpdateRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!updatesHere) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final c = context.clarity;
    final s = ref.watch(updateCheckProvider);
    final trouble = s.problem != null;
    final Widget action = switch (s.phase) {
      UpdatePhase.ready || UpdatePhase.restarting => FilledButton.icon(
        key: const ValueKey('update-restart'),
        onPressed: s.phase == UpdatePhase.ready
            ? () => restartToUpdate(context, ref)
            : null,
        icon: const Icon(Icons.restart_alt),
        label: const Text('Restart to update'),
      ),
      UpdatePhase.available => FilledButton.icon(
        key: const ValueKey('update-download'),
        onPressed: () =>
            launchUrl(s.download!, mode: LaunchMode.externalApplication),
        icon: const Icon(Icons.download_outlined),
        label: const Text('Download'),
      ),
      UpdatePhase.none || UpdatePhase.downloading => OutlinedButton.icon(
        key: const ValueKey('update-check'),
        onPressed: s.checking || s.phase == UpdatePhase.downloading
            ? null
            : ref.read(updateCheckProvider.notifier).check,
        icon: const Icon(Icons.refresh),
        label: const Text('Check for updates'),
      ),
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: Wrap(
        key: const ValueKey('update-row'),
        spacing: 14,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          action,
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Text(
              updateStatusText(s, DateTime.now()),
              key: const ValueKey('update-status'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: trouble ? c.warningFg : c.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
