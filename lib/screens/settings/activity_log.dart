import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/account_services.dart';
import '../../state/app_state.dart';
import '../../state/cloud_sync.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_select.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/messages.dart';
import '../../l10n/words.dart';

/// The parts of the app the activity log can be narrowed to, as (id,
/// label, tables).
const auditAreas = <(String, String, List<String>)>[
  ('money', 'Payments & receipts', ['revenue_entries', 'payment_receipts']),
  (
    'tracker',
    'Tracker',
    ['weeks', 'staff', 'staff_day_off', 'day_notes', 'client_counts'],
  ),
  ('tasks', 'Tasks', ['activity_reports', 'report_comments']),
  ('applications', 'Applications', ['applications', 'application_imports']),
  ('students', 'Students', ['student_documents']),
  ('todo', 'To-do', ['todo_items', 'todo_team_items']),
  (
    'people',
    'People & roles',
    ['app_users', 'account_roles', 'departments', 'staff_profiles'],
  ),
  (
    'leave',
    'Leave',
    ['leave_requests', 'leave_allowance_defaults', 'leave_allowances'],
  ),
  (
    'settings',
    'Settings',
    ['app_settings', 'ai_summary_config', 'ai_summary_access'],
  ),
];

/// Everyone with an account, for the log's "Who" (admins only).
final auditPeopleProvider = FutureProvider.autoDispose<List<AppUser>>(
  (ref) => ref.read(cloudSyncProvider.notifier).listUsers(),
);

/// Admins: every change to payments, the tracker, tasks, people and
/// settings, newest first, narrowed by area, person, kind, days and words.
Future<void> showActivityLog(BuildContext context) => showAppDialog<void>(
  page: true,
  context: context,
  builder: (_) => const ActivityLogDialog(),
);

class ActivityLogDialog extends ConsumerStatefulWidget {
  const ActivityLogDialog({super.key});

  @override
  ConsumerState<ActivityLogDialog> createState() => _ActivityLogDialogState();
}

class _ActivityLogDialogState extends ConsumerState<ActivityLogDialog> {
  static const _page = 100;

  final _entries = <AuditEntry>[];
  final _search = TextEditingController();
  Timer? _debounce;
  bool _more = false;
  bool _loading = false;
  String? _error;

  /// Bumped on every new search: answers to older ones are dropped.
  int _generation = 0;

  String? _area;
  int? _actorId;
  String? _action;
  DateTimeRange? _days;

  /// Everyone with an account, for "who" (null: not loaded or not allowed).
  List<AppUser>? _people;

  AuditFilter get _filter => AuditFilter(
    tables: auditAreas.where((a) => a.$1 == _area).firstOrNull?.$3,
    actorId: _actorId,
    action: _action,
    from: _days?.start,
    to: _days?.end,
    query: _search.text,
  );

  @override
  void initState() {
    super.initState();
    _reload();
    _loadPeople();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadPeople() async {
    try {
      final people = [...await ref.read(auditPeopleProvider.future)];
      people.sort(
        (a, b) => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()),
      );
      if (mounted) setState(() => _people = people);
    } catch (_) {
      // Without the list, "who" isn't offered; the log still works.
    }
  }

