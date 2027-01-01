import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_select.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../people/person_avatar.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/search_field.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/fields.dart';

/// Who has a table, and what each may do with it (admins, and whoever made
/// the table: someone given one to manage can't pass it on). Only admins
/// say who manages it. True when it was saved.
Future<bool> showGridAccess(BuildContext context, GridTable table) async =>
    await showAppDialog<bool>(
      page: true,
      context: context,
      // A slip outside it doesn't lose what was chosen.
      barrierDismissible: false,
      builder: (_) => _AccessDialog(table: table),
    ) ??
    false;

/// Who to give something to and what they may do with it, chosen in one
/// window. A director given more than viewing only ever views.
Future<Map<GridAccessWho, int>?> askGridAccess(
  BuildContext context,
  GridAccess access, {
  required String title,
}) async {
  final picked = await showAppDialog<_Picked>(
    page: true,
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _WhoDialog(access: access, taken: const {}, title: title, level: 2),
  );
  if (picked == null) return null;
  return {
    for (final who in picked.who)
      who: _onlyViews(access, who) ? 1 : picked.level,
  };
}

/// "Everyone can edit", "3 people", "Admins only".
String gridAccessSummary(GridAccess access) {
  final rules = access.rules;
  if (rules.isEmpty) return 'Admins only';
  final everyone = rules[GridAccess.everyone];
  final others = rules.length - (everyone == null ? 0 : 1);
  if (everyone != null) {
    final all = 'Everyone ${_levels[everyone]!.toLowerCase()}';
    return others == 0 ? all : '$all, $others with their own';
  }
  if (others == 1) {
    final MapEntry(key: who, :value) = rules.entries.single;
    final can = _onlyViews(access, who) ? 1 : value;
    return '${_words(access, who).$1} ${_levels[can]!.toLowerCase()}';
  }
  final n = access.people.where((p) => GridAccess.levelOf(p, rules) > 0).length;
  return n == 1 ? '1 person' : '$n people';
}

typedef _Picked = ({Set<GridAccessWho> who, int level});

const _levels = {1: 'Can view', 2: 'Can edit', 3: 'Can manage'};

IconData _icon(GridAccessKind k) => switch (k) {
  GridAccessKind.everyone => Icons.public,
  GridAccessKind.department => Icons.groups_outlined,
  GridAccessKind.role => Icons.badge_outlined,
  GridAccessKind.person => Icons.person_outline,
};

/// Someone's name, and what they are.
(String, String) _words(GridAccess access, GridAccessWho who) {
  switch (who.kind) {
    case GridAccessKind.everyone:
      return ('Everyone', 'All staff with an account');
    case GridAccessKind.department:
      return (
        access.departments[who.id] ?? 'A department that is gone',
        'Department',
      );
    case GridAccessKind.role:
      return (access.roles[who.id] ?? 'A role that is gone', 'Role');
    case GridAccessKind.person:
      final p = access.people.where((p) => p.id == who.id).firstOrNull;
      if (p == null) return ('Someone else', 'Closed account, or an admin');
      final department = access.departments[p.departmentId] ?? '';
      return (
        p.name,
        p.director
            ? 'Director'
            : department.isEmpty
            ? 'Person'
            : department,
      );
  }
}

/// A director only ever views, whatever they are given.
bool _onlyViews(GridAccess access, GridAccessWho who) =>
    who.kind == GridAccessKind.person &&
    access.people.any((p) => p.id == who.id && p.director);

Widget _face(BuildContext context, GridAccess access, GridAccessWho who) =>
    who.kind == GridAccessKind.person
    ? PersonAvatar(userId: who.id, name: _words(access, who).$1, size: 32)
    : Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: context.clarity.neutralBg,
          shape: BoxShape.circle,
        ),
        child: Icon(
          _icon(who.kind),
          size: 17,
          color: context.clarity.textSecondary,
        ),
      );

class _AccessDialog extends ConsumerStatefulWidget {
  const _AccessDialog({required this.table});
  final GridTable table;

  @override
  ConsumerState<_AccessDialog> createState() => _AccessDialogState();
}

