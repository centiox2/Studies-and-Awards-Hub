import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/search_text.dart';
import '../../services/students_service.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';

/// Student tracker: the students in Airtable's STUDENT TRACKER, with "My
/// students" for whoever looks after them.
class StudentsScreen extends ConsumerStatefulWidget {
  const StudentsScreen({super.key});

  @override
  ConsumerState<StudentsScreen> createState() => _StudentsScreenState();
}

enum _Scope { mine, all }

class _StudentsScreenState extends ConsumerState<StudentsScreen> {
  StudentsData? _data;
  String? _error;
  bool _loading = true;

  _Scope? _scope;
  final _search = TextEditingController();
  String? _status;
  String? _department;
  String? _contact;

  /// Students marked "NO FURTHER TRACKING NEEDED" show only when asked.
  bool _finished = false;

  /// Long lists grow a page at a time.
  int _shown = 60;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await ref.read(studentsProvider).list();
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
        _loading = false;
        _scope ??= data.students.any((s) => s.contactId == data.me)
            ? _Scope.mine
            : _Scope.all;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = describeStudentsError(e);
        _loading = false;
      });
    }
  }

  void _clearFilters() => setState(() {
    _search.clear();
    _status = null;
    _department = null;
    _contact = null;
    _finished = false;
    _shown = 60;
  });

  bool get _filtered =>
      _search.text.trim().isNotEmpty ||
      _status != null ||
      _department != null ||
      _contact != null ||
      _finished;

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    if (data == null) {
      return Center(
        child: _loading
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _error ?? 'Couldn’t load the students.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      key: const ValueKey('students-retry'),
                      onPressed: _load,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
      );
    }

    final mine = [
      for (final s in data.students)
        if (data.me != null && s.contactId == data.me) s,
    ];
    final scope = _scope ?? _Scope.all;
    final base = scope == _Scope.mine ? mine : data.students;
    final q = TextSearch(_search.text);
    bool keep(Student s, {bool status = true}) =>
        (_finished ? s.finished : !s.finished) &&
        (!status || _status == null || s.status == _status) &&
        (_department == null || s.department == _department) &&
        (_contact == null || s.contactName.toLowerCase() == _contact) &&
        (q.isEmpty ||
            q.matchesAny([
              s.name,
              s.status,
              s.department,
              s.contactName,
              if (s.full) s.notes,
            ]));
    final list = [
      for (final s in base)
        if (keep(s)) s,
    ];
    // The status counts ignore the status filter, so they stay tappable.
    final byStatus = <String, int>{};
    for (final s in base) {
      if (keep(s, status: false) && s.status.isNotEmpty) {
        byStatus[s.status] = (byStatus[s.status] ?? 0) + 1;
      }
    }
    final statuses = byStatus.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final departments = {
      for (final s in base)
        if (s.department.isNotEmpty) s.department,
    }.toList()..sort();
    final contacts = <String, String>{
      for (final s in data.students)
        if (!s.unassigned && !s.finished)
          s.contactName.toLowerCase(): s.contactName,
    };
    final contactKeys = contacts.keys.toList()..sort();
    final finishedCount = base.where((s) => s.finished).length;

    final width = MediaQuery.sizeOf(context).width;
    final pad = clarityHPad(context);
    Widget dropdown(
      String key,
      String label,
      String? value,
      List<(String, String)> options,
      ValueChanged<String?> onChanged,
    ) => SizedBox(
      width: width < 600 ? (width - pad * 2 - 8) / 2 : 200,
      child: DropdownButtonFormField<String?>(
        key: ValueKey(key),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: [
          DropdownMenuItem<String?>(value: null, child: Text('All')),
          for (final (v, l) in options)
            DropdownMenuItem<String?>(
              value: v,
              child: Text(l, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => setState(() {
          onChanged(v);
          _shown = 60;
        }),
      ),
    );

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const ValueKey('students-list'),
        padding: EdgeInsets.fromLTRB(pad, 4, pad, 28),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<_Scope>(
                key: const ValueKey('students-scope'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: _Scope.mine,
                    label: Text(
                      'My students (${mine.where((s) => !s.finished).length})',
                    ),
                  ),
                  ButtonSegment(
                    value: _Scope.all,
                    label: Text(
                      'All (${data.students.where((s) => !s.finished).length})',
                    ),
                  ),
                ],
                selected: {scope},
                onSelectionChanged: (v) => setState(() {
                  _scope = v.first;
                  _shown = 60;
                }),
              ),
              if (data.manages)
                OutlinedButton.icon(
                  key: const ValueKey('students-manage'),
                  onPressed: () => _manage(data),
                  icon: const Icon(Icons.visibility_outlined, size: 16),
                  label: const Text('Who sees what'),
                ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: _loading ? null : _load,
                icon: _loading
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: TextField(
                key: const ValueKey('students-search'),
                controller: _search,
                onChanged: (_) => setState(() => _shown = 60),
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 18),
                  hintText: 'Search name, status, department or contact',
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear',
                          icon: const Icon(Icons.close, size: 16),
                          onPressed: () => setState(_search.clear),
                        ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              dropdown('students-department', 'Department', _department, [
                for (final d in departments) (d, d),
              ], (v) => _department = v),
              if (scope == _Scope.all)
                dropdown('students-contact', 'Contact person', _contact, [
                  for (final k in contactKeys) (k, contacts[k]!),
                ], (v) => _contact = v),
              FilterChip(
                key: const ValueKey('students-finished'),
                label: Text('Finished ($finishedCount)'),
                tooltip: 'Students marked “No further tracking needed”',
                selected: _finished,
                onSelected: (v) => setState(() {
                  _finished = v;
                  _status = null;
                  _shown = 60;
                }),
              ),
              if (_filtered)
                TextButton(
                  key: const ValueKey('students-clear'),
                  onPressed: _clearFilters,
                  child: const Text('Clear filters'),
                ),
            ],
          ),
          if (statuses.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in statuses)
                  ChoiceChip(
                    key: ValueKey('students-status-${e.key}'),
                    label: Text('${e.key} ${e.value}'),
                    selected: _status == e.key,
                    showCheckmark: false,
                    onSelected: (v) => setState(() {
                      _status = v ? e.key : null;
                      _shown = 60;
                    }),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                key: const ValueKey('students-empty'),
                scope == _Scope.mine && mine.isEmpty
                    ? 'No students have you as their contact person in '
                          'Airtable yet. All shows everyone.'
                    : 'No students match.',
                textAlign: TextAlign.center,
                style: muted,
              ),
            )
          else
            AppPanel(
              title:
                  '${list.length} student${list.length == 1 ? '' : 's'}'
                  '${_finished ? ' finished' : ''}',
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  children: [
                    for (final (i, s) in list.take(_shown).indexed) ...[
                      if (i > 0) Divider(height: 1, color: c.borderSubtle),
                      _StudentRow(
                        student: s,
                        columns: data.columns,
                        showContact: scope == _Scope.all,
                        onTap: () => _open(s, data),
                      ),
                    ],
                    if (list.length > _shown)
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: TextButton(
                          key: const ValueKey('students-more'),
                          onPressed: () => setState(() => _shown += 60),
                          child: Text('Show ${list.length - _shown} more'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            [
              'From Airtable’s STUDENT TRACKER, read 3 times a weekday',
              if (data.lastOkAt case final t?)
                'last ${DateFormat('d MMM, HH:mm').format(t)}',
              if (data.manages && data.callsThisMonth != null)
                '${data.callsThisMonth} of 1000 Airtable calls used this month',
            ].join(' · '),
            key: const ValueKey('students-footer'),
            style: muted,
          ),
          if (data.manages && data.lastError != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Last read failed: ${describeStudentsError(data.lastError!)}',
                style: muted?.copyWith(color: c.negativeFg),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _open(Student s, StudentsData data) => showAppDialog<void>(
    context: context,
    builder: (_) => _StudentDialog(student: s, data: data),
  );

  Future<void> _manage(StudentsData data) async {
    final saved = await showAppDialog<bool>(
      context: context,
      builder: (_) => _ManageDialog(data: data),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Student tracker access saved')),
      );
      await _load();
    }
  }
}

/// The furthest milestone reached: the last date column with a date.
(String, DateTime)? _latestStep(Student s, List<StudentColumn> columns) {
  (String, DateTime)? last;
  for (final col in columns) {
    if (!col.isDate) continue;
    final d = s.date(col.name);
    if (d != null) last = (col.name, d);
  }
  return last;
}

PillTone _toneFor(String status) {
  final s = status.toLowerCase();
  if (s.contains('granted') || s.contains('enrolled')) return PillTone.positive;
  if (s.contains('denied') ||
      s.contains('withdr') ||
      s.contains('drop') ||
      s.contains('unreachable')) {
    return PillTone.negative;
  }
  if (s.contains('hold') || s.contains('refund') || s.contains('undecided')) {
    return PillTone.warning;
  }
  if (s.contains('ongoing') || s.contains('awaiting')) return PillTone.accent;
  return PillTone.neutral;
}

class _StudentRow extends StatelessWidget {
  const _StudentRow({
    required this.student,
    required this.columns,
    required this.showContact,
    required this.onTap,
  });

  final Student student;
  final List<StudentColumn> columns;
  final bool showContact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final s = student;
    final step = s.full ? _latestStep(s, columns) : null;
    final details = [
      if (s.department.isNotEmpty) s.department,
      if (showContact && !s.unassigned)
        s.visa ? '${s.contactName} (visa)' : s.contactName,
      if (showContact && s.unassigned) 'No contact person',
      if (step != null) '${step.$1} ${DateFormat('d MMM y').format(step.$2)}',
    ].join(' · ');
    return InkWell(
      key: ValueKey('student-${s.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.name,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (details.isNotEmpty)
                    Text(
                      details,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            if (s.status.isNotEmpty) ...[
              const SizedBox(width: 8),
              StatusPill(s.status, tone: _toneFor(s.status)),
            ],
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 18, color: c.textMuted),
          ],
        ),
      ),
    );
  }
}