  /// From the top, with the filters as they are now.
  void _reload() {
    _generation++;
    setState(() {
      _entries.clear();
      _more = false;
      _error = null;
      _loading = false;
    });
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    final generation = _generation;
    setState(() => _loading = true);
    try {
      final page = await ref
          .read(auditServiceProvider)
          .search(
            _filter,
            before: _entries.isEmpty ? null : _entries.last.id,
            limit: _page,
          );
      if (!mounted || generation != _generation) return;
      setState(() {
        _entries.addAll(page.entries);
        _more = page.more;
      });
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() => _error = describeAccountError(e));
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _searchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _reload);
    setState(() {}); // the clear button
  }

  Future<void> _pickDays() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: _days,
      helpText: 'Changes made between',
    );
    if (picked == null || !mounted) return;
    _days = picked;
    _reload();
  }

  void _clearFilters() {
    _debounce?.cancel();
    _search.clear();
    _area = null;
    _actorId = null;
    _action = null;
    _days = null;
    _reload();
  }

  static String _dayLabel(DateTime d) {
    final today = DateUtils.dateOnly(DateTime.now());
    final day = DateUtils.dateOnly(d);
    if (day == today) return 'Today';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return DateFormat(day.year == today.year ? 'EEEE d MMMM' : 'EEEE d MMMM y')
        .format(day);
  }

  String _daysLabel() {
    final d = _days;
    if (d == null) return 'Any day';
    final f = DateFormat('d MMM');
    return DateUtils.isSameDay(d.start, d.end)
        ? f.format(d.start)
        : '${f.format(d.start)} – ${f.format(d.end)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final filtered = !_filter.isEmpty;

    final searchField = TextField(
      key: const ValueKey('activity-search'),
      controller: _search,
      onChanged: _searchChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(Icons.search, size: 18),
        hintText: 'Search names, amounts, notes…',
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.close, size: 16),
                onPressed: () {
                  _search.clear();
                  _reload();
                },
              ),
      ),
    );
    Widget select<T>({
      required Key key,
      required T value,
      required String label,
      required List<DropdownMenuItem<T>> items,
      required ValueChanged<T?> onChanged,
    }) => SizedBox(
      width: narrow ? double.infinity : 190,
      child: AppSelect<T>(
        key: key,
        value: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: items,
        onChanged: onChanged,
      ),
    );
    final filters = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        select<String?>(
          key: const ValueKey('activity-area'),
          value: _area,
          label: 'Area',
          items: [
            const DropdownMenuItem(value: null, child: Text('Everything')),
            for (final (id, label, _) in auditAreas)
              DropdownMenuItem(value: id, child: Text(label)),
          ],
          onChanged: (v) {
            _area = v;
            _reload();
          },
        ),
        if (_people != null)
          select<int?>(
            key: const ValueKey('activity-person'),
            value: _actorId,
            label: 'Who',
            items: [
              const DropdownMenuItem(value: null, child: Text('Anyone')),
              for (final p in _people!)
                DropdownMenuItem(
                  value: p.id,
                  child: Text(p.fullName, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) {
              _actorId = v;
              _reload();
            },
          ),
        select<String?>(
          key: const ValueKey('activity-action'),
          value: _action,
          label: 'Change',
          items: const [
            DropdownMenuItem(value: null, child: Text('Any change')),
            DropdownMenuItem(value: 'added', child: Text('Added')),
            DropdownMenuItem(value: 'changed', child: Text('Changed')),
            DropdownMenuItem(value: 'deleted', child: Text('Deleted')),
          ],
          onChanged: (v) {
            _action = v;
            _reload();
          },
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('activity-days'),
              onPressed: _pickDays,
              icon: const Icon(Icons.date_range_outlined, size: 16),
              label: Text(_daysLabel()),
            ),
            if (_days != null)
              IconButton(
                tooltip: 'Any day',
                icon: const Icon(Icons.close, size: 16),
                onPressed: () {
                  _days = null;
                  _reload();
                },
              ),
          ],
        ),
      ],
    );

    final Widget list;
    if (_error != null && _entries.isEmpty) {
      list = _Message(
        icon: Icons.error_outline,
        text: _error!,
        action: TextButton(
          onPressed: _reload,
          child: const TrText('Try again'),
        ),
      );
    } else if (_entries.isEmpty && _loading) {
      list = const AppLoading();
    } else if (_entries.isEmpty) {
      list = _Message(
        icon: Icons.history_toggle_off,
        text: filtered
            ? 'No changes match. Try fewer filters.'
            : 'Nothing yet. Changes to payments, the tracker, tasks, '
                  'students, people and settings appear here.',
        action: filtered
            ? TextButton(
                onPressed: _clearFilters,
                child: const TrText('Clear filters'),
              )
            : null,
      );
    } else {
      // Rows, with a heading at each new day.
      final rows = <Widget>[];
      DateTime? day;
      for (final e in _entries) {
        final d = DateUtils.dateOnly(e.at.toLocal());
        if (d != day) {
          day = d;
          rows.add(
            Padding(
              padding: EdgeInsets.only(top: rows.isEmpty ? 4 : 16, bottom: 6),
              child: Text(_dayLabel(d), style: microLabel(theme)),
            ),
          );
        }
        rows.add(_EntryRow(entry: e, onTap: () => _showEntry(e)));
      }
      list = ListView(
        key: const ValueKey('activity-list'),
        children: [
          ...rows,
          if (_more || _loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Center(
                child: TextButton(
                  key: const ValueKey('activity-more'),
                  onPressed: _loading ? null : _load,
                  child: Text(_loading ? 'Loading…' : 'Load older'),
                ),
              ),
            ),
          if (_error != null)
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: muted?.copyWith(color: c.negativeFg),
            ),
        ],
      );
    }

    return AppDialog(
      key: const ValueKey('activity-log'),
      title: const Text('Activity log'),
      content: SizedBox(
        width: 760,
        height: 600,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            searchField,
            const SizedBox(height: 10),
            filters,
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _entries.isEmpty
                        ? ''
                        : '${_entries.length}${_more ? '+' : ''} '
                              '${_entries.length == 1 ? 'change' : 'changes'}'
                              '${filtered ? ' match' : ''} · tap one for '
                              'the details',
                    key: const ValueKey('activity-count'),
                    style: muted,
                  ),
                ),
                if (filtered)
                  TextButton(
                    key: const ValueKey('activity-clear'),
                    onPressed: _clearFilters,
                    child: const TrText('Clear filters'),
                  ),
              ],
            ),
            Divider(height: 12, color: c.borderSubtle),
            Expanded(child: list),
          ],
        ),
      ),
      actions: [
        DismissButton('Close', onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }

  void _showEntry(AuditEntry e) => showAppDialog<void>(
    page: true,
    context: context,
    builder: (_) => _EntryDialog(entry: e),
  );
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32, color: c.textMuted),
            const SizedBox(height: 10),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
            ),
            if (action != null) ...[const SizedBox(height: 6), action!],
          ],
        ),
      ),
    );
  }
}

