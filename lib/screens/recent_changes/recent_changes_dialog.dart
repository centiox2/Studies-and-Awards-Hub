import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/change_history.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';

/// Recent changes: what the person signed in changed on this device, newest
/// first, each with Undo.
Future<void> showRecentChanges(BuildContext context) => showAppDialog<void>(
  page: true,
  context: context,
  builder: (_) => const RecentChangesDialog(),
);

/// Ctrl+Z outside a text box: takes back the newest change that can be,
/// and says how it went. False when there was nothing to undo.
Future<bool> undoLatestChange(BuildContext context, WidgetRef ref) async {
  final history = ref.read(changeHistoryProvider.notifier);
  final change = history.latest;
  if (change == null) return false;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final outcome = await history.undo(change);
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(undoMessage(change, outcome)),
        duration: const Duration(seconds: 4),
      ),
    );
  return true;
}

IconData areaIcon(ChangeArea a) => switch (a) {
  ChangeArea.money => Icons.payments_outlined,
  ChangeArea.clients => Icons.person_search_outlined,
  ChangeArea.todos => Icons.checklist,
};

class RecentChangesDialog extends ConsumerStatefulWidget {
  const RecentChangesDialog({super.key});

  @override
  ConsumerState<RecentChangesDialog> createState() =>
      _RecentChangesDialogState();
}

class _RecentChangesDialogState extends ConsumerState<RecentChangesDialog> {
  ChangeArea? _area;

  /// Changes being undone right now (their buttons wait).
  final _busy = <int>{};

  /// What the last undo of each change said, when it didn't work.
  final _notes = <int, String>{};

  Future<void> _undo(RecentChange change) async {
    setState(() {
      _busy.add(change.id);
      _notes.remove(change.id);
    });
    final outcome = await ref.read(changeHistoryProvider.notifier).undo(change);
    if (!mounted) return;
    setState(() {
      _busy.remove(change.id);
      if (outcome != UndoOutcome.done) {
        _notes[change.id] = undoMessage(change, outcome);
      }
    });
    if (outcome == UndoOutcome.done) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(undoMessage(change, outcome)),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final history = ref.watch(changeHistoryProvider);
    final notifier = ref.read(changeHistoryProvider.notifier);
    final areas = {for (final h in history) h.area};
    final shown = [
      for (final h in history)
        if (_area == null || h.area == _area) h,
    ];

    Widget chip(ChangeArea? a, String label) => Padding(
      padding: const EdgeInsets.only(right: 6, bottom: 6),
      child: ChoiceChip(
        key: ValueKey('recent-area-${a?.name ?? 'all'}'),
        label: Text(label),
        selected: _area == a,
        onSelected: (_) => setState(() => _area = a),
        visualDensity: VisualDensity.compact,
      ),
    );

    final body = history.isEmpty
        ? Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.history_toggle_off, size: 34, color: c.textMuted),
                  const SizedBox(height: 10),
                  Text(
                    'Nothing yet. Payments, to-dos you delete or clear, and '
                    'client status or step dates you change on this device '
                    'show here, and each can be undone.',
                    key: const ValueKey('recent-empty'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          )
        : ListView.builder(
            key: const ValueKey('recent-list'),
            itemCount: shown.length,
            itemBuilder: (context, i) {
              final h = shown[i];
              final dayChanged = i == 0 || !_sameDay(shown[i - 1].at, h.at);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (dayChanged)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : 14, bottom: 4),
                      child: Text(
                        _dayLabel(h.at),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: c.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  _ChangeRow(
                    change: h,
                    canUndo: notifier.canUndo(h),
                    busy: _busy.contains(h.id),
                    note: _notes[h.id],
                    onUndo: () => _undo(h),
                  ),
                ],
              );
            },
          );

    return AlertDialog(
      key: const ValueKey('recent-changes'),
      title: const Text('Recent changes'),
      content: SizedBox(
        width: 620,
        height: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Your last ${ChangeHistory.keep} changes on this device. Undo '
              'puts one back as it was, unless someone changed it again '
              'since. Ctrl+Z undoes the newest.',
              style: muted,
            ),
            if (areas.length > 1) ...[
              const SizedBox(height: 10),
              Wrap(
                children: [
                  chip(null, 'All'),
                  for (final a in ChangeArea.values)
                    if (areas.contains(a)) chip(a, a.label),
                ],
              ),
            ],
            Divider(height: 16, color: c.borderSubtle),
            Expanded(child: body),
          ],
        ),
      ),
      actions: [
        if (history.isNotEmpty)
          TextButton(
            key: const ValueKey('recent-clear'),
            onPressed: () => notifier.clear(),
            child: const Text('Clear list'),
          ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _dayLabel(DateTime at) {
  final now = DateTime.now();
  if (_sameDay(at, now)) return 'Today';
  if (_sameDay(at, now.subtract(const Duration(days: 1)))) return 'Yesterday';
  return DateFormat('EEEE d MMMM').format(at);
}

class _ChangeRow extends StatelessWidget {
  const _ChangeRow({
    required this.change,
    required this.canUndo,
    required this.busy,
    required this.onUndo,
    this.note,
  });

  final RecentChange change;
  final bool canUndo;
  final bool busy;
  final String? note;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final h = change;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    return Container(
      key: ValueKey('recent-${h.id}'),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.borderSubtle)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.neutralBg,
              borderRadius: BorderRadius.circular(Dt.rSm),
            ),
            child: Icon(areaIcon(h.area), size: 17, color: c.textSecondary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  h.title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: h.undone ? c.textMuted : c.text,
                    decoration: h.undone ? TextDecoration.lineThrough : null,
                  ),
                ),
                if (h.detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      h.detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '${h.area.label} · ${DateFormat('HH:mm').format(h.at)}',
                    style: muted?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (note != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      note!,
                      key: ValueKey('recent-note-${h.id}'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.negativeFg,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (h.undone)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: StatusPill('Undone'),
            )
          else if (canUndo)
            OutlinedButton.icon(
              key: ValueKey('recent-undo-${h.id}'),
              onPressed: busy ? null : onUndo,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              icon: busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.undo, size: 16),
              label: const Text('Undo'),
            ),
        ],
      ),
    );
  }
}
