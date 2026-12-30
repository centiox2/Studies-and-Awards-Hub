import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../design/app_theme.dart';
import '../../../models/daily_report.dart';
import '../../../services/daily_reports_service.dart';
import '../../../widgets/app_dialog.dart';
import '../../../widgets/motion.dart';
import '../report_style.dart';
import '../../../widgets/parts/messages.dart';

/// The most tasks a message is sent on to at once.
const maxForward = 5;

/// Asks which tasks to send a message on to. Null: cancelled.
Future<List<ActivityReport>?> pickForwardTasks(
  BuildContext context, {
  required int except,
}) => showAppDialog<List<ActivityReport>>(
  page: true,
  context: context,
  builder: (_) => ReportTheme(child: _ForwardDialog(except: except)),
);

class _ForwardDialog extends ConsumerStatefulWidget {
  const _ForwardDialog({required this.except});

  /// The task the message is in.
  final int except;

  @override
  ConsumerState<_ForwardDialog> createState() => _ForwardDialogState();
}

class _ForwardDialogState extends ConsumerState<_ForwardDialog> {
  final _query = TextEditingController();
  final _chosen = <int, ActivityReport>{};
  List<ActivityReport>? _found;
  String? _error;
  Timer? _typing;

  /// Answers to older searches are dropped.
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final asked = ++_asked;
    final words = _query.text.trim();
    try {
      final found = await ref
          .read(dailyReportsProvider)
          .list(
            ReportFilter(
              search: words,
              // Finished ones only when they're looked for.
              openOnly: words.isEmpty,
              limit: 40,
            ),
          );
      if (!mounted || asked != _asked) return;
      setState(() {
        _error = null;
        _found = [
          for (final t in found)
            if (t.isSaved && t.id != widget.except) t,
        ];
      });
    } catch (e) {
      if (mounted && asked == _asked) {
        setState(() => _error = describeReportError(e));
      }
    }
  }

  void _typed(String _) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 300), _search);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final found = _found;
    final n = _chosen.length;
    Widget note(String text) => Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
        ),
      ),
    );
    return AppDialog(
      key: const ValueKey('forward-dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      title: const Text('Forward to'),
      content: SizedBox(
        width: 440,
        height: (MediaQuery.sizeOf(context).height - 320).clamp(200.0, 400.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('forward-search'),
              controller: _query,
              onChanged: _typed,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'Search tasks',
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _error != null
                  ? note(_error!)
                  : found == null
                  ? const AppLoading()
                  : found.isEmpty
                  ? note('No tasks found.')
                  : ListView.builder(
                      itemCount: found.length,
                      itemBuilder: (context, i) {
                        final t = found[i];
                        final on = _chosen.containsKey(t.id);
                        return ListTileTheme.merge(
                          horizontalTitleGap: 6,
                          child: CheckboxListTile(
                            key: ValueKey('forward-${t.id}'),
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                            ),
                            controlAffinity: ListTileControlAffinity.leading,
                            value: on,
                            onChanged: !on && n >= maxForward
                                ? null
                                : (_) => setState(
                                    () => on
                                        ? _chosen.remove(t.id)
                                        : _chosen[t.id!] = t,
                                  ),
                            title: Text(
                              t.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              [
                                t.ref,
                                if (t.userName.isNotEmpty) t.userName,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (n >= maxForward)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'That’s the most at once.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.of(context).pop()),
        FilledButton(
          key: const ValueKey('forward-send'),
          onPressed: n == 0
              ? null
              : () => Navigator.of(context).pop([..._chosen.values]),
          child: Text(n < 2 ? 'Forward' : 'Forward to $n'),
        ),
      ],
    );
  }
}
