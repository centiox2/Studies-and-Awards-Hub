import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';

import 'package:flutter/material.dart';

import 'report_style.dart';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import 'report_editor.dart';

/// "Wrap up my day": your open tasks with tick boxes (what you were doing
/// is ticked already) and counts if your department records them; submits
/// every ticked one together. Returns what was submitted.
Future<List<SaveOutcome>?> showWrapUp(
  BuildContext context, {
  required ReportsMeta meta,
  required List<ActivityReport> tasks,
}) => showAppDialog<List<SaveOutcome>>(
  page: true,
  context: context,
  builder: (_) => ReportTheme(
    child: _WrapUp(meta: meta, tasks: tasks),
  ),
);

class _WrapUp extends ConsumerStatefulWidget {
  const _WrapUp({required this.meta, required this.tasks});
  final ReportsMeta meta;
  final List<ActivityReport> tasks;

  @override
  ConsumerState<_WrapUp> createState() => _WrapUpState();
}

class _WrapUpState extends ConsumerState<_WrapUp> {
  late final Set<int> _ticked = {
    for (final t in widget.tasks)
      if (t.status == ReportStatus.inProgress &&
          t.review != ReviewState.returned)
        t.id!,
  };
  final Map<int, Map<String, int>> _counts = {};
  bool _busy = false;
  String? _error;
  final List<SaveOutcome> _done = [];

  List<OutputField> _outputsFor(ActivityReport t) =>
      widget.meta
          .department(t.departmentId ?? widget.meta.myDepartmentId)
          ?.outputs ??
      const [];

  Future<void> _submit() async {
    if (_busy || _ticked.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final outbox = ref.read(reportOutboxProvider.notifier);
    for (final t in widget.tasks) {
      if (!_ticked.contains(t.id) || _done.any((o) => o.task.id == t.id)) {
        continue;
      }
      try {
        final counts = _counts[t.id] ?? const {};
        _done.add(
          await outbox.save(
            submit: true,
            t.copyWith(
              status: ReportStatus.done,
              outputs: {
                ...t.outputs,
                ...counts,
                // A 0 typed over a count takes it away.
              }..removeWhere((k, v) => v == 0 && counts.containsKey(k)),
            ),
          ),
        );
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error =
              '“${t.description}”: ${describeReportError(e)}'
              '${_done.isEmpty ? '' : ' The others were sent.'}';
          _ticked.removeAll([for (final o in _done) o.task.id]);
        });
        return;
      }
    }
    if (mounted) Navigator.pop(context, _done);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final today = widget.meta.today;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _submit,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _submit,
      },
      child: AppDialog(
        title: const Text('Wrap up my day'),
        scrollable: true,
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Tick what you finished today '
                '(${taskDay(today, today: today)}). Tasks you were doing '
                'are ticked already. The rest stay on your list.',
                style: muted,
              ),
              const SizedBox(height: 8),
              for (final t in widget.tasks) ...[
                CheckboxListTile(
                  key: ValueKey('wrap-${t.id}'),
                  value: _ticked.contains(t.id),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  onChanged: _busy
                      ? null
                      : (on) => setState(
                          () => on == true
                              ? _ticked.add(t.id!)
                              : _ticked.remove(t.id),
                        ),
                  title: Text(
                    t.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    [
                      t.review == ReviewState.returned
                          ? 'Returned to you'
                          : t.status.label,
                      if (t.urgency == TaskUrgency.high ||
                          t.urgency == TaskUrgency.urgent)
                        t.urgency.label,
                    ].join(' · '),
                    style: muted,
                  ),
                ),
                if (_ticked.contains(t.id) && _outputsFor(t).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 48, bottom: 8),
                    // Each count on its own line: its whole name, then the
                    // number (names like "Applications submitted" don't
                    // fit inside a small box).
                    child: Column(
                      children: [
                        for (final o in _outputsFor(t))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Expanded(child: Text(o.label, style: muted)),
                                const SizedBox(width: 12),
                                SizedBox(
                                  width: 84,
                                  child: TextField(
                                    key: ValueKey('wrap-${t.id}-${o.key}'),
                                    enabled: !_busy,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                      LengthLimitingTextInputFormatter(5),
                                    ],
                                    textAlign: TextAlign.center,
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: '${t.outputs[o.key] ?? 0}',
                                    ),
                                    onChanged: (v) {
                                      final counts = _counts[t.id!] ??= {};
                                      final n = int.tryParse(v);
                                      // Emptied: what the hint says.
                                      if (n == null) {
                                        counts.remove(o.key);
                                      } else {
                                        counts[o.key] = n;
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  key: const ValueKey('wrap-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          DismissButton(
            'Cancel',
            onPressed: _busy
                ? null
                : () => Navigator.pop(context, _done.isEmpty ? null : _done),
          ),
          FilledButton(
            key: const ValueKey('wrap-submit'),
            onPressed: _busy || _ticked.isEmpty ? null : _submit,
            child: _busy
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    _ticked.isEmpty
                        ? 'Send for review'
                        : 'Send ${_ticked.length} for review',
                  ),
          ),
        ],
      ),
    );
  }
}
