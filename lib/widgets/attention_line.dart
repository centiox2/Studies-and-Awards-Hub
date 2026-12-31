import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../design/app_theme.dart';
import '../services/airtable_sync_service.dart';
import '../services/auto_backup.dart';
import '../services/edit_queue.dart';
import '../services/update_check.dart';
import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import 'clarity.dart';
import 'motion.dart';
import 'offline_details.dart';
import 'queued_edits.dart';
import 'update_prompt.dart';

/// Something that needs attention, said in one line above the page.
class Attention {
  const Attention({
    required this.id,
    required this.icon,
    required this.tone,
    required this.text,
    this.action,
    this.onAction,
    this.onDismiss,
  });

  final String id;
  final IconData icon;
  final PillTone tone;
  final String text;
  final String? action;
  final void Function(BuildContext context, WidgetRef ref)? onAction;
  final void Function(WidgetRef ref)? onDismiss;
}

void _openSettings(WidgetRef ref, String category) {
  ref.read(settingsCategoryRequestProvider.notifier).open(category);
  ref.read(navTabProvider.notifier).set(AppTab.settings);
}

/// Backups older than this are worth a word (they're saved daily while
/// the app is used).
const backupStaleAfter = Duration(days: 3);

/// What needs attention now, most important first: the start-up health
/// check (sign-in and sync, Airtable, backups), being offline, and a new
/// version. Empty when all is well, which is most of the time.
final attentionProvider = Provider<List<Attention>>((ref) {
  final sync = ref.watch(cloudSyncProvider);
  final update = ref.watch(updateCheckProvider);
  final admin = ref.watch(isAdminProvider);
  final backups = ref.watch(autoBackupProvider);
  final airtable = admin ? ref.watch(airtableStatusProvider).value : null;
  final edits = ref.watch(editQueueProvider);
  final refused = edits.where((q) => q.error != null).length;
  final waiting = edits.length - refused;
  final when = DateFormat('d MMM, HH:mm');
  String changes(int n) => n == 1 ? '1 change' : '$n changes';
  return [
    if (refused > 0)
      Attention(
        id: 'edits-refused',
        icon: Icons.error_outline,
        tone: PillTone.negative,
        text:
            '${changes(refused)} made offline ${refused == 1 ? 'wasn’t' : 'weren’t'} accepted when sent.',
        action: 'Review',
        onAction: (context, _) => showQueuedEdits(context),
      ),
    if (sync.phase == SyncPhase.error)
      Attention(
        id: 'sync-error',
        icon: Icons.error_outline,
        tone: PillTone.negative,
        text: sync.message ?? 'Something went wrong syncing with the team.',
        // (Only admins have that part of Settings.)
        action: admin ? 'Open settings' : 'Details',
        onAction: (context, ref) => admin
            ? _openSettings(ref, 'data/sync')
            : showOfflineDetails(context),
      ),
    if (sync.phase == SyncPhase.offline)
      Attention(
        id: 'offline',
        icon: Icons.cloud_off_outlined,
        tone: PillTone.warning,
        text: sync.pending + waiting > 0
            ? 'You’re offline. ${sync.pending + waiting == 1 ? '1 change is' : '${sync.pending + waiting} changes are'} saved here and will sync when you’re back online.'
            : 'You’re offline. Changes are saved here and will sync when you’re back online.',
        action: 'Details',
        onAction: (context, _) => showOfflineDetails(context),
      ),
    if (waiting > 0 && sync.phase != SyncPhase.offline)
      Attention(
        id: 'edits-waiting',
        icon: Icons.cloud_upload_outlined,
        tone: PillTone.warning,
        text:
            '${changes(waiting)} made offline ${waiting == 1 ? 'is' : 'are'} waiting to be sent.',
        action: 'Review',
        onAction: (context, _) => showQueuedEdits(context),
      ),
    if (sync.phase == SyncPhase.live && sync.heldBack > 0)
      Attention(
        id: 'held-back',
        icon: Icons.cloud_upload_outlined,
        tone: PillTone.warning,
        text:
            'The online database didn’t accept ${sync.heldBack == 1 ? 'one change' : '${sync.heldBack} changes'} from this device.',
        action: admin ? 'Open settings' : null,
        onAction: (_, ref) => _openSettings(ref, 'data/backup'),
      ),
    if (airtable != null && airtable.enabled && airtable.failing)
      Attention(
        id: 'airtable',
        icon: Icons.sync_problem_outlined,
        tone: PillTone.warning,
        text: airtable.lastErrorAt == null
            ? 'Applications couldn’t be read from Airtable.'
            : 'Applications couldn’t be read from Airtable since ${when.format(airtable.lastErrorAt!)}.',
        action: 'Open settings',
        onAction: (_, ref) => _openSettings(ref, 'connections/airtable'),
      ),
    if (admin &&
        backups.enabled &&
        backups.loaded &&
        backups.last != null &&
        DateTime.now().difference(backups.last!) > backupStaleAfter)
      Attention(
        id: 'backup',
        icon: Icons.backup_outlined,
        tone: PillTone.warning,
        text:
            'The last automatic backup on this device was ${when.format(backups.last!)}.',
        action: 'Open settings',
        onAction: (_, ref) => _openSettings(ref, 'data/auto-backup'),
      ),
    // Downloaded already, so one click installs it. Restarts only when
    // asked to.
    if (update.offered && update.phase == UpdatePhase.ready)
      Attention(
        id: 'update',
        icon: update.restarts ? Icons.restart_alt : Icons.system_update,
        tone: update.problem == null ? PillTone.positive : PillTone.warning,
        text: update.problem == null
            ? update.quiet
                  // Short: two lines on a phone.
                  ? 'Update ready. It installs by itself when you’re away.'
                  : 'Update ready: S&A Hub ${update.version}.'
            : 'S&A Hub ${update.version} didn’t finish installing.',
        action: update.problem != null
            ? 'Try again'
            : update.restarts
            ? 'Restart'
            : update.quiet
            ? 'Update now'
            : 'Install',
        onAction: restartToUpdate,
        onDismiss: (ref) => ref.read(updateCheckProvider.notifier).later(),
      ),
    if (update.offered && update.phase == UpdatePhase.available)
      Attention(
        id: 'update',
        icon: Icons.system_update_alt,
        tone: PillTone.positive,
        text: update.size == null
            ? 'S&A Hub ${update.version} is available.'
            : 'S&A Hub ${update.version} is available '
                  '(${updateSize(update.size!)}).',
        action: 'Download',
        onAction: (_, ref) => downloadUpdate(ref),
        onDismiss: (ref) => ref.read(updateCheckProvider.notifier).later(),
      ),
  ];
});

