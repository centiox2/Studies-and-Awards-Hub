import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';

import 'dart:math';

import '../../widgets/parts/parts.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../models/account_role.dart';
import '../../models/staff.dart';
import '../../services/account_services.dart' show notConfirmedText;
import '../../services/cloud/cloud_api.dart';
import '../../services/daily_reports_service.dart';
import '../../services/hand_over.dart';
import '../../state/app_state.dart';
import '../../state/cloud_sync.dart';
import '../../widgets/panels.dart';
import 'departments_section.dart' show orgChangedProvider;
import '../people/person_avatar.dart';
import '../people/profile_sheet.dart' show showPersonProfile;
import '../people/welcome_checklist.dart' show OnboardingProgressChip;
import 'action_rights_field.dart';
import 'hand_over_window.dart';
import 'roles_dialog.dart';
import 'user_sign_ins.dart';
import '../../services/search_text.dart';
import '../../widgets/app_select.dart';
import '../../services/error_reporter.dart';
import '../../l10n/words.dart';

/// Settings › Users (admins only): everyone's account. The admin adds
/// people with a temporary password, gives out roles, resets forgotten
/// passwords and switches accounts off when someone leaves.
class UsersSection extends ConsumerStatefulWidget {
  const UsersSection({super.key});

  @override
  ConsumerState<UsersSection> createState() => _UsersSectionState();
}

class _UsersSectionState extends ConsumerState<UsersSection> {
  List<AppUser>? _users;

  /// For each person's department (empty until loaded, or if daily
  /// reports aren't set up online yet).
  List<Department> _departments = const [];

  /// The named roles; null until loaded (or if the online database
  /// doesn't have roles yet: then the Roles button stays hidden).
  List<AccountRole>? _roles;
  bool _loading = true;
  String? _error;

  /// Narrows a long list: name, username, role or department.
  final _search = TextEditingController();

  /// Which accounts show: all, not signed in yet, or switched off.
  _UserFilter _filter = _UserFilter.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Never signed in: they still need their first password from you.
  static bool _waiting(AppUser u) => u.active && u.lastSignIn == null;

  bool _matches(AppUser u) {
    final inFilter = switch (_filter) {
      _UserFilter.all => true,
      _UserFilter.waiting => _waiting(u),
      _UserFilter.off => !u.active,
    };
    if (!inFilter) return false;
    final q = TextSearch(_search.text);
    if (q.isEmpty) return true;
    final dept = _departments.where((d) => d.id == u.departmentId).firstOrNull;
    return q.matchesAny([
      u.fullName,
      u.username,
      u.role.label,
      _roleOf(u)?.name ?? '',
      dept?.name ?? '',
    ]);
  }

