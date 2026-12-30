import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../design/app_icons.dart';
import '../design/app_theme.dart';
import '../services/edit_queue.dart';
import '../state/cloud_sync.dart';
import 'parts/parts.dart';
import 'queued_edits.dart';

/// "You're offline": since when, what waits on this device, what still
/// works, and Try again.
Future<void> showOfflineDetails(BuildContext context) => showAppWindow<void>(
  context: context,
  width: WindowWidth.small,
  builder: (_) => const _OfflineDetails(),
);

class _OfflineDetails extends ConsumerStatefulWidget {
  const _OfflineDetails();

  @override
  ConsumerState<_OfflineDetails> createState() => _OfflineDetailsState();
}

class _OfflineDetailsState extends ConsumerState<_OfflineDetails> {
  bool _trying = false;
  bool _tried = false;

  Future<void> _again() async {
    setState(() => _trying = true);
    try {
      await ref.read(cloudSyncProvider.notifier).syncNow();
    } finally {
      if (mounted) {
        setState(() {
          _trying = false;
          _tried = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final sync = ref.watch(cloudSyncProvider);
    final edits = ref.watch(editQueueProvider).length;
    final waiting = sync.pending + edits;
    final last = sync.lastSynced;
    final offline = sync.phase == SyncPhase.offline;
    Widget line(IconData icon, String title, String text) => Padding(
      padding: const EdgeInsets.only(top: Dt.s16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c.textSecondary),
          const SizedBox(width: Dt.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleSmall),
                Text(
                  text,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return AppWindow(
      key: const ValueKey('offline-details'),
      title: offline ? 'You’re offline' : 'You’re back online',
      width: WindowWidth.small,
      cancel: 'Close',
      main: !offline
          ? null
          : AppButton(
              _trying ? 'Trying' : 'Try again',
              key: const ValueKey('offline-again'),
              kind: ButtonKind.main,
              onPressed: _trying ? null : _again,
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            !offline
                ? 'Changes are being sent and received again.'
                : last == null
                ? 'The app can’t reach the team’s data right now.'
                : 'Last up to date '
                      '${DateFormat('d MMM, HH:mm').format(last)}.',
            style: theme.textTheme.bodyMedium,
          ),
          if (_tried && offline && !_trying)
            Padding(
              padding: const EdgeInsets.only(top: Dt.s8),
              child: Text(
                'Still no connection. Check the Wi-Fi or mobile data.',
                key: const ValueKey('offline-still'),
                style: theme.textTheme.bodySmall?.copyWith(color: c.warningFg),
              ),
            ),
          line(
            Icons.cloud_upload_outlined,
            waiting == 0
                ? 'Nothing is waiting to be sent'
                : waiting == 1
                ? '1 change is waiting to be sent'
                : '$waiting changes are waiting to be sent',
            'What you change now is kept on this device and sent by itself '
            'when the connection is back.',
          ),
          if (edits > 0)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.only(left: 32, top: Dt.s4),
                child: AppButton(
                  'Show them',
                  key: const ValueKey('offline-edits'),
                  kind: ButtonKind.quiet,
                  onPressed: () => showQueuedEdits(context),
                ),
              ),
            ),
          if (offline) ...[
            line(
              AppIcons.chosen,
              'Still works',
              'Reading what you opened before, comments and messages in '
                  'words, records in Tables, the tracker, to-dos and the '
                  'file converter.',
            ),
            line(
              AppIcons.notSent,
              'Needs the internet',
              'Sending files and voice messages, opening files, and what '
                  'colleagues changed since.',
            ),
          ],
        ],
      ),
    );
  }
}