PillTone _tone(String action) => switch (action) {
  'added' => PillTone.positive,
  'deleted' => PillTone.negative,
  _ => PillTone.neutral,
};

class _EntryRow extends ConsumerWidget {
  const _EntryRow({required this.entry, required this.onTap});

  final AuditEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final e = entry;
    final currency = ref.watch(currencyProvider);
    final what = e.describe(currency: currency);
    final differences = e.differences(currency: currency);
    return InkWell(
      key: ValueKey('activity-entry-${e.id}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.borderSubtle)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 52,
              child: Text(
                DateFormat('HH:mm').format(e.at.toLocal()),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: c.textMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        e.actor.isEmpty ? 'System' : e.actor,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      StatusPill(
                        '${e.action} ${e.thing.toLowerCase()}',
                        tone: _tone(e.action),
                      ),
                    ],
                  ),
                  if (what.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        what,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                  for (final d in differences.take(3))
                    Text(
                      d,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  if (differences.length > 3)
                    Text(
                      '+ ${differences.length - 3} more',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: c.textMuted),
          ],
        ),
      ),
    );
  }
}

/// One change in full: every field before and after.
class _EntryDialog extends ConsumerWidget {
  const _EntryDialog({required this.entry});

  final AuditEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final e = entry;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final currency = ref.watch(currencyProvider);
    final what = e.describe(currency: currency);
    // A change: what changed. Added or deleted: everything it held.
    final keys = e.action == 'changed'
        ? e.changed
        : [
            for (final k in e.row.keys)
              if (e.row[k] != null && '${e.row[k]}'.trim().isNotEmpty) k,
          ];
    final before = e.action != 'added';
    final after = e.action != 'deleted';
    Widget cell(String text, {Key? key, TextStyle? style, Color? background}) =>
        Container(
          key: key,
          color: background,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: SelectableText(text, style: style),
        );
    return AppDialog(
      key: const ValueKey('activity-entry'),
      title: Text('${e.thing} ${e.action}'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${e.actor.isEmpty ? 'System' : e.actor} · '
                '${DateFormat('EEEE d MMMM y, HH:mm').format(e.at.toLocal())}',
                style: theme.textTheme.bodyMedium,
              ),
              if (what.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(what, style: muted),
              ],
              if (e.recordId != null) ...[
                const SizedBox(height: 2),
                Text('Record ${e.recordId}', style: muted),
              ],
              const SizedBox(height: 14),
              if (keys.isEmpty)
                Text('No details were kept for this change.', style: muted)
              else
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: c.borderSubtle),
                    borderRadius: BorderRadius.circular(Dt.rSm),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Table(
                    columnWidths: {
                      0: const FlexColumnWidth(1),
                      1: const FlexColumnWidth(1.6),
                      if (before && after) 2: const FlexColumnWidth(1.6),
                    },
                    border: TableBorder(
                      horizontalInside: BorderSide(color: c.borderSubtle),
                    ),
                    children: [
                      TableRow(
                        decoration: BoxDecoration(color: c.neutralBg),
                        children: [
                          cell('Field', style: microLabel(theme)),
                          if (before) cell('Before', style: microLabel(theme)),
                          if (after) cell('After', style: microLabel(theme)),
                        ],
                      ),
                      for (final k in keys)
                        TableRow(
                          children: [
                            cell(
                              AuditEntry.fieldLabel(k),
                              key: ValueKey('activity-field-$k'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (before)
                              cell(
                                AuditEntry.showValue(
                                  k,
                                  e.oldRow?[k],
                                  currency: currency,
                                ),
                                style: theme.textTheme.bodySmall,
                                background: e.action == 'changed'
                                    ? c.negativeFg.withValues(alpha: 0.07)
                                    : null,
                              ),
                            if (after)
                              cell(
                                AuditEntry.showValue(
                                  k,
                                  e.newRow?[k],
                                  currency: currency,
                                ),
                                style: theme.textTheme.bodySmall,
                                background: e.action == 'changed'
                                    ? c.positiveFg.withValues(alpha: 0.07)
                                    : null,
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const TrText('Done'),
        ),
      ],
    );
  }
}
