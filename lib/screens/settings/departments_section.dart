import '../../widgets/motion.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/search_text.dart';
import '../../state/app_state.dart';
import '../../state/cloud_sync.dart';
import '../../widgets/panels.dart';
import '../../services/spell_check.dart';

/// Bumped when departments or who is in them change here or in Users, so
/// the other section shows it too.
final orgChangedProvider = NotifierProvider<OrgChangedNotifier, int>(
  OrgChangedNotifier.new,
);

class OrgChangedNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Settings › Departments (admins only): your departments, who is in each
/// (and who heads it), and the numbers each one counts. People are put in
/// a department from the department itself; anyone not in one is listed
/// at the end, one tap from a department.
class DepartmentsSection extends ConsumerStatefulWidget {
  const DepartmentsSection({super.key});

  @override
  ConsumerState<DepartmentsSection> createState() => _DepartmentsSectionState();
}

class _DepartmentsSectionState extends ConsumerState<DepartmentsSection> {
  List<Department>? _departments;
  List<AppUser> _people = const [];

  /// Switched-off accounts: hidden here, but kept in their department
  /// (and as its head) whenever its members are saved.
  List<AppUser> _off = const [];
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      // Future.sync: a call that throws straight away still lands in the
      // catch below instead of leaving the other one's error unheard.
      final r = await Future.wait<Object>([
        Future.sync(() => ref.read(dailyReportsProvider).meta()),
        Future.sync(() => ref.read(cloudSyncProvider.notifier).listUsers()),
      ]);
      if (!mounted) return;
      setState(() {
        _departments = [...(r[0] as ReportsMeta).departments]
          ..sort((a, b) => a.position.compareTo(b.position));
        final users = r[1] as List<AppUser>;
        _people = [
          for (final u in users)
            if (u.active) u,
        ]..sort((a, b) => a.fullName.compareTo(b.fullName));
        _off = [
          for (final u in users)
            if (!u.active) u,
        ];
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeReportError(e));
    }
  }

  /// Runs [change], then reloads and tells Users.
  Future<bool> _run(Future<void> Function() change, String done) async {
    setState(() => _busy = true);
    try {
      await change();
      if (!mounted) return true;
      _snack(done);
      ref.read(orgChangedProvider.notifier).bump();
      await _load();
      return true;
    } catch (e) {
      if (mounted) _snack(describeReportError(e));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  List<AppUser> _in(Department d) =>
      [
        for (final u in _people)
          if (u.departmentId == d.id) u,
      ]..sort((a, b) {
        // The head first.
        final h =
            (b.reportAccess == ReportAccess.head ? 1 : 0) -
            (a.reportAccess == ReportAccess.head ? 1 : 0);
        return h != 0 ? h : a.fullName.compareTo(b.fullName);
      });

  /// [d]'s switched-off members, as saved alongside the shown ones.
  List<({int userId, bool head})> _offIn(Department d) => [
    for (final u in _off)
      if (u.departmentId == d.id)
        (userId: u.id, head: u.reportAccess == ReportAccess.head),
  ];

  Future<void> _edit([Department? department]) async {
    final saved = await showAppDialog<Department>(
      page: true,
      context: context,
      builder: (_) => _DepartmentDialog(department: department),
    );
    if (saved == null || !mounted) return;
    _snack('${saved.name} saved');
    ref.read(orgChangedProvider.notifier).bump();
    await _load();
    // A new department: straight on to who is in it.
    if (department == null && mounted) {
      final fresh = _departments?.where((d) => d.id == saved.id).firstOrNull;
      if (fresh != null) await _members(fresh);
    }
  }

  Future<void> _members(Department d) async {
    final picked = await showAppDialog<List<({int userId, bool head})>>(
      page: true,
      context: context,
      builder: (_) => _MembersDialog(
        department: d,
        people: _people,
        departments: _departments ?? const [],
      ),
    );
    if (picked == null || !mounted) return;
    // A head picked here replaces a switched-off one.
    final newHead = picked.any((m) => m.head);
    await _run(
      () => ref.read(dailyReportsProvider).setDepartmentMembers(d.id, [
        ...picked,
        for (final m in _offIn(d)) (userId: m.userId, head: m.head && !newHead),
      ]),
      '${d.name}: ${picked.length} '
      '${picked.length == 1 ? 'person' : 'people'}',
    );
  }

  /// One person into [d], keeping everyone already there.
  Future<void> _moveInto(AppUser u, Department d) => _run(
    () => ref.read(dailyReportsProvider).setDepartmentMembers(d.id, [
      for (final m in _in(d))
        (userId: m.id, head: m.reportAccess == ReportAccess.head),
      ..._offIn(d),
      (userId: u.id, head: false),
    ]),
    '${u.fullName} is now in ${d.name}',
  );

  Future<void> _move(Department d, int by) async {
    final list = [...?_departments];
    final i = list.indexOf(d);
    final j = i + by;
    if (i < 0 || j < 0 || j >= list.length) return;
    list
      ..removeAt(i)
      ..insert(j, d);
    final before = _departments;
    setState(() => _departments = list);
    final saved = await _run(
      () => ref.read(dailyReportsProvider).orderDepartments([
        for (final x in list) x.id,
      ]),
      'Order saved',
    );
    // Not saved: back to the order that's online.
    if (!saved && mounted) setState(() => _departments = before);
  }

  Future<void> _setActive(Department d, bool active) => _run(
    () => ref
        .read(dailyReportsProvider)
        .saveDepartment(
          id: d.id,
          name: d.name,
          outputs: d.outputs,
          active: active,
        ),
    active ? '${d.name} switched on' : '${d.name} switched off',
  );

  Future<void> _delete(Department d) async {
    final people = _in(d).length;
    final yes = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${d.name}?'),
        content: Text(
          people == 0
              ? 'It goes for good. Only a department nothing has been '
                    'recorded under can be deleted.'
              : 'It goes for good, and the $people '
                    '${people == 1 ? 'person' : 'people'} in it are left '
                    'without a department. Only a department nothing has '
                    'been recorded under can be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('department-delete-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(dailyReportsProvider).deleteDepartment(d.id);
      if (!mounted) return;
      _snack('${d.name} deleted');
      ref.read(orgChangedProvider.notifier).bump();
      await _load();
    } on Object catch (e) {
      if (!mounted) return;
      // Has history: offer to switch it off instead.
      if ('$e'.contains('department_in_use') && d.active) {
        final off = await showAppDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Switch it off instead?'),
            content: Text(describeReportError(e)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('department-switch-off'),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Switch off'),
              ),
            ],
          ),
        );
        if (off == true && mounted) await _setActive(d, false);
      } else {
        _snack(describeReportError(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(orgChangedProvider, (_, _) {
      if (!_busy) _load();
    });
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
      height: 1.45,
    );
    final departments = _departments;
    final unplaced = [
      for (final u in _people)
        if (u.departmentId == null ||
            !(departments ?? const <Department>[]).any(
              (d) => d.id == u.departmentId,
            ))
          u,
    ];
    return AppPanel(
      title: 'Departments',
      icon: Icons.apartment_outlined,
      trailing: departments == null
          ? null
          : '${departments.length} · ${_people.length - unplaced.length} of '
                '${_people.length} people placed',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Your departments, who is in each, and the numbers each one '
              'counts. A department head sees, assigns and reviews their '
              'department’s daily reports.',
              style: muted,
            ),
            const SizedBox(height: 14),
            if (departments == null)
              _error == null
                  ? const Center(child: CircularProgressIndicator())
                  : Text(_error!, style: muted)
            else ...[
              if (departments.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'No departments yet. Add your first one.',
                    style: muted,
                  ),
                ),
              for (final (i, d) in departments.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _DepartmentCard(
                    department: d,
                    people: _in(d),
                    busy: _busy,
                    onPeople: () => _members(d),
                    onEdit: () => _edit(d),
                    onUp: i == 0 ? null : () => _move(d, -1),
                    onDown: i == departments.length - 1
                        ? null
                        : () => _move(d, 1),
                    onActive: (on) => _setActive(d, on),
                    onDelete: () => _delete(d),
                  ),
                ),
              if (unplaced.isNotEmpty && departments.isNotEmpty)
                _Unplaced(
                  people: unplaced,
                  departments: [
                    for (final d in departments)
                      if (d.active) d,
                  ],
                  busy: _busy,
                  onMove: _moveInto,
                ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('add-department'),
                onPressed: departments == null || _busy ? null : () => _edit(),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add department'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One department: its name, who heads it, the people in it, what it
/// counts, and a menu for the rest.
class _DepartmentCard extends StatelessWidget {
  const _DepartmentCard({
    required this.department,
    required this.people,
    required this.busy,
    required this.onPeople,
    required this.onEdit,
    required this.onActive,
    required this.onDelete,
    this.onUp,
    this.onDown,
  });

  final Department department;
  final List<AppUser> people;
  final bool busy;
  final VoidCallback onPeople;
  final VoidCallback onEdit;
  final ValueChanged<bool> onActive;
  final VoidCallback onDelete;
  final VoidCallback? onUp;
  final VoidCallback? onDown;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final d = department;
    final head = people
        .where((u) => u.reportAccess == ReportAccess.head)
        .firstOrNull;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    return Opacity(
      opacity: d.active ? 1 : 0.6,
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: c.border),
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('department-${d.id}'),
          onTap: busy ? null : onPeople,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: d.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            TextSpan(
                              text:
                                  '  ${people.length} '
                                  '${people.length == 1 ? 'person' : 'people'}'
                                  '${d.active ? '' : ' · switched off'}',
                              style: muted,
                            ),
                          ],
                        ),
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    TextButton(
                      key: ValueKey('department-people-${d.id}'),
                      onPressed: busy ? null : onPeople,
                      child: const Text('People'),
                    ),
                    MenuAnchor(
                      menuChildren: [
                        MenuItemButton(
                          key: ValueKey('department-edit-${d.id}'),
                          leadingIcon: const Icon(
                            Icons.edit_outlined,
                            size: 18,
                          ),
                          onPressed: onEdit,
                          child: const Text('Rename and counts…'),
                        ),
                        MenuItemButton(
                          leadingIcon: const Icon(Icons.arrow_upward, size: 18),
                          onPressed: onUp,
                          child: const Text('Move up'),
                        ),
                        MenuItemButton(
                          leadingIcon: const Icon(
                            Icons.arrow_downward,
                            size: 18,
                          ),
                          onPressed: onDown,
                          child: const Text('Move down'),
                        ),
                        MenuItemButton(
                          key: ValueKey('department-active-${d.id}'),
                          leadingIcon: Icon(
                            d.active
                                ? Icons.toggle_off_outlined
                                : Icons.toggle_on_outlined,
                            size: 18,
                          ),
                          onPressed: () => onActive(!d.active),
                          child: Text(d.active ? 'Switch off' : 'Switch on'),
                        ),
                        const Divider(height: 8),
                        MenuItemButton(
                          key: ValueKey('department-delete-${d.id}'),
                          leadingIcon: Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: theme.colorScheme.error,
                          ),
                          onPressed: onDelete,
                          child: Text(
                            'Delete…',
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                        ),
                      ],
                      builder: (context, controller, _) => IconButton(
                        key: ValueKey('department-menu-${d.id}'),
                        tooltip: 'More',
                        onPressed: busy
                            ? null
                            : () => controller.isOpen
                                  ? controller.close()
                                  : controller.open(),
                        icon: const Icon(Icons.more_horiz, size: 18),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (people.isEmpty)
                  Text('No one yet. Tap People to add them.', style: muted)
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final u in people)
                        _PersonChip(
                          u,
                          head: u.reportAccess == ReportAccess.head,
                        ),
                    ],
                  ),
                const SizedBox(height: 8),
                Text(
                  [
                    if (head == null && people.isNotEmpty) 'No head',
                    d.outputs.isEmpty
                        ? 'Counts nothing'
                        : 'Counts: ${d.outputs.map((o) => o.label).join(', ')}',
                  ].join(' · '),
                  style: muted,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A person in a department: initials and name; the head marked.
class _PersonChip extends StatelessWidget {
  const _PersonChip(this.user, {this.head = false});
  final AppUser user;
  final bool head;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Container(
      padding: const EdgeInsets.fromLTRB(3, 3, 9, 3),
      decoration: BoxDecoration(
        color: head ? c.accentSoft : c.neutralBg,
        borderRadius: BorderRadius.circular(Dt.rPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Initials(user.fullName),
          const SizedBox(width: 6),
          Text(
            head ? '${user.fullName} · Head' : user.fullName,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12.5,
              fontWeight: head ? FontWeight.w600 : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _Initials extends StatelessWidget {
  const _Initials(this.name);
  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    final text = parts.isEmpty
        ? '?'
        : parts.length == 1
        ? parts.first.characters.first.toUpperCase()
        : (parts.first.characters.first + parts.last.characters.first)
              .toUpperCase();
    return CircleAvatar(
      radius: 10,
      backgroundColor: c.surface,
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 8.5,
          fontWeight: FontWeight.w700,
          color: c.textSecondary,
        ),
      ),
    );
  }
}

/// People not in any department, each one tap from one.
class _Unplaced extends StatelessWidget {
  const _Unplaced({
    required this.people,
    required this.departments,
    required this.busy,
    required this.onMove,
  });

  final List<AppUser> people;
  final List<Department> departments;
  final bool busy;
  final void Function(AppUser user, Department department) onMove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Container(
      key: const ValueKey('departments-unplaced'),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        border: Border.all(color: c.warningFg.withValues(alpha: .4)),
        color: c.warningBg,
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Not in a department (${people.length})',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'They report daily on their own. Tap a name to put them in a '
            'department.',
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final u in people)
                MenuAnchor(
                  menuChildren: [
                    for (final d in departments)
                      MenuItemButton(
                        key: ValueKey('unplaced-${u.id}-${d.id}'),
                        onPressed: () => onMove(u, d),
                        child: Text(d.name),
                      ),
                  ],
                  builder: (context, controller, _) => InkWell(
                    key: ValueKey('unplaced-${u.id}'),
                    borderRadius: BorderRadius.circular(Dt.rPill),
                    onTap: busy
                        ? null
                        : () => controller.isOpen
                              ? controller.close()
                              : controller.open(),
                    child: Container(
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(Dt.rPill),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _PersonChip(u),
                          Icon(
                            Icons.arrow_drop_down,
                            size: 16,
                            color: c.textMuted,
                          ),
                          const SizedBox(width: 4),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Who is in a department: everyone, with a tick for each person in it
/// and a Head toggle beside them. Someone in another department is moved.
class _MembersDialog extends StatefulWidget {
  const _MembersDialog({
    required this.department,
    required this.people,
    required this.departments,
  });

  final Department department;
  final List<AppUser> people;
  final List<Department> departments;

  @override
  State<_MembersDialog> createState() => _MembersDialogState();
}

class _MembersDialogState extends State<_MembersDialog> {
  late final Set<int> _in = {
    for (final u in widget.people)
      if (u.departmentId == widget.department.id) u.id,
  };
  late int? _head = widget.people
      .where(
        (u) =>
            u.departmentId == widget.department.id &&
            u.reportAccess == ReportAccess.head,
      )
      .firstOrNull
      ?.id;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String? _elsewhere(AppUser u) {
    if (u.departmentId == null || u.departmentId == widget.department.id) {
      return null;
    }
    return widget.departments
        .where((d) => d.id == u.departmentId)
        .firstOrNull
        ?.name;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final q = TextSearch(_search.text);
    // Those in it first, then everyone else.
    final shown =
        [
          for (final u in widget.people)
            if (q.isEmpty || q.matchesAny([u.fullName, u.username])) u,
        ]..sort((a, b) {
          final x = (_in.contains(b.id) ? 1 : 0) - (_in.contains(a.id) ? 1 : 0);
          return x != 0 ? x : a.fullName.compareTo(b.fullName);
        });
    final moving = [
      for (final u in widget.people)
        if (_in.contains(u.id) && _elsewhere(u) != null) u,
    ];
    return AlertDialog(
      title: Text('People in ${widget.department.name}'),
      content: SizedBox(
        width: 460,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('members-search'),
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'Find a person',
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: widget.people.isEmpty
                  ? Center(
                      child: Text(
                        'No accounts yet. Add people in Users first.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    )
                  : ListView(
                      children: [for (final u in shown) _row(u, theme, c)],
                    ),
            ),
            if (moving.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  moving.length == 1
                      ? '${moving.single.fullName} moves here from '
                            '${_elsewhere(moving.single)}.'
                      : '${moving.length} people move here from other '
                            'departments.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.warningFg,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('members-save'),
          onPressed: () => Navigator.pop(context, [
            for (final u in widget.people)
              if (_in.contains(u.id)) (userId: u.id, head: u.id == _head),
          ]),
          child: Text('Save (${_in.length})'),
        ),
      ],
    );
  }

  Widget _row(AppUser u, ThemeData theme, Clarity c) {
    final member = _in.contains(u.id);
    final manager = u.reportAccess == ReportAccess.manager;
    final elsewhere = _elsewhere(u);
    final sub = [
      u.role.label,
      if (manager) 'Operations manager',
      if (elsewhere != null) 'In $elsewhere',
    ].join(' · ');
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('member-${u.id}'),
        borderRadius: BorderRadius.circular(Dt.rSm),
        onTap: () => setState(() {
          if (member) {
            _in.remove(u.id);
            if (_head == u.id) _head = null;
          } else {
            _in.add(u.id);
          }
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Checkbox(
                value: member,
                onChanged: (on) => setState(() {
                  if (on == true) {
                    _in.add(u.id);
                  } else {
                    _in.remove(u.id);
                    if (_head == u.id) _head = null;
                  }
                }),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(u.fullName, style: theme.textTheme.bodyMedium),
                    Text(
                      sub,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: elsewhere != null && member
                            ? c.warningFg
                            : c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (member)
                Tooltip(
                  message: manager
                      ? 'Operations managers already see every department'
                      : 'The head sees, assigns and reviews this '
                            'department’s daily reports',
                  child: FilterChip(
                    key: ValueKey('member-head-${u.id}'),
                    label: const Text('Head'),
                    selected: _head == u.id,
                    onSelected: manager
                        ? null
                        : (on) => setState(() => _head = on ? u.id : null),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DepartmentDialog extends ConsumerStatefulWidget {
  const _DepartmentDialog({this.department});

  final Department? department;

  @override
  ConsumerState<_DepartmentDialog> createState() => _DepartmentDialogState();
}

class _DepartmentDialogState extends ConsumerState<_DepartmentDialog> {
  late final _name = TextEditingController(text: widget.department?.name);
  late final _outputs = TextEditingController(
    text: widget.department?.outputs.map((o) => o.label).join('\n'),
  );
  late bool _active = widget.department?.active ?? true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _outputs.dispose();
    super.dispose();
  }

  /// One output per line. A label kept as it was keeps its key, so totals
  /// already recorded under it carry on.
  List<OutputField> get _fields {
    final existing = {
      for (final o in widget.department?.outputs ?? const <OutputField>[])
        o.label.toLowerCase(): o.key,
    };
    final used = <String>{};
    final fields = <OutputField>[];
    for (final line in _outputs.text.split('\n')) {
      final label = line.trim();
      if (label.isEmpty || used.contains(label.toLowerCase())) continue;
      used.add(label.toLowerCase());
      var key = existing[label.toLowerCase()] ?? OutputField.keyFor(label);
      final base = key;
      for (var i = 2; fields.any((f) => f.key == key); i++) {
        key = '${base.length > 36 ? base.substring(0, 36) : base}_$i';
      }
      fields.add(OutputField(key, label));
    }
    return fields;
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Enter a name.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await ref
          .read(dailyReportsProvider)
          .saveDepartment(
            id: widget.department?.id,
            name: _name.text,
            outputs: _fields,
            active: _active,
          );
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeReportError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.department == null ? 'Add department' : 'Rename and counts',
    ),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('department-name'),
            controller: _name,
            autofocus: widget.department == null,
            enabled: !_busy,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('department-outputs'),
            controller: _outputs,
            enabled: !_busy,
            minLines: 4,
            maxLines: 10,
            textCapitalization: TextCapitalization.sentences,
            spellCheckConfiguration: AppSpellCheck.configuration,
            contextMenuBuilder: spellCheckMenu,
            decoration: const InputDecoration(
              labelText: 'Outputs counted (one per line)',
              hintText: 'Applications submitted\nOffers received\nCOEs issued',
              alignLabelWithHint: true,
            ),
          ),
          SwitchListTile(
            value: _active,
            onChanged: _busy ? null : (v) => setState(() => _active = v),
            contentPadding: EdgeInsets.zero,
            title: const Text('Active'),
            subtitle: const Text(
              'Switched off: no longer offered, but its reports stay.',
            ),
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('department-save'),
        onPressed: _busy ? null : _save,
        child: const Text('Save'),
      ),
    ],
  );
}