/// Everything about one student that the person may see.
class _StudentDialog extends StatelessWidget {
  const _StudentDialog({required this.student, required this.data});
  final Student student;
  final StudentsData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final s = student;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final visible = [
      for (final col in data.columns)
        if (!Student.basic.contains(col.name) &&
            (s.full || data.shared.contains(col.name)))
          col,
    ];
    final checks = [
      for (final col in visible)
        if (col.isCheck) col,
    ];
    final dates = [
      for (final col in visible)
        if (col.isDate) col,
    ];
    final others = [
      for (final col in visible)
        if (!col.isCheck && !col.isDate && !col.isNotes) col,
    ];
    final notes = [
      for (final col in visible)
        if (col.isNotes && s.text(col.name).isNotEmpty) col,
    ];
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Text(text.toUpperCase(), style: microLabel(theme)),
    );
    return AlertDialog(
      title: Text(s.name),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            key: const ValueKey('student-details'),
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (s.status.isNotEmpty)
                    StatusPill(s.status, tone: _toneFor(s.status)),
                  if (s.department.isNotEmpty)
                    StatusPill(s.department, tone: PillTone.neutral),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                s.unassigned
                    ? 'No contact person yet.'
                    : s.finished
                    ? 'No further tracking needed.'
                    : 'Contact person: ${s.contactName}'
                          '${s.visa ? ' (visa stage)' : ''}',
                style: theme.textTheme.bodyMedium,
              ),
              if (!s.full) ...[
                const SizedBox(height: 10),
                Text(
                  key: const ValueKey('student-limited'),
                  'Full details are for their contact person, managers and '
                  'anyone an admin or manager allows.',
                  style: muted,
                ),
              ],
              if (dates.isNotEmpty) ...[
                heading('Progress'),
                for (final col in dates)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Icon(
                          s.date(col.name) == null
                              ? Icons.radio_button_unchecked
                              : Icons.check_circle,
                          size: 16,
                          color: s.date(col.name) == null
                              ? c.textMuted
                              : c.positiveFg,
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: Text(col.name)),
                        Text(
                          s.date(col.name) == null
                              ? '—'
                              : DateFormat('d MMM y').format(s.date(col.name)!),
                          style: s.date(col.name) == null ? muted : null,
                        ),
                      ],
                    ),
                  ),
              ],
              if (checks.isNotEmpty) ...[
                heading('Checklist'),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final col in checks)
                      Chip(
                        key: ValueKey('check-${col.name}'),
                        avatar: Icon(
                          s.checked(col.name) ? Icons.check : Icons.close,
                          size: 16,
                          color: s.checked(col.name)
                              ? c.positiveFg
                              : c.textMuted,
                        ),
                        label: Text(col.name),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
              if (others.any((col) => s.text(col.name).isNotEmpty)) ...[
                heading('Other'),
                for (final col in others)
                  if (s.text(col.name).isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 170,
                            child: Text(col.name, style: muted),
                          ),
                          Expanded(child: Text(s.text(col.name))),
                        ],
                      ),
                    ),
              ],
              for (final col in notes) ...[
                heading(col.name),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(Dt.rMd),
                  ),
                  child: SelectableText(
                    s.text(col.name),
                    key: ValueKey('student-notes-${col.name}'),
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// The admin and managers: which columns everyone sees, who sees every
/// student, and which account each contact name means.
class _ManageDialog extends ConsumerStatefulWidget {
  const _ManageDialog({required this.data});
  final StudentsData data;

  @override
  ConsumerState<_ManageDialog> createState() => _ManageDialogState();
}

class _ManageDialogState extends ConsumerState<_ManageDialog> {
  late final Set<String> _shared = {...widget.data.shared};
  late final Map<int, bool> _seesAll = {
    for (final p in widget.data.people) p.id: p.seesAll,
  };

  /// Contact name -> user id, null (nobody) or "auto"; only those changed.
  final Map<String, Object?> _contacts = {};
  bool _busy = false;
  String? _error;
  String? _syncNote;

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final changedPeople = {
        for (final p in widget.data.people)
          if (_seesAll[p.id] != p.seesAll) p.id: _seesAll[p.id]!,
      };
      await ref
          .read(studentsProvider)
          .saveSettings(
            shared: _shared,
            seesAll: changedPeople,
            contacts: _contacts,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeStudentsError(e);
        });
      }
    }
  }

  Future<void> _sync() async {
    setState(() {
      _busy = true;
      _syncNote = null;
    });
    String note;
    try {
      note = await ref.read(studentsProvider).syncNow();
    } catch (e) {
      note = describeStudentsError(e);
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _syncNote = note;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final data = widget.data;
    Widget heading(String title, String help) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 2),
          Text(help, style: muted),
        ],
      ),
    );
    final optional = [
      for (final col in data.columns)
        if (!Student.basic.contains(col.name)) col,
    ];
    final contacts = [
      for (final ct in data.contacts)
        if (!ct.name.toUpperCase().startsWith('NO FURTHER TRACKING') &&
            ct.name.toLowerCase() != 'unassigned')
          ct,
    ];
    return AlertDialog(
      title: const Text('Who sees what'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Everyone sees each student’s name, status, department and '
                'contact person. Their contact person sees everything about '
                'them, and so do admins, directors and managers.',
                style: muted,
              ),
              heading(
                'Columns everyone sees',
                'Ticked columns show for every student, to everyone.',
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final col in optional)
                    FilterChip(
                      key: ValueKey('share-${col.name}'),
                      label: Text(col.name),
                      selected: _shared.contains(col.name),
                      onSelected: _busy
                          ? null
                          : (v) => setState(
                              () => v
                                  ? _shared.add(col.name)
                                  : _shared.remove(col.name),
                            ),
                    ),
                ],
              ),
              heading(
                'People who see every student',
                'Everything about every student, like a manager.',
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in data.people)
                    FilterChip(
                      key: ValueKey('sees-all-${p.id}'),
                      label: Text(p.always ? '${p.name} · always' : p.name),
                      selected: p.always || (_seesAll[p.id] ?? false),
                      onSelected: _busy || p.always
                          ? null
                          : (v) => setState(() => _seesAll[p.id] = v),
                    ),
                ],
              ),
              if (contacts.isNotEmpty) ...[
                heading(
                  'Contact names',
                  'The contact person in Airtable and whose account it is. '
                      'Names are matched by first name; change any that are '
                      'wrong.',
                ),
                for (final ct in contacts)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${ct.name} (${ct.students})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 220,
                          child: DropdownButtonFormField<Object?>(
                            key: ValueKey('contact-${ct.name}'),
                            initialValue: _contacts.containsKey(ct.name)
                                ? _contacts[ct.name]
                                : ct.byHand
                                ? ct.userId
                                : 'auto',
                            isExpanded: true,
                            decoration: const InputDecoration(isDense: true),
                            items: [
                              DropdownMenuItem<Object?>(
                                value: 'auto',
                                child: Text(
                                  ct.byHand
                                      ? 'Match by name'
                                      : 'By name: ${data.people.where((p) => p.id == ct.userId).firstOrNull?.name ?? 'nobody'}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const DropdownMenuItem<Object?>(
                                value: null,
                                child: Text('Nobody'),
                              ),
                              for (final p in data.people)
                                DropdownMenuItem<Object?>(
                                  value: p.id,
                                  child: Text(
                                    p.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: _busy
                                ? null
                                : (v) => setState(() => _contacts[ct.name] = v),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              heading(
                'Reading from Airtable',
                'Read at 9 am, 1 pm and 5 pm on weekdays, and in full every '
                    'Monday night. It stops at 650 of the month’s 1000 '
                    'Airtable calls so Applications keeps the rest.',
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('students-sync'),
                    onPressed: _busy ? null : _sync,
                    icon: const Icon(Icons.sync, size: 16),
                    label: const Text('Check for changes now'),
                  ),
                  if (_syncNote != null)
                    Text(
                      _syncNote!,
                      key: const ValueKey('students-sync-note'),
                      style: muted,
                    ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.negativeFg,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('students-manage-save'),
          onPressed: _busy ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
