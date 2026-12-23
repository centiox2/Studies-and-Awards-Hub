import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../design/app_theme.dart';
import '../services/edit_queue.dart';
import 'motion.dart';

/// Edits made offline to one task, student or record of a table, waiting to be sent: what
/// each is, when it was made, and Try again / Discard. Nothing when none
/// wait.
class QueuedEditsBox extends ConsumerWidget {
  const QueuedEditsBox({super.key, required this.area, required this.target});

  final EditArea area;
  final String target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final edits = [
      for (final q in ref.watch(editQueueProvider))
        if (q.area == area && q.target == target) q,
    ];
    if (edits.isEmpty) return const SizedBox.shrink();
    final c = context.clarity;
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('queued-edits'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 6),
      decoration: BoxDecoration(
        color: c.warningBg,
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_upload_outlined, size: 16, color: c.warningFg),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  edits.length == 1
                      ? 'Waiting to send: 1 change'
                      : 'Waiting to send: ${edits.length} changes',
                  style: theme.textTheme.labelLarge?.copyWith(color: c.text),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (final q in edits) QueuedEditRow(edit: q, showTarget: false),
        ],
      ),
    );
  }
}

/// One edit waiting to be sent.
class QueuedEditRow extends ConsumerWidget {
  const QueuedEditRow({super.key, required this.edit, this.showTarget = true});

  final QueuedEdit edit;

  /// Show the whole label (which task or student) rather than just what.
  final bool showTarget;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final theme = Theme.of(context);
    final queue = ref.read(editQueueProvider.notifier);
    final q = edit;
    final refused = q.error != null;
    var label = q.label;
    if (!showTarget && q.area != EditArea.reports) {
      // "Status: Enrolled · Ana Silva" → "Status: Enrolled".
      final at = label.lastIndexOf(' · ');
      if (at > 0) label = label.substring(0, at);
    }
    final text = q.text;
    return Padding(
      key: ValueKey('queued-edit-${q.id}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: c.text,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (text != null && text.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '“${text.trim()}”',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    refused
                        ? 'Not sent: ${q.error}'
                        : 'Made ${DateFormat('d MMM, HH:mm').format(q.at)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: refused ? c.negativeFg : c.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (refused)
            TextButton(
              key: ValueKey('queued-retry-${q.id}'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: c.text,
              ),
              onPressed: () => queue.retry(q.id),
              child: const Text('Try again'),
            ),
          TextButton(
            key: ValueKey('queued-discard-${q.id}'),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: c.textSecondary,
            ),
            onPressed: () => _discard(context, queue, q),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
  }

  Future<void> _discard(
    BuildContext context,
    EditQueueNotifier queue,
    QueuedEdit q,
  ) async {
    // A note or a comment is someone's writing: asked first.
    if (q.text != null) {
      final ok = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('queued-discard-dialog'),
          title: const Text('Discard it?'),
          content: const Text(
            'It hasn’t been sent, so it will be gone from this device too.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep'),
            ),
            FilledButton(
              key: const ValueKey('queued-discard-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    queue.discard(q.id);
  }
}

/// Everything waiting to be sent from this device, with Send now.
Future<void> showQueuedEdits(BuildContext context) => showAppDialog<void>(
  page: true,
  context: context,
  builder: (context) => const _QueuedEditsDialog(),
);

class _QueuedEditsDialog extends ConsumerStatefulWidget {
  const _QueuedEditsDialog();

  @override
  ConsumerState<_QueuedEditsDialog> createState() => _QueuedEditsDialogState();
}

class _QueuedEditsDialogState extends ConsumerState<_QueuedEditsDialog> {
  bool _sending = false;

  Future<void> _send() async {
    setState(() => _sending = true);
    await ref.read(editQueueProvider.notifier).flush();
    if (mounted) setState(() => _sending = false);
  }

  @override
  Widget build(BuildContext context) {
    final edits = ref.watch(editQueueProvider);
    final c = context.clarity;
    return AlertDialog(
      key: const ValueKey('queued-edits-dialog'),
      title: const Text('Waiting to send'),
      content: SizedBox(
        width: 460,
        child: edits.isEmpty
            ? Text(
                'Everything has been sent.',
                style: TextStyle(color: c.textSecondary),
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Made while offline. They’re sent by themselves when '
                      'the connection is back.',
                      style: TextStyle(color: c.textSecondary),
                    ),
                    const SizedBox(height: 8),
                    for (final (i, q) in edits.indexed) ...[
                      if (i > 0) Divider(height: 1, color: c.borderSubtle),
                      QueuedEditRow(edit: q),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (edits.any((q) => q.error == null))
          FilledButton.icon(
            key: const ValueKey('queued-send-now'),
            onPressed: _sending ? null : _send,
            icon: _sending
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.cloud_upload_outlined, size: 18),
            label: const Text('Send now'),
          ),
      ],
    );
  }
}