/// One line above the page when something needs attention; nothing
/// otherwise.
class AttentionLine extends ConsumerStatefulWidget {
  const AttentionLine({super.key});

  @override
  ConsumerState<AttentionLine> createState() => _AttentionLineState();
}

class _AttentionLineState extends ConsumerState<AttentionLine> {
  /// The others too, under the first.
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(attentionProvider);
    final theme = Theme.of(context);
    final c = context.clarity;
    return SmoothSize(
      duration: Motion.medium,
      alignment: Alignment.topCenter,
      child: all.isEmpty
          ? const SizedBox(width: double.infinity)
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _line(context, all.first, all.length - 1, theme, c),
                if (_all)
                  for (final a in all.skip(1)) _line(context, a, 0, theme, c),
              ],
            ),
    );
  }

  Widget _line(
    BuildContext context,
    Attention a,
    int more,
    ThemeData theme,
    Clarity c,
  ) {
    final (fg, bg) = switch (a.tone) {
      PillTone.negative => (c.negativeFg, c.negativeFg.withValues(alpha: .10)),
      PillTone.warning => (c.warningFg, c.warningBg),
      PillTone.positive => (c.positiveFg, c.positiveBg),
      _ => (c.neutralFg, c.neutralBg),
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: ValueKey('attention-${a.id}'),
        width: double.infinity,
        color: bg,
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        child: Row(
          children: [
            Icon(a.icon, size: 18, color: fg),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                a.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: c.text),
              ),
            ),
            if (more > 0)
              TextButton(
                key: const ValueKey('attention-more'),
                style: TextButton.styleFrom(
                  foregroundColor: c.text,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => setState(() => _all = !_all),
                child: Text(_all ? 'Show less' : '$more more'),
              ),
            if (a.action != null)
              TextButton(
                key: ValueKey('attention-action-${a.id}'),
                style: TextButton.styleFrom(
                  foregroundColor: fg,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => a.onAction?.call(context, ref),
                child: Text(a.action!),
              ),
            if (a.onDismiss != null)
              IconButton(
                key: ValueKey('attention-dismiss-${a.id}'),
                tooltip: 'Not now',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                color: fg,
                onPressed: () => a.onDismiss!(ref),
                icon: const Icon(Icons.close),
              ),
          ],
        ),
      ),
    );
  }
}
