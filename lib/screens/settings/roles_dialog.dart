import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../models/account_role.dart';
import '../../state/app_state.dart';
import '../../state/cloud_sync.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_select.dart';
import '../../widgets/motion.dart';
import 'action_rights_field.dart';
import 'users_section.dart'
    show describeAccountError, overviewCardChoices, pagesForRole;
import '../../l10n/words.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/fields.dart';

/// What a role gives, in a few words: "Team · Operations manager · every
/// page · Department card".
String describeRole(AccountRole r) {
  final pages = r.pages;
  return [
    r.base.label,
    if (r.reportAccess != ReportAccess.employee) r.reportAccess.label,
    pages == null
        ? 'every page'
        : pages.isEmpty
        ? 'no pages'
        : '${pages.length} page${pages.length == 1 ? '' : 's'}',
    for (final (id, label) in overviewCardChoices)
      if (r.cards.contains(id)) '$label card',
    if (r.base != UserRole.admin && r.blocked.isNotEmpty)
      ActionRight.describe(r.blocked).toLowerCase(),
  ].join(' · ');
}

/// Settings › Users › Roles: the named roles, with how many people have
/// each. Add one, change one (everyone who has it changes with it) or
/// delete one (its people keep their settings). Returns whether anything
/// changed.
class RolesDialog extends ConsumerStatefulWidget {
  const RolesDialog({super.key, required this.roles});

  final List<AccountRole> roles;

  @override
  ConsumerState<RolesDialog> createState() => _RolesDialogState();
}

class _RolesDialogState extends ConsumerState<RolesDialog> {
  late List<AccountRole> _roles = widget.roles;
  bool _changed = false;
  String? _error;

  Future<void> _reload() async {
    try {
      final roles = await ref.read(cloudSyncProvider.notifier).listRoles();
      if (mounted) setState(() => _roles = roles);
    } catch (e) {
      if (mounted) setState(() => _error = describeAccountError(e));
    }
  }

  Future<void> _edit([AccountRole? role]) async {
    final saved = await showAppDialog<AccountRole>(
      page: true,
      context: context,
      builder: (_) => RoleEditor(role: role, taken: _roles),
    );
    if (saved == null || !mounted) return;
    _changed = true;
    setState(() => _error = null);
    await _reload();
  }

  /// Closes Settings' dialogs and shows the app as [role] gives it, with
  /// a banner to stop.
  void _preview(AccountRole role) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    ref.read(currentUserProvider.notifier).preview(role);
  }

  Future<void> _delete(AccountRole role) async {
    final n = role.members;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text('Delete the ${role.name} role?'),
        content: Text(
          n == 0
              ? 'Nobody has it. You can make it again any time.'
              : '${n == 1 ? '1 person has' : '$n people have'} it. They keep '
                    'the access, pages and cards it gave them; only the name '
                    'goes.',
        ),
        actions: [
          DismissButton(
            'Cancel',
            onPressed: () => Navigator.pop(context, false),
          ),
          FilledButton(
            key: const ValueKey('confirm-delete-role'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete role'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(cloudSyncProvider.notifier).deleteRole(role.id);
    } catch (e) {
      if (mounted) setState(() => _error = describeAccountError(e));
      return;
    }
    _changed = true;
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
      height: 1.4,
    );
    final narrow = MediaQuery.sizeOf(context).width < 520;
    String people(AccountRole r) =>
        r.members == 1 ? '1 person' : '${r.members} people';
    return AppDialog(
      title: const Text('Roles'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'A role is an access level with its report access, pages and '
                'Overview cards. Giving someone a role sets all of them; '
                'changing a role changes everyone who has it.',
                style: muted,
              ),
              const SizedBox(height: 12),
              if (_roles.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text('No roles yet.', style: muted),
                ),
              for (final r in _roles)
                Padding(
                  key: ValueKey('role-${r.id}'),
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: InkWell(
                    onTap: () => _edit(r),
                    borderRadius: BorderRadius.circular(Dt.rSm),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 0, 8),
                      child: Row(
                        children: [
                          Icon(
                            Icons.badge_outlined,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  r.name,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  narrow
                                      ? '${describeRole(r)} · ${people(r)}'
                                      : describeRole(r),
                                  style: muted,
                                ),
                              ],
                            ),
                          ),
                          // Beside the details when there's room.
                          if (!narrow) ...[
                            const SizedBox(width: 12),
                            Text(people(r), style: muted),
                          ],
                          IconButton(
                            key: ValueKey('preview-role-${r.id}'),
                            tooltip: 'See the app as ${r.name}',
                            icon: const Icon(
                              Icons.visibility_outlined,
                              size: 18,
                            ),
                            onPressed: () => _preview(r),
                          ),
                          IconButton(
                            key: ValueKey('delete-role-${r.id}'),
                            tooltip: 'Delete ${r.name}',
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () => _delete(r),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          key: const ValueKey('new-role'),
          onPressed: () => _edit(),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('New role'),
        ),
        FilledButton(
          key: const ValueKey('roles-done'),
          onPressed: () => Navigator.pop(context, _changed),
          child: const TrText('Done'),
        ),
      ],
    );
  }
}

