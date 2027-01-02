part of 'app_insights_screen.dart';

/// What a line of the check-up says, and where it's put right.
({String title, String text, String? action, String? setting}) _checkWords(
  SafetyCheck k,
) {
  final good = k.state == CheckState.good;
  final who = k.names.join(', ');
  return switch (k.key) {
    'authenticator' => (
      title: good
          ? 'Every admin has an authenticator'
          : '${k.n} of ${k.of} admins have no authenticator',
      text: good
          ? 'A stolen password alone opens no admin account.'
          : '$who. With only a password, whoever learns it can see and '
                'change everything. Each sets it up under Settings › You.',
      action: 'Set up mine',
      setting: 'authenticator',
    ),
    'authenticator_rule' => (
      title: good
          ? 'New admins must set one up too'
          : 'An authenticator isn’t required yet',
      text: good
          ? 'Nobody works as an admin without one.'
          : 'Switch on the rule, so that a new admin can’t go without.',
      action: 'Open the rules',
      setting: 'sign-in-rules',
    ),
    'recovery' => (
      title: good ? 'Recovery codes are in hand' : 'Few recovery codes left',
      text: good
          ? 'Each admin can still get in when a phone is lost.'
          : '$who. Make new ones and keep them on paper.',
      action: 'Make new ones',
      setting: 'authenticator',
    ),
    'admins' => (
      title: many(k.n, 'admin'),
      text: good
          ? 'Enough to help each other, few enough to watch.'
          : k.n < 2
          ? 'If this one is locked out, nobody can help. Make one more '
                'person an admin.'
          : 'Admins see and change everything. Most people can do their '
                'work with less.',
      action: 'See accounts',
      setting: 'users',
    ),
    'new_devices' => (
      title: k.n > 0
          ? '${many(k.n, 'device')} wait${k.n == 1 ? 's' : ''} to be let in'
          : good
          ? 'New devices wait for an admin'
          : 'Anyone with a password can use any device',
      text: k.n > 0
          ? 'Ask the person whether it’s theirs before you let it in.'
          : good
          ? 'A stolen password doesn’t work on someone else’s computer.'
          : 'Switch on approval: a new device then waits until an admin '
                'lets it in. Those in use now go on working.',
      action: 'Open the rules',
      setting: 'sign-in-rules',
    ),
    'oldest_version' => (
      title: good
          ? 'Versions before ${k.version} are kept out'
          : 'Any old version may still sign in',
      text: good
          ? 'Old versions, with mistakes that are fixed by now, are told to '
                'update.'
          : 'Choose the oldest version you allow, once everyone has updated.',
      action: 'Open the rules',
      setting: 'sign-in-rules',
    ),
    'given_passwords' => (
      title: good
          ? 'Everyone chose their own password'
          : '${many(k.n, 'person', 'people')} still on the password they were '
                'given',
      text: good
          ? 'Nobody else knows them.'
          : '$who. They choose their own the first time they sign in; switch '
                'the account off if they won’t.',
      action: 'See accounts',
      setting: 'users',
    ),
    'unused' => (
      title: good
          ? 'Every account is in use'
          : '${many(k.n, 'account')} not used for 60 days',
      text: good
          ? 'No forgotten accounts someone else could use.'
          : '$who. Switch off what isn’t needed: it can be switched on again.',
      action: 'See accounts',
      setting: 'users',
    ),
    'private_columns' => (
      title: good
          ? 'Private columns are marked'
          : '${many(k.n, 'column')} look${k.n == 1 ? 's' : ''} private, and '
                'everyone in the table sees '
                '${k.n == 1 ? 'it' : 'them'}',
      text: good
          ? 'Passport numbers and the like show only to full editors.'
          : '$who${k.n > k.names.length ? ' and ${k.n - k.names.length} more' : ''}. '
                'In the table, open the column’s menu and mark it as private.',
      action: 'Open tables',
      setting: null,
    ),
    'activity_log' => (
      title: good
          ? 'The activity log is untouched'
          : 'The activity log was changed from outside',
      text: good
          ? 'It is sealed every hour and checked each night.'
          : 'Someone with the database’s own password changed or deleted '
                'lines. Change that password today (docs/database-safety.md).',
      action: null,
      setting: null,
    ),
    'backup' => (
      title: k.at == null
          ? 'No nightly backup yet'
          : good
          ? 'Backed up ${_whenSeen(k.at!)}'
          : 'The last backup is from ${_whenSeen(k.at!)}',
      text: good
          ? 'A locked copy of everything is kept away from the database.'
          : 'A copy of everything should be made every night. See what '
                'happened.',
      action: 'Open backups',
      setting: 'online-backup',
    ),
    _ => (title: k.key, text: '', action: null, setting: null),
  };
}

