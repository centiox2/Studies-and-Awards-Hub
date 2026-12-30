import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/app_theme.dart';
import '../services/edit_queue.dart' show EditWaiting;
import 'app_dialog.dart';
import 'motion.dart';

/// How a change made to many rows at once went.
class BulkOutcome<T> {
  const BulkOutcome({
    required this.done,
    required this.waiting,
    required this.failed,
  });

  /// Changed online.
  final int done;

  /// Kept on this device (offline), sent when the connection is back.
  final int waiting;

  /// The rows it didn't work for, and why in words.
  final List<(T, String)> failed;

  int get total => done + waiting + failed.length;
  bool get allDone => waiting == 0 && failed.isEmpty;
}

/// Changes [items] one after another with [apply], telling [onProgress]
/// after each. A row that waits to be sent (offline, [EditWaiting]) counts
/// as waiting; one that fails is noted with [describe]'s words and the
/// rest still go.
Future<BulkOutcome<T>> runBulk<T>(
  List<T> items, {
  required Future<void> Function(T) apply,
  required String Function(Object) describe,
  void Function(int done, int total)? onProgress,
}) async {
  var done = 0, waiting = 0;
  final failed = <(T, String)>[];
  for (final (i, item) in items.indexed) {
    try {
      await apply(item);
      done++;
    } on EditWaiting {
      waiting++;
    } catch (e) {
      failed.add((item, describe(e)));
    }
    onProgress?.call(i + 1, items.length);
  }
  return BulkOutcome(done: done, waiting: waiting, failed: failed);
}

/// Asks before changing many rows: "Change status for 12 students?".
/// [note] says more (what's left out). True to go ahead.
Future<bool> confirmBulk(
  BuildContext context, {
  required String title,
  required String message,
  String? note,
  required String action,
}) async =>
    await showAppDialog<bool>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AppDialog(
          key: const ValueKey('bulk-confirm'),
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(message),
                if (note != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 16,
                        color: context.clarity.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          note,
                          key: const ValueKey('bulk-confirm-note'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: context.clarity.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            DismissButton(
              'Cancel',
              onPressed: () => Navigator.pop(context, false),
            ),
            FilledButton(
              key: const ValueKey('bulk-confirm-go'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        );
      },
    ) ??
    false;

/// Runs [runBulk] with a window showing how far it got ("4 of 12"), which
/// can't be closed meanwhile. When anything didn't go through, the caller
/// shows [showBulkProblems] (after its own busy state is cleared).
Future<BulkOutcome<T>> runBulkWithProgress<T>(
  BuildContext context, {
  required String title,
  required List<T> items,
  required Future<void> Function(T) apply,
  required String Function(Object) describe,
}) async {
  final progress = ValueNotifier<int>(0);
  final navigator = Navigator.of(context, rootNavigator: true);
  var open = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (context) => PopScope(
      canPop: false,
      child: AppDialog(
        key: const ValueKey('bulk-progress'),
        title: Text(title),
        content: SizedBox(
          width: 360,
          child: ValueListenableBuilder<int>(
            valueListenable: progress,
            builder: (context, n, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(Dt.rPill),
                  child: LinearProgressIndicator(
                    value: items.isEmpty ? null : n / items.length,
                    minHeight: 6,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '$n of ${items.length}',
                  key: const ValueKey('bulk-progress-count'),
                  style: Dt.tab(Theme.of(context).textTheme.bodySmall!)
                      .copyWith(color: context.clarity.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  ).whenComplete(() => open = false);
  final BulkOutcome<T> outcome;
  try {
    outcome = await runBulk(
      items,
      apply: apply,
      describe: describe,
      onProgress: (n, _) => progress.value = n,
    );
  } finally {
    if (open) navigator.pop();
    progress.dispose();
  }
  return outcome;
}

/// Which rows didn't go through, and why; and how many wait to be sent.
Future<void> showBulkProblems<T>(
  BuildContext context,
  BulkOutcome<T> o,
  String Function(T) name,
) => showAppDialog<void>(
  context: context,
  builder: (context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return AppDialog(
      key: const ValueKey('bulk-problems'),
      title: Text(
        o.failed.isEmpty
            ? 'Saved on this device'
            : '${o.failed.length} of ${o.total} not changed',
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              [
                if (o.done > 0) '${o.done} changed.',
                if (o.waiting > 0)
                  '${o.waiting} saved on this device: they go when '
                      'you’re back online.',
              ].join(' '),
              key: const ValueKey('bulk-problems-summary'),
            ),
            if (o.failed.isNotEmpty) ...[
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final (item, why) in o.failed)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.error_outline,
                              size: 16,
                              color: c.negativeFg,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: name(item),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    TextSpan(
                                      text: ' · $why',
                                      style: TextStyle(color: c.textSecondary),
                                    ),
                                  ],
                                ),
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        FilledButton(
          key: const ValueKey('bulk-problems-ok'),
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    );
  },
);

/// Ctrl+C (⌘C on a Mac) copies the chosen rows while choosing: [onCopy]
/// (null: off). Typing in a text box keeps its own Ctrl+C.
class CopyRowsShortcut extends StatelessWidget {
  const CopyRowsShortcut({
    super.key,
    required this.onCopy,
    required this.child,
  });

  final VoidCallback? Function() onCopy;
  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.keyC, control: true): _CopyRows(),
      SingleActivator(LogicalKeyboardKey.keyC, meta: true): _CopyRows(),
    },
    child: Actions(actions: {_CopyRows: _CopyRowsAction(onCopy)}, child: child),
  );
}

class _CopyRows extends Intent {
  const _CopyRows();
}

class _CopyRowsAction extends Action<_CopyRows> {
  _CopyRowsAction(this.onCopy);
  final VoidCallback? Function() onCopy;

  /// Off while a text box has the cursor (its own copy goes on) or when
  /// nothing is being chosen: the key goes on to whatever else uses it.
  @override
  bool isEnabled(_CopyRows intent) {
    final focus = FocusManager.instance.primaryFocus?.context;
    final typing =
        focus != null &&
        (focus.widget is EditableText ||
            focus.findAncestorStateOfType<EditableTextState>() != null);
    return !typing && onCopy() != null;
  }

  @override
  Object? invoke(_CopyRows intent) {
    onCopy()?.call();
    return null;
  }
}
