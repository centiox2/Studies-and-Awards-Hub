import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../tables/grid_access_dialog.dart';
import '../../widgets/parts/messages.dart';
import '../../l10n/words.dart';

/// Settings › People › Tables staff can use (admins only): every table with
/// who has it. Tick some to give them all to the same people at once, or
/// open one to change just that one.
class TableAccessSection extends ConsumerStatefulWidget {
  const TableAccessSection({super.key});

  @override
  ConsumerState<TableAccessSection> createState() => _TableAccessState();
}

typedef _Row = ({GridTable table, GridAccess access});

class _TableAccessState extends ConsumerState<TableAccessSection> {
  List<_Row>? _tables;
  String? _error;
  final _ticked = <int>{};
  bool _busy = false;

  /// A long list stays short until it is asked for.
  bool _all = false;
  static const _few = 8;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final tables = await ref.read(gridServiceProvider).accessAll();
      if (!mounted) return;
      setState(() {
        _tables = tables;
        // One that is gone can't stay ticked.
        _ticked.retainAll([for (final t in tables) t.table.id]);
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeGridError(e));
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  String _count(int n) => n == 1 ? '1 table' : '$n tables';

  Future<void> _save(Map<GridAccessWho, int> rules, {bool only = false}) async {
    final ids = {..._ticked};
    setState(() => _busy = true);
    try {
      await ref.read(gridServiceProvider).giveAccess(ids, rules, only: only);
      if (!mounted) return;
      setState(_ticked.clear);
      _say(
        only
            ? '${_count(ids.length)}: admins only'
            : 'Access given to ${_count(ids.length)}',
      );
      await _load();
    } catch (e) {
      if (mounted) _say(describeGridError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _give() async {
    final rules = await askGridAccess(
      context,
      _tables!.first.access,
      title: 'Give ${_count(_ticked.length)} to',
    );
    if (rules != null && mounted) await _save(rules);
  }

  Future<void> _close() async {
    final n = _ticked.length;
    final yes = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text('Only admins for ${_count(n)}?'),
        content: Text(
          'Everyone else stops seeing ${n == 1 ? 'it' : 'them'}. Nothing in '
          '${n == 1 ? 'the table' : 'the tables'} is changed, and you can '
          'give access again.',
        ),
        actions: [
          DismissButton(
            'Cancel',
            onPressed: () => Navigator.pop(context, false),
          ),
          FilledButton(
            key: const ValueKey('table-access-close-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Only admins'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await _save(const {}, only: true);
  }

  Future<void> _open(GridTable table) async {
    final saved = await showGridAccess(context, table);
    if (!saved || !mounted) return;
    _say('Access saved');
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
      height: 1.45,
    );
    final tables = _tables;
    final every = tables != null && _ticked.length == tables.length;

    Widget row(_Row t) {
      final id = t.table.id;
      final ticked = _ticked.contains(id);
      final closed = t.access.rules.isEmpty;
      return DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.borderSubtle)),
        ),
        child: Row(
          children: [
            Checkbox(
              key: ValueKey('table-access-tick-$id'),
              value: ticked,
              semanticLabel: t.table.name,
              onChanged: _busy
                  ? null
                  : (_) => setState(
                      () => ticked ? _ticked.remove(id) : _ticked.add(id),
                    ),
            ),
            Expanded(
              child: InkWell(
                key: ValueKey('table-access-open-$id'),
                borderRadius: BorderRadius.circular(Dt.rSm),
                onTap: _busy ? null : () => _open(t.table),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 9, 4, 9),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t.table.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 1),
                            Text(
                              gridAccessSummary(t.access),
                              key: ValueKey('table-access-who-$id'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: closed ? c.textMuted : c.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        closed ? Icons.lock_outline : Icons.chevron_right,
                        size: 18,
                        color: c.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return AppPanel(
      title: 'Tables staff can use',
      icon: Icons.table_chart_outlined,
      trailing: tables == null || tables.isEmpty
          ? null
          : '${tables.where((t) => t.access.rules.isNotEmpty).length} of '
                '${tables.length} open to staff',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'The Tables page shows for anyone who has at least one table. '
              'Tick tables to give them to people, roles, departments or '
              'everyone, or open one to change just that one.',
              style: muted,
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Row(
                children: [
                  Expanded(child: Text(_error!, style: muted)),
                  TextButton(
                    key: const ValueKey('table-access-again'),
                    onPressed: _load,
                    child: const TrText('Try again'),
                  ),
                ],
              )
            else if (tables == null)
              const AppLoading()
            else if (tables.isEmpty)
              Text('No tables yet.', style: muted)
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton(
                    key: const ValueKey('table-access-all'),
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            every
                                ? _ticked.clear()
                                : _ticked.addAll([
                                    for (final t in tables) t.table.id,
                                  ]);
                          }),
                    child: Text(every ? 'Untick all' : 'Tick all'),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('table-access-give'),
                    onPressed: _ticked.isEmpty || _busy ? null : _give,
                    icon: const Icon(Icons.person_add_alt, size: 17),
                    label: Text(
                      _ticked.isEmpty
                          ? 'Give access'
                          : 'Give access to ${_count(_ticked.length)}',
                    ),
                  ),
                  if (_ticked.isNotEmpty)
                    TextButton(
                      key: const ValueKey('table-access-close'),
                      onPressed: _busy ? null : _close,
                      child: const Text('Only admins'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              for (final t in _all ? tables : tables.take(_few)) row(t),
              if (tables.length > _few)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    key: const ValueKey('table-access-more'),
                    onPressed: () => setState(() => _all = !_all),
                    child: Text(
                      _all ? 'Show fewer' : 'Show all ${tables.length}',
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