/// How safe things are, what was unusual, who opened what, and someone
/// leaving.
class _Security extends ConsumerWidget {
  const _Security();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asked = ref.watch(safetyProvider);
    final s = asked.value;
    if (s == null) {
      return asked.hasError
          ? _Failed(asked.error!, () => ref.refresh(safetyProvider.future))
          : const _Loading();
    }
    return LayoutBuilder(
      builder: (context, box) {
        final two = box.maxWidth >= 860;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SideBySide(
              two: two,
              children: [
                _CheckUp(s),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Alerts(s),
                    const SizedBox(height: Dt.s16),
                    const _Leaving(),
                  ],
                ),
              ],
            ),
            const SizedBox(height: Dt.s16),
            const _Opened(),
          ],
        );
      },
    );
  }
}

class _CheckUp extends ConsumerStatefulWidget {
  const _CheckUp(this.s);

  final SafetyOverview s;

  @override
  ConsumerState<_CheckUp> createState() => _CheckUpState();
}

class _CheckUpState extends ConsumerState<_CheckUp> {
  bool _good = false;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final theme = Theme.of(context);
    final s = widget.s;
    final sorted = [...s.checks]..sort((a, b) => b.state.index - a.state.index);
    final todo = [
      for (final k in sorted)
        if (k.state != CheckState.good) k,
    ];
    final good = [
      for (final k in sorted)
        if (k.state == CheckState.good) k,
    ];
    Color mark(CheckState s) => switch (s) {
      CheckState.good => c.tone(Tone.green).solid,
      CheckState.look => c.tone(Tone.amber).solid,
      CheckState.bad => c.tone(Tone.red).solid,
    };
    Widget line(SafetyCheck k) {
      final w = _checkWords(k);
      return Padding(
        key: ValueKey('check-${k.key}'),
        padding: const EdgeInsets.symmetric(
          horizontal: Dt.s20,
          vertical: Dt.s12,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              switch (k.state) {
                CheckState.good => Icons.check_circle_outline,
                CheckState.look => Icons.info_outline,
                CheckState.bad => Icons.error_outline,
              },
              size: 20,
              color: mark(k.state),
            ),
            const SizedBox(width: Dt.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    w.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: Dt.s2),
                  Text(w.text, style: theme.textTheme.bodySmall),
                  if (k.state != CheckState.good && w.action != null) ...[
                    const SizedBox(height: Dt.s8),
                    AppButton(
                      w.action!,
                      key: ValueKey('check-do-${k.key}'),
                      size: ButtonSize.small,
                      onPressed: () => w.setting == null
                          ? ref.read(navTabProvider.notifier).set(AppTab.tables)
                          : _openSetting(ref, w.setting!),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    return AppPanel(
      key: const ValueKey('security-checkup'),
      title: todo.isEmpty
          ? 'Everything is in order'
          : '${s.good} of ${s.checks.length} in order',
      subtitle: 'The check-up, made just now',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Dt.s20, Dt.s12, Dt.s20, Dt.s8),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  for (final (i, k) in [...good, ...todo.reversed].indexed) ...[
                    if (i > 0) const SizedBox(width: 2),
                    Expanded(
                      child: Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: mark(k.state),
                          borderRadius: BorderRadius.circular(Dt.rMark),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          AppRows(
            edge: false,
            children: [
              for (final k in todo) line(k),
              if (_good || todo.isEmpty)
                for (final k in good) line(k),
            ],
          ),
          if (todo.isNotEmpty && good.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(Dt.s12, 0, Dt.s12, Dt.s8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: AppButton(
                  _good
                      ? 'Hide what is in order'
                      : 'Show the ${good.length} in order',
                  key: const ValueKey('checkup-good'),
                  kind: ButtonKind.quiet,
                  size: ButtonSize.small,
                  onPressed: () => setState(() => _good = !_good),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Alerts extends ConsumerStatefulWidget {
  const _Alerts(this.s);

  final SafetyOverview s;

  @override
  ConsumerState<_Alerts> createState() => _AlertsState();
}

class _AlertsState extends ConsumerState<_Alerts> {
  bool _all = false;
  static const _few = 6;

  Future<void> _seen(SecurityAlert a, {bool all = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await ref.read(insightsServiceProvider).alertSeen(a.id, all: all);
      container
        ..invalidate(safetyProvider)
        ..invalidate(unseenAlertsProvider);
    } catch (e) {
      reportSnack(messenger, describeAccountError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final theme = Theme.of(context);
    final alerts = widget.s.alerts;
    final shown = _all ? alerts : alerts.take(_few).toList();
    return AppPanel(
      key: const ValueKey('security-alerts'),
      title: 'Unusual activity',
      subtitle: widget.s.unseen == 0
          ? 'You’re told when something happens'
          : '${widget.s.unseen} not looked at yet',
      trailingWidget: widget.s.unseen == 0
          ? null
          : AppButton(
              'All looked at',
              key: const ValueKey('alerts-all-seen'),
              kind: ButtonKind.quiet,
              size: ButtonSize.small,
              onPressed: () => _seen(alerts.first, all: true),
            ),
      child: alerts.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(Dt.s16),
              child: PanelEmpty(
                icon: Icons.verified_user_outlined,
                title: 'Nothing unusual',
                message:
                    'New devices, many wrong passwords or codes, a new admin, '
                    'very large exports and reading far more than usual show '
                    'here.',
              ),
            )
          : Padding(
              padding: const EdgeInsets.only(top: Dt.s8, bottom: Dt.s8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppRows(
                    edge: false,
                    children: [
                      for (final a in shown)
                        Padding(
                          key: ValueKey('alert-${a.id}'),
                          padding: const EdgeInsets.fromLTRB(
                            Dt.s20,
                            Dt.s12,
                            Dt.s12,
                            Dt.s12,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                _alertIcon(a.kind),
                                size: 20,
                                color: a.seen
                                    ? c.textMuted
                                    : c.tone(_alertTone(a.kind)).solid,
                              ),
                              const SizedBox(width: Dt.s12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      a.title,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: a.seen
                                                ? FontWeight.w400
                                                : FontWeight.w600,
                                          ),
                                    ),
                                    if (a.body.isNotEmpty) ...[
                                      const SizedBox(height: Dt.s2),
                                      Text(
                                        a.body,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ],
                                    const SizedBox(height: Dt.s2),
                                    Text(
                                      [
                                        _capital(_whenSeen(a.at)),
                                        if (a.seenBy.isNotEmpty)
                                          'looked at by ${a.seenBy}',
                                      ].join(' · '),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(color: c.textMuted),
                                    ),
                                  ],
                                ),
                              ),
                              if (!a.seen)
                                AppIconButton(
                                  Icons.check,
                                  key: ValueKey('alert-seen-${a.id}'),
                                  name: 'Looked at',
                                  onPressed: () => _seen(a),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  if (alerts.length > _few)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Dt.s12),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: AppButton(
                          _all ? 'Show fewer' : 'Show all ${alerts.length}',
                          key: const ValueKey('alerts-more'),
                          kind: ButtonKind.quiet,
                          size: ButtonSize.small,
                          onPressed: () => setState(() => _all = !_all),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

String _capital(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

IconData _alertIcon(String kind) => switch (kind) {
  'new_device' => Icons.devices_outlined,
  'wrong_passwords' => Icons.password_outlined,
  'wrong_codes' => Icons.pin_outlined,
  'new_admin' => Icons.admin_panel_settings_outlined,
  'large_export' => Icons.file_download_outlined,
  'much_read' => Icons.copy_all_outlined,
  'left' => Icons.logout,
  _ => Icons.gpp_maybe_outlined,
};

Tone _alertTone(String kind) => switch (kind) {
  'wrong_codes' || 'much_read' => Tone.red,
  'left' => Tone.neutral,
  _ => Tone.amber,
};

/// Who opened a client's file or a table, or saved a list as a file.
class _Opened extends ConsumerStatefulWidget {
  const _Opened();

  @override
  ConsumerState<_Opened> createState() => _OpenedState();
}

class _OpenedState extends ConsumerState<_Opened> {
  final _search = TextEditingController();
  Timer? _typing;
  int? _person;
  OpenedKind? _kind;
  List<(int, String)> _people = const [];
  List<OpenedThing> _rows = const [];
  bool _more = false;
  bool _busy = true;
  Object? _error;

  /// Goes up with each question, so a late answer to one before isn't
  /// shown.
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool further = false}) async {
    final turn = ++_turn;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final page = await ref
          .read(insightsServiceProvider)
          .opened(
            person: _person,
            kind: _kind,
            query: _search.text.trim(),
            before: further ? _rows.last.last : null,
          );
      if (!mounted || turn != _turn) return;
      setState(() {
        _people = page.people;
        _rows = [if (further) ..._rows, ...page.rows];
        _more = page.more;
        _busy = false;
      });
    } catch (e) {
      if (!mounted || turn != _turn) return;
      setState(() {
        _error = e;
        _busy = false;
      });
    }
  }

  static const _kinds = {
    OpenedKind.client: ('Clients’ files', Icons.person_outline),
    OpenedKind.table: ('Tables', Icons.table_chart_outlined),
    OpenedKind.export: ('Saved as a file', Icons.file_download_outlined),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final narrowed =
        _person != null || _kind != null || _search.text.trim().isNotEmpty;
    return AppPanel(
      key: const ValueKey('security-opened'),
      title: 'Who opened what',
      subtitle: 'Clients’ files, tables and lists saved as a file, for a year',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Dt.s20, Dt.s12, Dt.s20, Dt.s12),
            child: LayoutBuilder(
              builder: (context, box) {
                final each = math.min(180.0, (box.maxWidth - Dt.s12) / 2);
                return Wrap(
                  spacing: Dt.s12,
                  runSpacing: Dt.s8,
                  children: [
                    SizedBox(
                      width: box.maxWidth < 660 ? box.maxWidth : 280,
                      child: SearchField(
                        key: const ValueKey('opened-search'),
                        controller: _search,
                        hint: 'Search by name',
                        onChanged: (_) {
                          _typing?.cancel();
                          _typing = Timer(
                            const Duration(milliseconds: 350),
                            _load,
                          );
                        },
                      ),
                    ),
                    SizedBox(
                      width: each,
                      child: AppSelect<int?>(
                        key: const ValueKey('opened-person'),
                        isDense: true,
                        isExpanded: true,
                        value: _person,
                        items: [
                          DropdownMenuItem(
                            value: null,
                            child: Text(tr('Everyone')),
                          ),
                          for (final (id, name) in _people)
                            DropdownMenuItem(value: id, child: Text(name)),
                        ],
                        onChanged: (v) {
                          _person = v;
                          _load();
                        },
                      ),
                    ),
                    SizedBox(
                      width: each,
                      child: AppSelect<OpenedKind?>(
                        key: const ValueKey('opened-kind'),
                        isDense: true,
                        isExpanded: true,
                        value: _kind,
                        items: [
                          const DropdownMenuItem(
                            value: null,
                            child: Text('Everything'),
                          ),
                          for (final MapEntry(key: k, value: (name, _))
                              in _kinds.entries)
                            DropdownMenuItem(value: k, child: Text(name)),
                        ],
                        onChanged: (v) {
                          _kind = v;
                          _load();
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(Dt.s20),
              child: LoadFailed(
                describeAccountError(_error!),
                centered: true,
                onRetry: _load,
              ),
            )
          else if (_rows.isEmpty && _busy)
            const Padding(
              padding: EdgeInsets.all(Dt.s20),
              child: Skeleton(lines: 5),
            )
          else if (_rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(Dt.s20),
              child: PanelEmpty(
                icon: Icons.visibility_outlined,
                title: narrowed ? 'Nothing like that' : 'Nothing opened yet',
                message: narrowed
                    ? 'Choose someone else, or search another name.'
                    : 'It begins with version 4.0, on each device.',
              ),
            )
          else
            AppRows(
              edge: false,
              children: [
                for (final o in _rows)
                  AppListRow(
                    key: ValueKey('opened-${o.id}'),
                    leading: PersonFace(o.who),
                    title: switch (o.kind) {
                      OpenedKind.client => '${o.who} opened ${o.name}',
                      OpenedKind.table => '${o.who} opened the table ${o.name}',
                      OpenedKind.export => '${o.who} saved ${o.name}',
                    },
                    second: [
                      _capital(_whenSeen(o.last)),
                      if (o.times > 1) '${o.times} times within the hour',
                      if (o.device.isNotEmpty) o.device.split(' · ').last,
                    ].join(' · '),
                    trailing: [
                      if (o.lines > 0)
                        Text(
                          many(o.lines, 'line'),
                          style: Dt.tab(theme.textTheme.bodySmall!),
                        ),
                      AppTag(switch (o.kind) {
                        OpenedKind.client => 'Client',
                        OpenedKind.table => 'Table',
                        OpenedKind.export => 'File',
                      }, icon: _kinds[o.kind]!.$2),
                    ],
                  ),
              ],
            ),
          if (_more && _rows.isNotEmpty && _error == null)
            Padding(
              padding: const EdgeInsets.all(Dt.s12),
              child: Align(
                child: AppButton(
                  'Show more',
                  key: const ValueKey('opened-more'),
                  kind: ButtonKind.quiet,
                  working: _busy,
                  onPressed: _busy ? null : () => _load(further: true),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Someone stops working here.
class _Leaving extends StatelessWidget {
  const _Leaving();

  @override
  Widget build(BuildContext context) => AppPanel(
    title: 'Someone is leaving',
    subtitle: 'Shut them out everywhere at once, then hand over their work',
    child: Padding(
      padding: const EdgeInsets.fromLTRB(Dt.s20, Dt.s12, Dt.s20, Dt.s16),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: AppButton(
          'Choose who',
          key: const ValueKey('leaver-open'),
          icon: Icons.logout,
          onPressed: () => showAppWindow<void>(
            context: context,
            builder: (_) => const LeaverWindow(),
          ),
        ),
      ),
    ),
  );
}

/// Ends everything of someone who leaves, hands their work to a colleague,
/// and says what is left to do outside the app.
class LeaverWindow extends ConsumerStatefulWidget {
  const LeaverWindow({super.key});

  @override
  ConsumerState<LeaverWindow> createState() => _LeaverWindowState();
}

class _LeaverWindowState extends ConsumerState<LeaverWindow> {
  AppUser? _who;
  ({int signIns, int devices})? _out;
  AppUser? _gaveTo;
  bool _busy = false;
  String? _error;
  final _done = <String>{};

  Future<void> _shutOut() async {
    final who = _who!;
    final sure = await askToDelete(
      context,
      title: 'Shut out ${who.fullName}?',
      what:
          'They are signed out on every device within seconds and can’t '
          'sign in again. Nothing of theirs is deleted, and you can switch '
          'the account on again later.',
      action: 'Shut them out',
      actionKey: const ValueKey('leaver-sure'),
    );
    if (!sure || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      final out = await ref.read(insightsServiceProvider).shutOut(who.id);
      container
        ..invalidate(auditPeopleProvider)
        ..invalidate(safetyProvider)
        ..invalidate(appDevicesProvider);
      if (mounted) setState(() => _out = out);
    } catch (e) {
      if (mounted) setState(() => _error = describeAccountError(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _handOver(List<AppUser> people) async {
    final to = await showHandOver(
      context,
      from: _who!,
      colleagues: [
        for (final p in people)
          if (p.active && p.id != _who!.id) p,
      ],
    );
    if (to != null && mounted) setState(() => _gaveTo = to);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final asked = ref.watch(auditPeopleProvider);
    final me = ref.watch(currentUserProvider)?.id;
    final people = asked.value ?? const <AppUser>[];
    final out = _out;
    final Widget body;
    if (out == null) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (asked.hasError && !asked.hasValue)
            LoadFailed(
              describeAccountError(asked.error!),
              onRetry: () => ref.refresh(auditPeopleProvider.future),
            )
          else
            AppSelect<int?>(
              key: const ValueKey('leaver-who'),
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Who is leaving'),
              value: _who?.id,
              items: [
                for (final p in people)
                  if (p.active && p.id != me)
                    DropdownMenuItem(value: p.id, child: Text(p.fullName)),
              ],
              onChanged: _busy
                  ? null
                  : (id) => setState(
                      () => _who = people.where((p) => p.id == id).firstOrNull,
                    ),
            ),
          const SizedBox(height: Dt.s16),
          Text(
            'They are shut out first: signed out everywhere, no new sign-in, '
            'no notifications. Then their tasks, clients and groups go to a '
            'colleague.',
            style: theme.textTheme.bodySmall,
          ),
          if (_error != null) ...[
            const SizedBox(height: Dt.s12),
            AppNote(title: _error!, tone: Tone.red),
          ],
        ],
      );
    } else {
      Widget step(String key, String title, String text) => CheckboxListTile(
        key: ValueKey('leaver-$key'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: _done.contains(key),
        onChanged: (v) =>
            setState(() => v == true ? _done.add(key) : _done.remove(key)),
        title: Text(title, style: theme.textTheme.bodyMedium),
        subtitle: Text(text, style: theme.textTheme.bodySmall),
      );
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppNote(
            key: const ValueKey('leaver-out'),
            tone: Tone.green,
            icon: Icons.check_circle_outline,
            title: '${_who!.fullName} is shut out',
            text: out.signIns == 0
                ? 'They weren’t signed in anywhere.'
                : 'Signed out in ${many(out.signIns, 'place')}.',
          ),
          const SizedBox(height: Dt.s16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Their work', style: theme.textTheme.titleSmall),
                    Text(
                      _gaveTo == null
                          ? 'Open tasks, clients and groups'
                          : '${_gaveTo!.fullName} has it now',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              AppButton(
                _gaveTo == null ? 'Hand it over' : 'Look again',
                key: const ValueKey('leaver-hand-over'),
                onPressed: people.isEmpty ? null : () => _handOver(people),
              ),
            ],
          ),
          const SizedBox(height: Dt.s16),
          const GroupHeading('Outside the app'),
          const SizedBox(height: Dt.s4),
          // (Ticks to keep your place only; nothing is saved.)
          Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                step(
                  'mail',
                  'Office email',
                  'Change its password, and sign it out everywhere',
                ),
                step(
                  'drive',
                  'Google Drive',
                  'Take them off the office’s folders',
                ),
                step('airtable', 'Airtable', 'Remove them from the workspace'),
                step(
                  'passwords',
                  'Shared passwords',
                  'Change those they knew: portals, WhatsApp, the Wi-Fi',
                ),
                step(
                  'things',
                  'Keys and devices',
                  'Computer, phone, office key',
                ),
              ],
            ),
          ),
        ],
      );
    }
    return AppWindow(
      key: const ValueKey('leaver-window'),
      title: out == null ? 'Someone is leaving' : 'Before they go',
      cancel: out == null ? 'Cancel' : 'Close',
      main: out == null
          ? AppButton(
              'Shut them out',
              key: const ValueKey('leaver-shut'),
              kind: ButtonKind.main,
              working: _busy,
              onPressed: _who == null || _busy ? null : _shutOut,
            )
          : null,
      child: body,
    );
  }
}