class _AccessDialogState extends ConsumerState<_AccessDialog> {
  GridAccess? _access;
  Object? _error;
  Map<GridAccessWho, int> _rules = {};
  bool _busy = false;
  String? _failed;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final access = await ref.read(gridServiceProvider).access(_id);
      if (!mounted) return;
      setState(() {
        _access = access;
        _rules = {...access.rules};
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  int get _id => widget.table.id;

  bool get _changed {
    final was = _access?.rules ?? const {};
    return was.length != _rules.length ||
        _rules.entries.any((e) => was[e.key] != e.value);
  }

  Future<void> _add() async {
    final picked = await showAppDialog<_Picked>(
      page: true,
      context: context,
      builder: (_) => _WhoDialog(access: _access!, taken: _rules.keys.toSet()),
    );
    if (picked == null || !mounted) return;
    setState(() {
      for (final who in picked.who) {
        _rules[who] = _onlyViews(_access!, who) ? 1 : 2;
      }
    });
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      // What's shown: a director given more would have it all the day they
      // stop being one.
      await ref.read(gridServiceProvider).setAccess(_id, {
        for (final MapEntry(key: who, :value) in _rules.entries)
          who: _onlyViews(_access!, who) ? 1 : value,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = describeGridError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final access = _access;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final phone = MediaQuery.sizeOf(context).width < 600;
    final admin = ref.watch(isAdminProvider);

    Widget rule(GridAccessWho who, int level) {
      final (name, sub) = _words(access!, who);
      final words = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium,
          ),
          Text(sub, style: muted),
        ],
      );
      final views = _onlyViews(access, who);
      // Who manages it is the admins' to say.
      final fixed = !admin && level == 3;
      final select = AppSelect<int>(
        key: ValueKey('grid-access-level-${who.kind.name}-${who.id}'),
        value: views ? 1 : level,
        isExpanded: true,
        isDense: true,
        decoration: const InputDecoration(isDense: true),
        items: [
          for (final MapEntry(:key, :value) in _levels.entries)
            if ((!views || key == 1) && (admin || fixed || key < 3))
              DropdownMenuItem(value: key, child: Text(value)),
        ],
        onChanged: fixed ? null : (v) => setState(() => _rules[who] = v!),
      );
      return Container(
        key: ValueKey('grid-access-${who.kind.name}-${who.id}'),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.borderSubtle)),
        ),
        child: Row(
          children: [
            _face(context, access, who),
            const SizedBox(width: 12),
            Expanded(
              child: phone
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [words, const SizedBox(height: 6), select],
                    )
                  : words,
            ),
            if (!phone) ...[
              const SizedBox(width: 12),
              SizedBox(
                width: MediaQuery.textScalerOf(context)
                    .scale(150)
                    .clamp(150, 210),
                child: select,
              ),
            ],
            IconButton(
              key: ValueKey('grid-access-remove-${who.kind.name}-${who.id}'),
              tooltip: 'Take it away from $name',
              onPressed: fixed
                  ? null
                  : () => setState(() => _rules.remove(who)),
              icon: Icon(Icons.close, size: 18, color: c.textMuted),
            ),
          ],
        ),
      );
    }

    Widget list(GridAccess access) {
      final rules = _rules.entries.toList()
        ..sort((a, b) {
          final kind = a.key.kind.index.compareTo(b.key.kind.index);
          return kind != 0
              ? kind
              : _words(access, a.key).$1.toLowerCase().compareTo(
                  _words(access, b.key).$1.toLowerCase(),
                );
        });
      final n = access.people
          .where((p) => GridAccess.levelOf(p, _rules) > 0)
          .length;
      final hidden = [
        for (final f
            in gridDataShown(ref.watch(gridDataProvider(_id)))?.fields ??
                const <GridField>[])
          if (f.sensitive) f.name,
      ];
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              rules.isEmpty
                  ? 'Only admins see this table now.'
                  : 'Admins manage every table. Besides them, '
                        '${n == 1 ? '1 person sees' : '$n people see'} this '
                        'one.',
              key: const ValueKey('grid-access-count'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: c.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            for (final r in rules) rule(r.key, r.value),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('grid-access-add'),
                onPressed: _add,
                icon: const Icon(Icons.person_add_alt, size: 17),
                label: const Text('Give access'),
              ),
            ),
            if (rules.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                widget.table.fromAirtable
                    ? 'Edit is adding and changing records, here and in '
                          'Airtable. Manage also sees the fields kept from '
                          'others and changes shared views. When more than '
                          'one line fits someone, the most counts.'
                    : 'Edit is adding, changing and deleting records. Manage '
                          'is also changing fields, their options and shared '
                          'views. When more than one line fits someone, the '
                          'most counts.',
                style: muted,
              ),
              if (!admin) ...[
                const SizedBox(height: 6),
                Text(
                  'You made this table, so you can share it. Only an admin '
                  'can let someone else manage it.',
                  style: muted,
                ),
              ],
              const SizedBox(height: 6),
              Text(
                hidden.isEmpty
                    ? 'Everyone here sees every field. To keep one to '
                          'managers, open Fields.'
                    : 'Only managers see: ${hidden.join(', ')}.',
                key: const ValueKey('grid-access-hidden'),
                style: muted,
              ),
            ],
          ],
        ),
      );
    }

    return AppDialog(
      key: const ValueKey('grid-access-dialog'),
      title: Text('Who has “${widget.table.name}”'),
      content: SizedBox(
        width: 520,
        child: _error != null
            ? PanelEmpty(
                icon: Icons.cloud_off_outlined,
                title: 'Couldn’t read who has it',
                message: describeGridError(_error!),
                actions: [('Try again', _load)],
              )
            : access == null
            ? const Skeleton(lines: 5)
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(child: list(access)),
                  if (_failed != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        _failed!,
                        key: const ValueKey('grid-manage-error'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.negativeFg,
                        ),
                      ),
                    ),
                ],
              ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('grid-access-save'),
          onPressed: access == null || _busy || !_changed ? null : _save,
          child: WorkingWords(_busy, const TrText('Save')),
        ),
      ],
    );
  }
}