/// Makes a role, or changes one (and, after asking, everyone who has it).
class RoleEditor extends ConsumerStatefulWidget {
  const RoleEditor({super.key, this.role, required this.taken});

  final AccountRole? role;

  /// Every role, for refusing a name that's already used.
  final List<AccountRole> taken;

  @override
  ConsumerState<RoleEditor> createState() => _RoleEditorState();
}

class _RoleEditorState extends ConsumerState<RoleEditor> {
  late final _name = TextEditingController(text: widget.role?.name);
  late UserRole _base = widget.role?.base ?? UserRole.team;
  late ReportAccess _access =
      widget.role?.reportAccess ?? ReportAccess.employee;
  late Set<String>? _pages = widget.role?.pages;
  late Set<String> _cards = {...?widget.role?.cards};

  /// The actions it takes away (none for an admin role).
  late Set<String> _blocked = {...?widget.role?.blocked};
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// The pages to save: null when every page the level allows is on.
  Set<String>? get _effectivePages {
    final pages = _pages;
    if (pages == null) return null;
    final allowed = {for (final p in pagesForRole(_base)) p.$1};
    final kept = pages.intersection(allowed);
    return kept.length == allowed.length ? null : kept;
  }

  /// Only the actions shown for this level: a money action taken away
  /// while the level had revenue goes once it no longer does.
  Set<String> get _effectiveBlocked => {
    for (final a in ActionRightsField.shownFor(_base))
      if (_blocked.contains(a.code)) a.code,
  };

