import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/leave_service.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_layout.dart';
import '../../design/app_theme.dart';
import '../../widgets/motion.dart';
import 'leave_widgets.dart';
import '../../widgets/parts/messages.dart';

/// Admins: the days a year each type of leave gives everyone, and anyone's
/// own number (left empty: the default).
Future<void> showLeaveAllowancesDialog(BuildContext context) =>
    showAppDialog<void>(
      context: context,
      page: true,
      builder: (_) => const LeaveAllowancesDialog(),
    );

class LeaveAllowancesDialog extends ConsumerStatefulWidget {
  const LeaveAllowancesDialog({super.key});

  @override
  ConsumerState<LeaveAllowancesDialog> createState() =>
      _LeaveAllowancesDialogState();
}

class _LeaveAllowancesDialogState extends ConsumerState<LeaveAllowancesDialog> {
  LeaveAllowances? _saved;
  final _defaults = <LeaveType, TextEditingController>{};

  /// By account id, then type.
  final _people = <int, Map<LeaveType, TextEditingController>>{};
  final _search = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final f in _defaults.values) {
      f.dispose();
    }
    for (final p in _people.values) {
      for (final f in p.values) {
        f.dispose();
      }
    }
    _search.dispose();
    super.dispose();
  }

  void _fill(LeaveAllowances a) {
    _saved = a;
    for (final t in LeaveType.values) {
      (_defaults[t] ??= TextEditingController()).text = '${a.defaults[t]}';
    }
    for (final p in a.people) {
      final fields = _people.putIfAbsent(p.userId, () => {});
      for (final t in LeaveType.values) {
        (fields[t] ??= TextEditingController()).text = p.days[t] == null
            ? ''
            : '${p.days[t]}';
      }
    }
  }

  Future<void> _load() async {
    try {
      final a = await ref.read(leaveServiceProvider).allowances();
      if (!mounted) return;
      setState(() {
        _fill(a);
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeLeaveError(e));
    }
  }

  int? _number(TextEditingController f) {
    final t = f.text.trim();
    return t.isEmpty ? null : int.tryParse(t);
  }

  Future<void> _save() async {
    final saved = _saved;
    if (saved == null) return;
    final defaults = <LeaveType, int>{};
    for (final t in LeaveType.values) {
      final n = _number(_defaults[t]!);
      if (n == null || n > 366) {
        setState(() => _error = 'Give each type a number of days, 0 to 366.');
        return;
      }
      if (n != saved.defaults[t]) defaults[t] = n;
    }
    final people = <int, Map<LeaveType, int?>>{};
    for (final p in saved.people) {
      final fields = _people[p.userId]!;
      for (final t in LeaveType.values) {
        final n = _number(fields[t]!);
        if (n != null && n > 366) {
          setState(() => _error = 'Use whole days from 0 to 366.');
          return;
        }
        if (n != p.days[t]) (people[p.userId] ??= {})[t] = n;
      }
    }
    if (defaults.isEmpty && people.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(leaveServiceProvider)
          .saveAllowances(defaults: defaults, people: people);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeLeaveError(e);
        });
      }
    }
  }

  Widget _field(
    TextEditingController controller, {
    required Key key,
    String? hint,
  }) => SizedBox(
    width: 64,
    child: TextField(
      key: key,
      controller: controller,
      enabled: !_busy,
      // The people's boxes show the default as their hint.
      onChanged: (_) => setState(() {}),
      textAlign: TextAlign.center,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(3),
      ],
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final framed = AppLayout.sidebar(context);
    final size = MediaQuery.sizeOf(context);
    final saved = _saved;
    final query = _search.text.trim().toLowerCase();
    final people = [
      for (final p in saved?.people ?? const <PersonAllowance>[])
        if (query.isEmpty || p.name.toLowerCase().contains(query)) p,
    ];

    // Over the boxes below (inside their 12 px padding and border).
    Widget typeHeads() => Row(
      children: [
        const Expanded(child: SizedBox()),
        for (final t in LeaveType.values) ...[
          const SizedBox(width: 8),
          SizedBox(
            width: 64,
            child: Text(
              t.label,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall?.copyWith(
                color: c.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ],
    );

    final body = saved == null
        ? Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: _error == null
                  ? const AppLoading()
                  : Text(_error!, style: TextStyle(color: c.negativeFg)),
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Working days a year. Everyone gets the default unless they '
                'have their own number; leave a box empty for the default.',
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.only(right: 13),
                child: typeHeads(),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: c.chrome,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.borderSubtle),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Everyone (default)',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    for (final t in LeaveType.values) ...[
                      const SizedBox(width: 8),
                      _field(
                        _defaults[t]!,
                        key: ValueKey('leave-default-${t.code}'),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (saved.people.length > 8) ...[
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Find someone',
                  ),
                ),
                const SizedBox(height: 10),
              ],
              LeaveList(
                children: [
                  for (final p in people)
                    Padding(
                      key: ValueKey('leave-person-${p.userId}'),
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          for (final t in LeaveType.values) ...[
                            const SizedBox(width: 8),
                            _field(
                              _people[p.userId]![t]!,
                              key: ValueKey('leave-own-${p.userId}-${t.code}'),
                              hint: _defaults[t]!.text,
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  key: const ValueKey('leave-allowances-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.negativeFg,
                  ),
                ),
              ],
            ],
          );

    return AppDialog(
      key: const ValueKey('leave-allowances-dialog'),
      insetPadding: framed
          ? const EdgeInsets.all(24)
          : const EdgeInsets.symmetric(horizontal: 0, vertical: 0),
      title: const Text('Leave allowances'),
      content: SizedBox(
        width: framed ? 560 : size.width,
        child: SingleChildScrollView(child: body),
      ),
      actions: [
        DismissButton(
          'Cancel',
          onPressed: _busy ? null : () => Navigator.pop(context),
        ),
        FilledButton(
          key: const ValueKey('leave-allowances-save'),
          onPressed: _busy || saved == null ? null : _save,
          child: _busy
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }
}