/// Who to give it to: everyone, departments, roles and people, found by
/// name.
class _WhoDialog extends StatefulWidget {
  const _WhoDialog({
    required this.access,
    required this.taken,
    this.title = 'Give access',
    this.level,
  });
  final GridAccess access;
  final Set<GridAccessWho> taken;
  final String title;

  /// What they may do is chosen here too, starting with this.
  final int? level;

  @override
  State<_WhoDialog> createState() => _WhoDialogState();
}

class _WhoDialogState extends State<_WhoDialog> {
  final _find = TextEditingController();
  final _chosen = <GridAccessWho>{};
  late int _level = widget.level ?? 2;

  late final _all = <GridAccessWho>[
    for (final who in [
      GridAccess.everyone,
      for (final id in widget.access.departments.keys)
        (kind: GridAccessKind.department, id: id),
      for (final id in widget.access.roles.keys)
        (kind: GridAccessKind.role, id: id),
      for (final p in widget.access.people)
        (kind: GridAccessKind.person, id: p.id),
    ])
      if (!widget.taken.contains(who)) who,
  ];

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  void _toggle(GridAccessWho who) => setState(
    () => _chosen.contains(who) ? _chosen.remove(who) : _chosen.add(who),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final find = _find.text.trim().toLowerCase();
    final shown = [
      for (final who in _all)
        if (_words(widget.access, who) case (final name, final sub)
            when name.toLowerCase().contains(find) ||
                who.kind == GridAccessKind.person &&
                    find.isNotEmpty &&
                    sub.toLowerCase().contains(find))
          who,
    ];
    return AppDialog(
      key: const ValueKey('grid-who-dialog'),
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        height: (MediaQuery.sizeOf(context).height * .58).clamp(220.0, 520.0),
        child: Column(
          children: [
            SearchField(
              key: const ValueKey('grid-who-find'),
              controller: _find,
              onChanged: (_) => setState(() {}),
              hint: 'Find a person, department or role',
            ),
            const SizedBox(height: 8),
            Expanded(
              child: shown.isEmpty
                  ? Center(
                      child: TrText(
                        'Nobody by that name',
                        style: TextStyle(color: c.textMuted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final who = shown[i];
                        final (name, sub) = _words(widget.access, who);
                        return InkWell(
                          key: ValueKey('grid-who-${who.kind.name}-${who.id}'),
                          borderRadius: BorderRadius.circular(Dt.rSm),
                          onTap: () => _toggle(who),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 6,
                            ),
                            child: Row(
                              children: [
                                _face(context, widget.access, who),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodyMedium,
                                      ),
                                      Text(
                                        sub,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(color: c.textMuted),
                                      ),
                                    ],
                                  ),
                                ),
                                ExcludeFocus(
                                  child: Checkbox(
                                    value: _chosen.contains(who),
                                    onChanged: (_) => _toggle(who),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (widget.level != null) ...[
              const SizedBox(height: 12),
              AppField(
                'What they may do',
                child: AppSelect<int>(
                  key: const ValueKey('grid-who-level'),
                  value: _level,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(isDense: true),
                  items: [
                    for (final MapEntry(:key, :value) in _levels.entries)
                      DropdownMenuItem(value: key, child: Text(value)),
                  ],
                  onChanged: (v) => setState(() => _level = v!),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('grid-who-done'),
          onPressed: _chosen.isEmpty
              ? null
              : () => Navigator.pop(context, (who: _chosen, level: _level)),
          child: Text(switch ((widget.level == null, _chosen.length)) {
            (true, 0) => 'Add',
            (true, final n) => 'Add $n',
            _ => 'Give access',
          }),
        ),
      ],
    );
  }
}