  Future<void> _save() async {
    final name = _name.text.trim();
    String? error;
    if (name.isEmpty) {
      error = 'Give the role a name.';
    } else if (name.length > AccountRole.maxName) {
      error = 'Keep the name to ${AccountRole.maxName} characters.';
    } else if (widget.taken.any(
      (r) =>
          r.id != widget.role?.id && r.name.toLowerCase() == name.toLowerCase(),
    )) {
      error = 'There’s already a role called that.';
    }
    setState(() => _error = error);
    if (error != null || _busy) return;
    final members = widget.role?.members ?? 0;
    if (members > 0) {
      final levelChanges = widget.role!.base != _base;
      final ok = await showAppDialog<bool>(
        context: context,
        builder: (context) => AppDialog(
          title: Text(
            'Change ${members == 1 ? '1 person' : '$members people'} too?',
          ),
          content: Text(
            'Everyone with the ${widget.role!.name} role gets these settings '
            'now.${levelChanges ? ' Their access level changes, so they’re '
                      'signed out and sign in again to the new one.' : ''}',
          ),
          actions: [
            DismissButton(
              'Cancel',
              onPressed: () => Navigator.pop(context, false),
            ),
            FilledButton(
              key: const ValueKey('confirm-role-change'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Change them'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final saved = await ref
          .read(cloudSyncProvider.notifier)
          .saveRole(
            id: widget.role?.id,
            name: name,
            base: _base,
            reportAccess: _access,
            pages: _effectivePages,
            cards: _cards,
            blocked: _base == UserRole.admin ? const {} : _effectiveBlocked,
          );
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeAccountError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
      height: 1.4,
    );
    final options = pagesForRole(_base);
    final on = _pages ?? {for (final p in options) p.$1};
    final seesAll = _base == UserRole.admin || _base == UserRole.director;
    return AppDialog(
      title: Text(
        widget.role == null ? 'New role' : 'Edit ${widget.role!.name}',
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppField(
                'Name',
                child: TextField(
                  key: const ValueKey('role-name'),
                  controller: _name,
                  autofocus: widget.role == null,
                  enabled: !_busy,
                  maxLength: AccountRole.maxName,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'e.g. Admissions officer',
                    counterText: '',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              AppField(
                'Access level',
                child: AppSelect<UserRole>(
                  key: const ValueKey('role-base'),
                  value: _base,
                  isExpanded: true,
                  decoration: const InputDecoration(),
                  items: [
                    for (final r in UserRole.values)
                      DropdownMenuItem(value: r, child: Text(r.label)),
                  ],
                  onChanged: _busy
                      ? null
                      : (r) => setState(() => _base = r ?? _base),
                ),
              ),
              const SizedBox(height: 4),
              Text('${_base.summary}.', style: muted),
              const SizedBox(height: 10),
              AppField(
                'Report access',
                child: AppSelect<ReportAccess>(
                  key: const ValueKey('role-access'),
                  value: _access,
                  isExpanded: true,
                  decoration: const InputDecoration(),
                  items: [
                    for (final a in ReportAccess.values)
                      DropdownMenuItem(value: a, child: Text(a.label)),
                  ],
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _access = v ?? _access),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                seesAll
                    ? '${_base.label}s always see every department.'
                    : _access == ReportAccess.head
                    ? '${_access.summary}. Each person’s department is '
                          'chosen on their account.'
                    : '${_access.summary}.',
                style: muted,
              ),
              const SizedBox(height: 14),
              Text('Page access', style: microLabel(theme)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (name, label) in options)
                    FilterChip(
                      key: ValueKey('role-page-$name'),
                      label: Text(label),
                      selected: on.contains(name),
                      onSelected: _busy
                          ? null
                          : (v) => setState(() {
                              final next = {...on};
                              v ? next.add(name) : next.remove(name);
                              _pages = next;
                            }),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                _effectivePages == null
                    ? 'Every page the ${_base.label} level allows.'
                    : 'Only the pages ticked.',
                style: muted,
              ),
              const SizedBox(height: 14),
              Text('Overview cards', style: microLabel(theme)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (id, label) in overviewCardChoices)
                    FilterChip(
                      key: ValueKey('role-card-$id'),
                      label: Text(label),
                      selected: _cards.contains(id),
                      onSelected: _busy
                          ? null
                          : (v) => setState(() {
                              _cards = {..._cards};
                              v ? _cards.add(id) : _cards.remove(id);
                            }),
                    ),
                ],
              ),
              ActionRightsField(
                key: const ValueKey('role-actions'),
                keyPrefix: 'role-action',
                level: _base,
                blocked: _effectiveBlocked,
                onChanged: _busy ? null : (v) => setState(() => _blocked = v),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  key: const ValueKey('role-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        DismissButton(
          'Cancel',
          onPressed: _busy ? null : () => Navigator.pop(context),
        ),
        FilledButton(
          key: const ValueKey('role-save'),
          onPressed: _busy ? null : _save,
          child: WorkingWords(
            _busy,
            Text(widget.role == null ? 'Create role' : 'Save'),
          ),
        ),
      ],
    );
  }
}