  AccountRole? _roleOf(AppUser u) =>
      _roles?.where((r) => r.id == u.roleId).firstOrNull;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final users = await ref.read(cloudSyncProvider.notifier).listUsers();
      List<Department>? departments;
      try {
        departments = (await ref.read(dailyReportsProvider).meta()).departments;
      } catch (_) {
        // Daily reports not set up online yet: accounts still work.
      }
      List<AccountRole>? roles;
      try {
        roles = await ref.read(cloudSyncProvider.notifier).listRoles();
      } catch (_) {
        // Roles not set up online yet: accounts still work without them.
      }
      if (!mounted) return;
      setState(() {
        _users = users;
        if (departments != null) _departments = departments;
        _roles = roles;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = describeAccountError(e);
      });
    }
  }

  Future<void> _edit([AppUser? user]) async {
    final result = await showAppDialog<({AppUser user, String? password})>(
      page: true,
      context: context,
      builder: (_) => _UserDialog(
        user: user,
        existing: _users ?? const [],
        departments: _departments,
        roles: _roles,
      ),
    );
    if (result == null || !mounted) return;
    // Departments shows who is in each.
    ref.read(orgChangedProvider.notifier).bump();
    await _load();
    if (!mounted) return;
    if (result.password != null) {
      await _showCredentials(
        context,
        title: 'Account created',
        user: result.user,
        password: result.password!,
      );
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('${result.user.fullName} saved')));
    }
  }

  Future<void> _resetPassword(AppUser user) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text('Reset ${user.fullName}’s password?'),
        content: const Text(
          'They get a temporary password to sign in with, then choose their '
          'own. Until then they’re signed out on every device.',
        ),
        actions: [
          DismissButton(
            'Cancel',
            onPressed: () => Navigator.pop(context, false),
          ),
          FilledButton(
            key: const ValueKey('confirm-reset'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset password'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final password = generateTemporaryPassword();
    try {
      await ref
          .read(cloudSyncProvider.notifier)
          .resetUserPassword(user.id, password);
    } catch (e) {
      if (mounted) _snack(describeAccountError(e));
      return;
    }
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    await _showCredentials(
      context,
      title: 'Password reset',
      user: user,
      password: password,
    );
  }

  /// Gives everyone who hasn't signed in yet a temporary password at once,
  /// then shows them all together to pass on.
  bool _settingUp = false;

  Future<void> _setUpSignIn() async {
    final waiting = [
      for (final u in _users ?? const <AppUser>[])
        if (_waiting(u)) u,
    ];
    final chosen = await showAppDialog<List<AppUser>>(
      page: true,
      context: context,
      builder: (_) => _SetUpDialog(people: waiting),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    // One round at a time: a second would replace the passwords the first
    // is about to show.
    setState(() => _settingUp = true);
    final sync = ref.read(cloudSyncProvider.notifier);
    final made = <(AppUser, String)>[];
    final failed = <String>[];
    for (final u in chosen) {
      final password = generateTemporaryPassword();
      try {
        await sync.resetUserPassword(u.id, password);
        made.add((u, password));
      } catch (e) {
        failed.add('${u.fullName}: ${describeAccountError(e)}');
      }
    }
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    setState(() => _settingUp = false);
    await showAppDialog<void>(
      page: true,
      context: context,
      builder: (_) => _CredentialsList(made: made, failed: failed),
    );
  }

  /// Deletes an account, after asking. Someone with daily reports: their
  /// reports would go too, so switching the account off (which keeps
  /// them) is offered first.
  Future<void> _delete(AppUser user) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text('Delete ${user.fullName}’s account?'),
        content: Text(
          '@${user.username} will be removed for good and signed out '
          'everywhere. This can’t be undone.\n\n'
          'If they’ve only left, switching the account off is usually '
          'better: it keeps everything they recorded.',
        ),
        actions: [
          DismissButton(
            'Cancel',
            onPressed: () => Navigator.pop(context, false),
          ),
          FilledButton(
            key: const ValueKey('confirm-delete-user'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete account'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final sync = ref.read(cloudSyncProvider.notifier);
    try {
      await sync.deleteUser(user.id);
    } on CloudException catch (e) {
      if (e.code != 'has_reports') {
        if (mounted) _snack(describeAccountError(e));
        return;
      }
      final count = RegExp(r'has_reports:(\d+)')
          .firstMatch(e.detail ?? '')
          ?.group(1);
      if (!mounted) return;
      final choice = await showAppDialog<String>(
        context: context,
        builder: (context) => AppDialog(
          title: Text('${user.fullName} has daily reports'),
          content: Text(
            '${count ?? 'Some'} daily report${count == '1' ? ' was' : 's were'} '
            'recorded by ${user.fullName}. Deleting the account deletes '
            'them too (each is noted in the audit trail), and they drop out '
            'of past figures and exports.\n\n'
            'Switch the account off instead to keep them.',
          ),
          actions: [
            DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
            if (user.active)
              OutlinedButton(
                key: const ValueKey('delete-switch-off-instead'),
                onPressed: () => Navigator.pop(context, 'off'),
                child: const Text('Switch off instead'),
              ),
            FilledButton(
              key: const ValueKey('confirm-delete-with-reports'),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(context, 'delete'),
              child: const Text('Delete account and reports'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      if (choice == 'off') {
        await _setActive(user, false, ask: false);
        return;
      }
      try {
        await sync.deleteUser(user.id, withReports: true);
      } catch (e) {
        if (mounted) _snack(describeAccountError(e));
        return;
      }
    } catch (e) {
      if (mounted) _snack(describeAccountError(e));
      return;
    }
    if (!mounted) return;
    _snack('${user.fullName}’s account was deleted');
    await _load();
  }

  Future<void> _setActive(AppUser user, bool active, {bool ask = true}) async {
    if (!active && ask) {
      final ok = await showAppDialog<bool>(
        context: context,
        builder: (context) => AppDialog(
          title: Text('Switch off ${user.fullName}’s account?'),
          content: const Text(
            'They’re signed out everywhere and can’t sign in. Everything '
            'they entered stays. You can switch it back on any time.',
          ),
          actions: [
            DismissButton(
              'Cancel',
              onPressed: () => Navigator.pop(context, false),
            ),
            FilledButton(
              key: const ValueKey('confirm-deactivate'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Switch off'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    try {
      await ref
          .read(cloudSyncProvider.notifier)
          .saveUser(
            id: user.id,
            username: user.username,
            fullName: user.fullName,
            role: user.role,
            staffId: user.staffId,
            active: active,
            departmentId: user.departmentId,
            reportAccess: user.reportAccess,
          );
    } catch (e) {
      if (mounted) _snack(describeAccountError(e));
      return;
    }
    if (!mounted) return;
    _snack(
      active
          ? '${user.fullName} can sign in again'
          : '${user.fullName}’s account is switched off',
    );
    await _load();
    if (active || !mounted) return;
    // What they leave behind is offered to someone else right away.
    try {
      final left = await ref.read(handOverProvider).look(user.id);
      if (!left.isEmpty && mounted) await _handOver(user);
    } catch (_) {
      // Not set up online yet, or offline: it's in the account's menu.
    }
  }

  Future<void> _handOver(AppUser user) async {
    final to = await showHandOver(
      context,
      from: user,
      colleagues: [
        for (final u in _users ?? const <AppUser>[])
          if (u.active && u.id != user.id) u,
      ],
    );
    if (to == null || !mounted) return;
    ref.read(reportsChangedProvider.notifier).bump();
    _snack('${to.fullName} has ${user.fullName}’s work now');
  }

  /// The admin ticks which suggested links are right; those are saved.
  Future<void> _reviewStaffLinks(List<(AppUser, Staff)> links) async {
    final chosen = await showAppDialog<List<(AppUser, Staff)>>(
      page: true,
      context: context,
      builder: (_) => _StaffLinksDialog(links: links),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    var saved = 0;
    for (final (u, s) in chosen) {
      try {
        await ref
            .read(cloudSyncProvider.notifier)
            .saveUser(
              id: u.id,
              username: u.username,
              fullName: u.fullName,
              role: u.role,
              staffId: s.id,
              active: u.active,
              departmentId: u.departmentId,
              reportAccess: u.reportAccess,
            );
        saved++;
      } catch (e) {
        if (mounted) _snack(describeAccountError(e));
        break;
      }
    }
    if (!mounted) return;
    await _load();
    if (saved > 0) {
      _snack(
        saved == 1
            ? 'Linked 1 account to its tracker name'
            : 'Linked $saved accounts to their tracker names',
      );
    }
  }

  Future<void> _manageRoles() async {
    final changed = await showAppDialog<bool>(
      page: true,
      context: context,
      builder: (_) => RolesDialog(roles: _roles ?? const []),
    );
    // A changed role changes the people who have it.
    if (changed == true && mounted) await _load();
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    // Someone moved in Departments: show where they are now.
    ref.listen(orgChangedProvider, (_, _) => _load());
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
      height: 1.45,
    );
    final users = _users;
    final me = ref.watch(currentUserProvider);
    final staff = {for (final s in ref.watch(staffListProvider)) s.id: s};
    return AppPanel(
      title: 'Users',
      icon: Icons.manage_accounts_outlined,
      trailing: users == null
          ? null
          : '${users.where((u) => u.active).length} active',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Everyone signs in with their own username and password. Add '
              'people with a temporary password; they choose their own the '
              'first time they sign in. Tap someone to change their role, '
              'department or pages.',
              style: muted,
            ),
            const SizedBox(height: 12),
            if (_loading && users == null)
              const Padding(padding: EdgeInsets.all(12), child: AppLoading())
            else if (_error != null && users == null)
              LoadFailed(_error!, onRetry: _load)
            else if (users != null) ...[
              // Refresh didn't work: the list is the one from before.
              if (_error != null) ...[
                Text(_error!, style: muted),
                const SizedBox(height: 12),
              ],
              if (users.where(_waiting).length case final n when n > 0) ...[
                DecoratedBox(
                  key: const ValueKey('users-waiting'),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(Dt.rMd),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          n == 1
                              ? '1 person hasn’t signed in yet.'
                              : '$n people haven’t signed in yet.',
                          style: theme.textTheme.bodyMedium,
                        ),
                        FilledButton.tonalIcon(
                          key: const ValueKey('users-setup'),
                          onPressed: _settingUp ? null : _setUpSignIn,
                          icon: const Icon(Icons.key_outlined, size: 16),
                          label: Text(
                            _settingUp
                                ? 'Making passwords…'
                                : 'Give them passwords',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (staffLinkSuggestions(users, ref.watch(staffListProvider))
                  case final links when links.isNotEmpty) ...[
                DecoratedBox(
                  key: const ValueKey('users-staff-links'),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(Dt.rMd),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          links.length == 1
                              ? '1 account has the same first name as a '
                                    'tracker name.'
                              : '${links.length} accounts have the same first '
                                    'name as a tracker name.',
                          style: theme.textTheme.bodyMedium,
                        ),
                        FilledButton.tonalIcon(
                          key: const ValueKey('users-staff-links-review'),
                          onPressed: () => _reviewStaffLinks(links),
                          icon: const Icon(Icons.link, size: 16),
                          label: const Text('Review and link'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final f in _UserFilter.values)
                    ChoiceChip(
                      key: ValueKey('users-filter-${f.name}'),
                      label: Text(
                        '${f.label} '
                        '(${switch (f) {
                          _UserFilter.all => users.length,
                          _UserFilter.waiting => users.where(_waiting).length,
                          _UserFilter.off => users.where((u) => !u.active).length,
                        }})',
                      ),
                      selected: _filter == f,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (users.length > 6) ...[
                SearchField(
                  key: const ValueKey('users-search'),
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  hint: 'Search name, username, role or department',
                ),
                const SizedBox(height: 8),
              ],
              if (!users.any(_matches))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: TrText('No one matches.', style: muted),
                ),
              for (final u in users.where(_matches))
                _UserRow(
                  key: ValueKey('user-${u.username}'),
                  user: u,
                  staff: u.staffId == null ? null : staff[u.staffId],
                  department: _departments
                      .where((d) => d.id == u.departmentId)
                      .firstOrNull,
                  isMe: u.id == me?.id,
                  role: _roleOf(u),
                  onEdit: () => _edit(u),
                  onReset: () => _resetPassword(u),
                  onActive: (v) => _setActive(u, v),
                  onHandOver: () => _handOver(u),
                  onDelete: () => _delete(u),
                ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: Dt.s8,
              runSpacing: Dt.s8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('add-user'),
                  onPressed: users == null ? null : () => _edit(),
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 16),
                  label: const Text('Add user'),
                ),
                if (_roles != null)
                  OutlinedButton.icon(
                    key: const ValueKey('manage-roles'),
                    onPressed: _manageRoles,
                    icon: const Icon(Icons.badge_outlined, size: 16),
                    label: const Text('Roles'),
                  ),
                OutlinedButton.icon(
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const TrText('Refresh'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _UserRow extends ConsumerWidget {
  const _UserRow({
    super.key,
    required this.user,
    required this.staff,
    this.department,
    this.role,
    required this.isMe,
    required this.onEdit,
    required this.onReset,
    required this.onActive,
    required this.onHandOver,
    required this.onDelete,
  });

  final AppUser user;
  final Staff? staff;
  final Department? department;

  /// The named role they have, if any.
  final AccountRole? role;
  final bool isMe;
  final VoidCallback onEdit;
  final VoidCallback onReset;
  final ValueChanged<bool> onActive;
  final VoidCallback onHandOver;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
    );
    final last = user.lastSignIn;
    final details = [
      '@${user.username}',
      role?.name ?? user.role.label,
      if (department != null) department!.name,
      if (role == null && user.reportAccess != ReportAccess.employee)
        user.reportAccess.label,
      if (staff != null) 'Staff: ${staff!.name}',
      // A role's pages and cards are part of its name.
      if (role == null && user.pages != null)
        '${user.pages!.length} page${user.pages!.length == 1 ? '' : 's'} only',
      if (role == null)
        for (final (id, label) in overviewCardChoices)
          if (user.cards.contains(id)) '$label card',
      if (role == null &&
          user.role != UserRole.admin &&
          user.blocked.isNotEmpty)
        ActionRight.describe(user.blocked).toLowerCase(),
      last == null
          ? 'Never signed in'
          : 'Last signed in ${DateFormat('d MMM y, HH:mm').format(last)}',
    ].join(' · ');
    Widget chip(String text) => Container(
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outline),
        borderRadius: BorderRadius.circular(Dt.rPill),
      ),
      child: Text(text, style: theme.textTheme.labelSmall),
    );
    return Opacity(
      opacity: user.active ? 1 : 0.55,
      child: InkWell(
        onTap: onEdit,
        borderRadius: BorderRadius.circular(Dt.rSm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              PersonAvatar(
                userId: user.id,
                name: user.fullName,
                size: 32,
                tooltip: 'Profile',
                onTap: () => showPersonProfile(context, ref, user.id),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      runSpacing: 4,
                      children: [
                        Text(
                          user.fullName,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (isMe) chip('You'),
                        if (!user.active) chip('Switched off'),
                        if (user.locked) chip('Locked for now'),
                        if (user.active && user.lastSignIn == null)
                          chip('Not signed in yet')
                        else if (user.active && user.mustChange)
                          chip('Temporary password'),
                        // Their welcome checklist, once it's started.
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: OnboardingProgressChip(user.id),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(details, style: muted),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                key: ValueKey('user-menu-${user.username}'),
                tooltip: 'Account options',
                onSelected: (v) => switch (v) {
                  'edit' => onEdit(),
                  'profile' => showPersonProfile(context, ref, user.id),
                  'sign-ins' => showUserSignIns(context, user),
                  'reset' => onReset(),
                  'off' => onActive(false),
                  'on' => onActive(true),
                  'hand-over' => onHandOver(),
                  'delete' => onDelete(),
                  _ => null,
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    height: Dt.menuRow,
                    value: 'edit',
                    child: TrText('Edit'),
                  ),
                  const PopupMenuItem(
                    height: Dt.menuRow,
                    value: 'profile',
                    child: Text('Profile'),
                  ),
                  const PopupMenuItem(
                    height: Dt.menuRow,
                    value: 'sign-ins',
                    child: Text('Sign-ins and devices'),
                  ),
                  // Their own: Your account › Change password instead
                  // (a reset signs this device out mid-way).
                  if (!isMe)
                    const PopupMenuItem(
                      height: Dt.menuRow,
                      value: 'reset',
                      child: Text('Reset password'),
                    ),
                  const PopupMenuItem(
                    height: Dt.menuRow,
                    value: 'hand-over',
                    child: Text('Hand over work…'),
                  ),
                  if (!isMe)
                    PopupMenuItem(
                      height: Dt.menuRow,
                      value: user.active ? 'off' : 'on',
                      child: Text(
                        user.active ? 'Switch off account' : 'Switch back on',
                      ),
                    ),
                  if (!isMe)
                    PopupMenuItem(
                      height: Dt.menuRow,
                      value: 'delete',
                      child: Text(
                        'Delete account…',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
                icon: const Icon(AppIcons.more, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Add or edit one account. Returns the saved account, with the temporary
/// password for a new one.
class _UserDialog extends ConsumerStatefulWidget {
  const _UserDialog({
    required this.user,
    required this.existing,
    required this.departments,
    this.roles,
  });

  final AppUser? user;
  final List<AppUser> existing;
  final List<Department> departments;

  /// The named roles to choose from (null: roles aren't set up online).
  final List<AccountRole>? roles;

  @override
  ConsumerState<_UserDialog> createState() => _UserDialogState();
}

class _UserDialogState extends ConsumerState<_UserDialog> {
  late final _name = TextEditingController(text: widget.user?.fullName);
  late final _username = TextEditingController(text: widget.user?.username);
  late final _password = TextEditingController(
    text: widget.user == null ? generateTemporaryPassword() : '',
  );
  late UserRole _role = widget.user?.role ?? UserRole.team;
  late int? _staffId = widget.user?.staffId;
  late int? _departmentId = widget.user?.departmentId;
  late ReportAccess _access =
      widget.user?.reportAccess ?? ReportAccess.employee;
  late bool _usernameEdited = widget.user != null;

  /// The pages this account opens (null: every page its role allows).
  late Set<String>? _pages = widget.user?.pages;

  /// The Overview cards this account gets ('myDay', 'department').
  late Set<String> _cards = {...?widget.user?.cards};

  /// Sees Revenue › All transactions and links them to tasks (for levels
  /// that don't see revenue).
  late bool _transactions = widget.user?.seesTransactions ?? false;

  /// The actions taken away from this account (none for admins).
  late Set<String> _blocked = {...?widget.user?.blocked};

  /// Only the actions shown for this level count.
  Set<String> get _effectiveBlocked => _role == UserRole.admin
      ? const {}
      : {
          for (final a in ActionRightsField.shownFor(
            _role,
            seesMoney: _transactions,
          ))
            if (_blocked.contains(a.code)) a.code,
        };

  /// The named role picked (or the account's own); it only counts while
  /// the settings below are still exactly its ([_namedRole]).
  late int? _roleId = widget.user?.roleId;
  bool _busy = false;
  String? _error;

  bool get _isNew => widget.user == null;

  /// The named role these settings are, if they still match it.
  AccountRole? get _namedRole {
    final role = widget.roles?.where((r) => r.id == _roleId).firstOrNull;
    if (role == null) return null;
    return role.matches(
          role: _role,
          access: _access,
          pages: _effectivePages,
          cards: _cards,
          blocked: _effectiveBlocked,
        )
        ? role
        : null;
  }

  /// Picking a named role sets everything it gives.
  void _pickRole(AccountRole r) => setState(() {
    _roleId = r.id;
    _role = r.base;
    _access = r.reportAccess;
    _pages = r.pages == null ? null : {...r.pages!};
    _cards = {...r.cards};
    _blocked = {...r.blocked};
  });

  /// The account once saved here (a later page-access step may still fail).
  AppUser? _saved;

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Iterable<String> get _taken => widget.existing
      .where((u) => u.id != widget.user?.id)
      .map((u) => u.username);

  void _nameChanged(String name) {
    if (_usernameEdited) return;
    _username.text = AppUser.suggestUsername(name, taken: _taken);
  }

  /// Linking a staff member fills in their name (and a username from it).
  /// Switching to someone else replaces a name that came from the previous
  /// staff member; a name typed by hand is kept.
  void _pickStaff(int? id, List<Staff> staff) {
    final previous = staff.where((s) => s.id == _staffId).firstOrNull;
    setState(() => _staffId = id);
    final person = staff.where((s) => s.id == id).firstOrNull;
    if (person == null) return;
    final typed = _name.text.trim();
    final fromStaff = typed.isEmpty || typed == previous?.name.trim();
    if (!fromStaff) return;
    _name.text = person.name;
    // A username suggested from the old name follows the new one.
    if (_usernameEdited &&
        _isNew &&
        previous != null &&
        _username.text ==
            AppUser.suggestUsername(previous.name, taken: _taken)) {
      _usernameEdited = false;
    }
    _nameChanged(person.name);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final username = _username.text.trim().toLowerCase();
    String? error;
    if (name.isEmpty) {
      error = 'Enter the person’s name.';
    } else if (!AppUser.usernamePattern.hasMatch(username)) {
      error =
          'Usernames are 3 to 32 characters: lower case letters, numbers, '
          'dots, dashes or underscores, starting and ending with a letter '
          'or number.';
    } else if (_taken.contains(username)) {
      error = 'Someone already has that username.';
    } else if (_access == ReportAccess.head && _departmentId == null) {
      error =
          'Choose the department they head, or set Report access to '
          'Employee.';
    } else if (_isNew && _password.text.length < AppUser.minPasswordLength) {
      error =
          'The temporary password needs at least '
          '${AppUser.minPasswordLength} characters.';
    }
    setState(() => _error = error);
    if (error != null || _busy) return;
    setState(() => _busy = true);
    try {
      final saved = await ref
          .read(cloudSyncProvider.notifier)
          .saveUser(
            id: _saved?.id ?? widget.user?.id,
            username: username,
            fullName: name,
            role: _role,
            staffId: _staffId,
            departmentId: _departmentId,
            reportAccess: _access,
            active: widget.user?.active ?? true,
            password: _isNew && _saved == null ? _password.text : null,
          );
      // Saved now: saving again updates this account, never adds another.
      _saved = saved;
      // "See all transactions" isn't part of a role: saved on its own.
      // Null when that failed (the error is shown).
      Future<AppUser?> withTransactions(AppUser result) async {
        if (_transactions == result.seesTransactions) return result;
        try {
          return await ref
              .read(cloudSyncProvider.notifier)
              .setUserTransactions(saved.id, _transactions);
        } catch (e) {
          if (!mounted) return null;
          setState(() {
            _busy = false;
            _error =
                'The account was saved, but not whether it sees all '
                'transactions (${describeAccountError(e)}). Press Save to '
                'try again.';
          });
          return null;
        }
      }

      final role = _namedRole;
      if (role != null) {
        // The role sets the pages and cards (the server applies it).
        AppUser result;
        try {
          result = await ref
              .read(cloudSyncProvider.notifier)
              .setUserRole(saved.id, role.id);
        } catch (e) {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error =
                'The account was saved, but not its role '
                '(${describeAccountError(e)}). Press Save to try again.';
          });
          return;
        }
        final done = await withTransactions(result);
        if (done == null || !mounted) return;
        Navigator.of(context)
            .pop((user: done, password: _isNew ? _password.text : null));
        return;
      }
      final pages = _effectivePages;
      var result = saved;
      if (saved.roleId != null) {
        // Settings of their own now: the role's name no longer fits.
        try {
          result = await ref
              .read(cloudSyncProvider.notifier)
              .setUserRole(saved.id, null);
        } catch (e) {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error =
                'The account was saved, but it still shows its old role '
                '(${describeAccountError(e)}). Press Save to try again.';
          });
          return;
        }
      }
      if (!_samePages(pages, saved.pages)) {
        try {
          result = await ref
              .read(cloudSyncProvider.notifier)
              .setUserPages(saved.id, pages);
        } catch (e) {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error =
                'The account was saved, but its page access wasn’t '
                '(${describeAccountError(e)}). Press Save to try again.';
          });
          return;
        }
      }
      if (!_samePages(_cards, result.cards)) {
        try {
          result = await ref
              .read(cloudSyncProvider.notifier)
              .setUserCards(saved.id, _cards);
        } catch (e) {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error =
                'The account was saved, but its Overview cards weren’t '
                '(${describeAccountError(e)}). Press Save to try again.';
          });
          return;
        }
      }
      final blocked = _effectiveBlocked;
      if (!_samePages(blocked, result.blocked)) {
        try {
          result = await ref
              .read(cloudSyncProvider.notifier)
              .setUserActions(saved.id, blocked);
        } catch (e) {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error =
                'The account was saved, but not the actions taken away '
                '(${describeAccountError(e)}). Press Save to try again.';
          });
          return;
        }
      }
      final done = await withTransactions(result);
      if (done == null || !mounted) return;
      Navigator.of(context)
          .pop((user: done, password: _isNew ? _password.text : null));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeAccountError(e);
      });
    }
  }

  /// Closes, handing back the account if it was already saved online.
  void _close() {
    final saved = _saved;
    Navigator.of(context).pop(
      saved == null
          ? null
          : (user: saved, password: _isNew ? _password.text : null),
    );
  }

  /// The page list to save: null when every page the role allows is on.
  /// Nothing left (e.g. after a role change) stays "nothing", never "all".
  Set<String>? get _effectivePages {
    final pages = _pages;
    if (pages == null) return null;
    final allowed = {for (final p in pagesForRole(_role)) p.$1};
    final kept = pages.intersection(allowed);
    return kept.length == allowed.length ? null : kept;
  }

  static bool _samePages(Set<String>? a, Set<String>? b) =>
      (a == null && b == null) ||
      (a != null && b != null && a.length == b.length && a.containsAll(b));

  Widget _transactionsAccess(ThemeData theme, TextStyle? muted) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 14),
      TrText('Revenue', style: microLabel(theme)),
      SwitchListTile(
        key: const ValueKey('user-transactions'),
        contentPadding: EdgeInsets.zero,
        title: const Text('See all transactions'),
        subtitle: Text(
          'Revenue › All transactions, read only, and linking them to '
          'tasks. Not the day’s entry, Insights or the change log.',
          style: muted,
        ),
        value: _transactions,
        onChanged: _busy ? null : (v) => setState(() => _transactions = v),
      ),
    ],
  );

  Widget _overviewCards(ThemeData theme, TextStyle? muted) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 14),
      Text('Overview cards', style: microLabel(theme)),
      const SizedBox(height: 6),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final (id, label) in overviewCardChoices)
            FilterChip(
              key: ValueKey('card-$id'),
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
      const SizedBox(height: 4),
      Text(
        'Department: their department’s reports, open and overdue tasks '
        'and students (needs a department). Everyone has My day and Team '
        'activity, and chooses what shows with Customise.',
        style: muted,
      ),
    ],
  );

  Widget _pageAccess(ThemeData theme, TextStyle? muted) {
    final options = pagesForRole(_role);
    final on = _pages ?? {for (final p in options) p.$1};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 14),
        Text('Page access', style: microLabel(theme)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (name, label) in options)
              FilterChip(
                key: ValueKey('page-$name'),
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
              ? 'Every page the ${_role.label} level allows.'
              : 'Only the pages ticked. The role still decides what can be '
                    'changed.',
          style: muted,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
    );
    final staff = ref.watch(staffListProvider);
    final staffChoices = [
      for (final s in staff)
        if (s.active || s.id == _staffId) s,
    ];
    final named = _namedRole;
    final roleNote = widget.user != null && widget.user!.role != _role
        ? ' A new role signs them out, so it takes effect at once.'
        : '';
    // Already saved online (a later step failed): closing still hands
    // the account back, so the list and its password show.
    return PopScope(
      canPop: _saved == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _close();
      },
      child: AppDialog(
        title: Text(_isNew ? 'Add user' : 'Edit ${widget.user!.fullName}'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            // Room for the first field's floating label.
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppField(
                  'Staff member',
                  optional: true,
                  child: AppSelect<int?>(
                    key: const ValueKey('user-staff'),
                    value: _staffId,
                    isExpanded: true,
                    decoration: const InputDecoration(),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Not linked to a staff member'),
                      ),
                      for (final s in staffChoices)
                        DropdownMenuItem<int?>(
                          value: s.id,
                          child: Text(s.name),
                        ),
                    ],
                    onChanged: _busy ? null : (v) => _pickStaff(v, staff),
                  ),
                ),
                const SizedBox(height: 10),
                AppField(
                  'Full name',
                  child: TextField(
                    key: const ValueKey('user-name'),
                    controller: _name,
                    textInputAction: TextInputAction.next,
                    autofocus: _isNew,
                    enabled: !_busy,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(),
                    onChanged: _nameChanged,
                  ),
                ),
                const SizedBox(height: 10),
                AppField(
                  'Username',
                  child: TextField(
                    key: const ValueKey('user-username'),
                    controller: _username,
                    enabled: !_busy,
                    autocorrect: false,
                    inputFormatters: [
                      TextInputFormatter.withFunction(
                        (old, value) =>
                            value.copyWith(text: value.text.toLowerCase()),
                      ),
                    ],
                    onChanged: (_) => _usernameEdited = true,
                    decoration: const InputDecoration(
                      helperText:
                          'What they type to sign in, e.g. mary.wanjiku',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                AppField(
                  'Role',
                  child: AppSelect<String>(
                    key: const ValueKey('user-role'),
                    value: named == null
                        ? 'level:${_role.name}'
                        : 'role:${named.id}',
                    isExpanded: true,
                    decoration: const InputDecoration(),
                    items: [
                      // The admin's named roles first, then the access levels.
                      for (final r in widget.roles ?? const <AccountRole>[])
                        DropdownMenuItem(
                          value: 'role:${r.id}',
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  r.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(r.base.label, style: muted),
                            ],
                          ),
                        ),
                      for (final r in UserRole.values)
                        DropdownMenuItem(
                          value: 'level:${r.name}',
                          child: Text(r.label),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (v) {
                            if (v == null) return;
                            if (v.startsWith('role:')) {
                              final id = int.parse(v.substring(5));
                              final r = widget.roles!.firstWhere(
                                (r) => r.id == id,
                              );
                              _pickRole(r);
                            } else {
                              final level = UserRole.values.byName(
                                v.substring(6),
                              );
                              setState(() {
                                _roleId = null;
                                _role = level;
                              });
                            }
                          },
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  named == null
                      ? '${_role.summary}.$roleNote'
                      : '${describeRole(named)}. Changing the report access, '
                            'pages, cards or actions below makes these '
                            'settings their own.$roleNote',
                  key: const ValueKey('user-role-note'),
                  style: muted,
                ),
                _pageAccess(theme, muted),
                if (!_role.seesRevenue) _transactionsAccess(theme, muted),
                _overviewCards(theme, muted),
                ActionRightsField(
                  key: const ValueKey('user-actions'),
                  keyPrefix: 'user-action',
                  level: _role,
                  seesMoney: _transactions,
                  blocked: _effectiveBlocked,
                  onChanged: _busy ? null : (v) => setState(() => _blocked = v),
                ),
                if (widget.departments.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text('Daily reports', style: microLabel(theme)),
                  const SizedBox(height: 4),
                  AppField(
                    'Department',
                    child: AppSelect<int?>(
                      key: const ValueKey('user-department'),
                      value: _departmentId,
                      isExpanded: true,
                      decoration: const InputDecoration(),
                      items: [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text('No department'),
                        ),
                        for (final d in widget.departments)
                          if (d.active || d.id == _departmentId)
                            DropdownMenuItem<int?>(
                              value: d.id,
                              child: Text(d.name),
                            ),
                      ],
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _departmentId = v),
                    ),
                  ),
                  const SizedBox(height: 10),
                  AppField(
                    'Report access',
                    child: AppSelect<ReportAccess>(
                      key: const ValueKey('user-access'),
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
                    _role == UserRole.admin || _role == UserRole.director
                        ? '${_role.label}s always see every department.'
                        : '${_access.summary}.',
                    style: muted,
                  ),
                ],
                if (_isNew) ...[
                  const SizedBox(height: 10),
                  AppField(
                    'Temporary password',
                    child: TextField(
                      key: const ValueKey('user-password'),
                      controller: _password,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _busy ? null : _save(),
                      enabled: !_busy,
                      autocorrect: false,
                      decoration: InputDecoration(
                        helperText: 'They choose their own at first sign-in.',
                        suffixIcon: IconButton(
                          tooltip: 'Make another',
                          icon: const Icon(Icons.casino_outlined, size: 18),
                          onPressed: () => setState(
                            () => _password.text = generateTemporaryPassword(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    key: const ValueKey('user-error'),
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
          DismissButton('Cancel', onPressed: _busy ? null : _close),
          FilledButton(
            key: const ValueKey('user-save'),
            onPressed: _busy ? null : _save,
            child: WorkingWords(
              _busy,
              Text(_isNew ? 'Create account' : 'Save'),
            ),
          ),
        ],
      ),
    );
  }
}

/// The Overview cards an admin can give an account, as (id, label).
/// (Everyone has My day now; they choose whether it shows.)
const overviewCardChoices = [('department', 'Department')];

/// The pages an account with [role] can be given, as (AppTab name, label),
/// in menu order.
List<(String, String)> pagesForRole(UserRole role) => [
  ('dailyReports', 'Tasks'),
  ('todo', 'To-do'),
  if (role.canEdit) ('week', 'Tracker'),
  ('history', 'Past weeks'),
  ('applications', 'Applications'),
  ('students', 'Students'),
  if (role.seesRevenue) ('revenue', 'Revenue'),
  ('home', 'Overview'),
  ('reports', 'Reports'),
  ('news', 'News'),
  ('staff', 'Staff'),
  // Home, Inbox, Tools and Settings are always open to everyone.
];

/// Shows a username and temporary password once, to pass on in person.
Future<void> _showCredentials(
  BuildContext context, {
  required String title,
  required AppUser user,
  required String password,
}) {
  final text = 'Username: ${user.username}\nTemporary password: $password';
  return showAppDialog<void>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return AppDialog(
        title: Text(title),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Give these to ${user.fullName}. They’ll choose their own '
                'password when they sign in. This is the only time the '
                'temporary password is shown.',
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(Dt.rMd),
                ),
                child: SelectableText(
                  text,
                  key: const ValueKey('credentials'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
            icon: const Icon(Icons.copy, size: 16),
            label: const TrText('Copy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const TrText('Done'),
          ),
        ],
      );
    },
  );
}

/// A temporary password that's easy to read out and type: no 0/O or 1/l.
String generateTemporaryPassword() {
  const alphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  final random = Random.secure();
  return List.generate(
    4,
    (_) => List.generate(
      4,
      (_) => alphabet[random.nextInt(alphabet.length)],
    ).join(),
  ).join('-');
}

/// A short, plain message for an account action that didn't work.
String describeAccountError(Object e) {
  ErrorReporter.shown('users', e);
  if (e is! CloudException) {
    return 'Couldn’t reach the online database. Check the connection and '
        'try again.';
  }
  return switch (e.code) {
    'username_taken' => 'Someone already has that username.',
    'bad_username' =>
      'That username isn’t allowed: use 3 to 32 lower case letters, numbers, '
          'dots, dashes or underscores.',
    'bad_name' => 'Enter the person’s name.',
    'password_too_short' =>
      'Passwords need at least ${AppUser.minPasswordLength} characters.',
    'last_admin' => 'There must always be at least one admin who can sign in.',
    'own_account' =>
      'You can’t switch off or delete your own account, or remove your own '
          'admin role. Ask another admin.',
    'unknown_user' => 'That account no longer exists.',
    'role_name_taken' => 'There’s already a role called that.',
    'bad_role_name' => 'Give the role a name of up to 40 characters.',
    'unknown_role' => 'That role no longer exists.',
    'not_confirmed' => notConfirmedText,
    // A role function the online database doesn't have yet.
    'PGRST202' => 'Roles aren’t set up online yet.',
    'not_signed_in' =>
      'Only an admin can manage accounts, and your sign-in may have ended. '
          'Sign out and in again.',
    _ => 'That didn’t work. Try again in a minute.',
  };
}

/// The Users list's filters.
enum _UserFilter {
  all('Everyone'),
  waiting('Not signed in yet'),
  off('Switched off');

  const _UserFilter(this.label);
  final String label;
}

/// Picks who gets a first temporary password (everyone ticked to start).
class _SetUpDialog extends StatefulWidget {
  const _SetUpDialog({required this.people});
  final List<AppUser> people;

  @override
  State<_SetUpDialog> createState() => _SetUpDialogState();
}

class _SetUpDialogState extends State<_SetUpDialog> {
  late final _chosen = {for (final u in widget.people) u.id};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
    );
    final all = _chosen.length == widget.people.length;
    return AppDialog(
      title: const Text('Give first passwords'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Each person ticked gets a new temporary password, shown once '
              'on the next screen to pass on. They choose their own when '
              'they first sign in. Any temporary password they were given '
              'before stops working.',
              style: muted,
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const ValueKey('setup-all'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(all ? 'Untick everyone' : 'Tick everyone'),
              value: all,
              onChanged: (v) => setState(() {
                _chosen.clear();
                if (v == true) _chosen.addAll(widget.people.map((u) => u.id));
              }),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final u in widget.people)
                    CheckboxListTile(
                      key: ValueKey('setup-${u.id}'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(u.fullName),
                      subtitle: Text('@${u.username}'),
                      value: _chosen.contains(u.id),
                      onChanged: (v) => setState(
                        () => v == true
                            ? _chosen.add(u.id)
                            : _chosen.remove(u.id),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('setup-confirm'),
          onPressed: _chosen.isEmpty
              ? null
              : () => Navigator.pop(context, [
                  for (final u in widget.people)
                    if (_chosen.contains(u.id)) u,
                ]),
          child: Text(
            'Make ${_chosen.length} password${_chosen.length == 1 ? '' : 's'}',
          ),
        ),
      ],
    );
  }
}

/// Everyone's username and temporary password, once, to pass on.
class _CredentialsList extends StatelessWidget {
  const _CredentialsList({required this.made, required this.failed});
  final List<(AppUser, String)> made;
  final List<String> failed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = [
      for (final (u, p) in made) '${u.fullName}: ${u.username} / $p',
    ].join('\n');
    return AppDialog(
      title: Text(
        made.isEmpty
            ? 'No passwords were made'
            : '${made.length} password${made.length == 1 ? '' : 's'} ready',
      ),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (made.isNotEmpty) ...[
              const Text(
                'Give each person their username and temporary password. '
                'This is the only time they’re shown: copy them now.',
              ),
              const SizedBox(height: 12),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(Dt.rMd),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      text,
                      key: const ValueKey('setup-credentials'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                        height: 1.6,
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (failed.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Not done: ${failed.join('; ')}',
                key: const ValueKey('setup-failed'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (made.isNotEmpty)
          TextButton.icon(
            key: const ValueKey('setup-copy'),
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Copy all'),
          ),
        FilledButton(
          key: const ValueKey('setup-done'),
          onPressed: () => Navigator.pop(context),
          child: const TrText('Done'),
        ),
      ],
    );
  }
}

/// Accounts not yet linked to a Weekly tracker name, paired with the one
/// active tracker name that has the same first name ("Tori Wanjiku" and
/// "Tori"). A first name shared by two accounts or two names is left out:
/// the admin links those by hand.
List<(AppUser, Staff)> staffLinkSuggestions(
  List<AppUser> users,
  List<Staff> staff,
) {
  String first(String name) =>
      name.trim().split(RegExp(r'\s+')).first.toLowerCase();
  final linked = {for (final u in users) ?u.staffId};
  final open = [
    for (final s in staff)
      if (s.active && !linked.contains(s.id) && s.name.trim().isNotEmpty) s,
  ];
  final unlinked = [
    for (final u in users)
      if (u.active && u.staffId == null && u.fullName.trim().isNotEmpty) u,
  ];
  final staffBy = <String, List<Staff>>{};
  for (final s in open) {
    staffBy.putIfAbsent(first(s.name), () => []).add(s);
  }
  final usersBy = <String, List<AppUser>>{};
  for (final u in unlinked) {
    usersBy.putIfAbsent(first(u.fullName), () => []).add(u);
  }
  return [
    for (final e in usersBy.entries)
      if (e.value.length == 1 && staffBy[e.key]?.length == 1)
        (e.value.single, staffBy[e.key]!.single),
  ]..sort((a, b) => a.$1.fullName.compareTo(b.$1.fullName));
}

class _StaffLinksDialog extends StatefulWidget {
  const _StaffLinksDialog({required this.links});
  final List<(AppUser, Staff)> links;

  @override
  State<_StaffLinksDialog> createState() => _StaffLinksDialogState();
}

class _StaffLinksDialogState extends State<_StaffLinksDialog> {
  late final _on = {for (final l in widget.links) l.$1.id};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppDialog(
      title: const Text('Link accounts to tracker names'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Matched by first name. Untick any that aren’t the same '
                'person. A linked person sees their own row marked “You” in '
                'the tracker, and their own numbers on Overview.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              for (final (u, s) in widget.links)
                CheckboxListTile(
                  key: ValueKey('staff-link-${u.username}'),
                  contentPadding: EdgeInsets.zero,
                  value: _on.contains(u.id),
                  onChanged: (v) => setState(
                    () => v == true ? _on.add(u.id) : _on.remove(u.id),
                  ),
                  title: Text('${u.fullName} (${u.username})'),
                  subtitle: Text('On the tracker: ${s.name}'),
                ),
            ],
          ),
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('staff-links-save'),
          onPressed: _on.isEmpty
              ? null
              : () => Navigator.pop(context, [
                  for (final l in widget.links)
                    if (_on.contains(l.$1.id)) l,
                ]),
          child: Text(_on.length == 1 ? 'Link 1' : 'Link ${_on.length}'),
        ),
      ],
    );
  }
}
