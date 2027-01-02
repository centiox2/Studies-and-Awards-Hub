import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/app_info.dart';
import '../../services/sign_in_safety.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';
import '../auth/authenticator_setup.dart';

void _say(BuildContext context, String what) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(what)));

/// Settings › You, for admins: their own authenticator.
class AuthenticatorPanel extends ConsumerStatefulWidget {
  const AuthenticatorPanel({super.key});

  @override
  ConsumerState<AuthenticatorPanel> createState() => _AuthenticatorPanelState();
}

class _AuthenticatorPanelState extends ConsumerState<AuthenticatorPanel> {
  bool _busy = false;

  void _again() {
    ref.invalidate(codeStateProvider);
    ref.invalidate(signInRulesProvider);
  }

  Future<void> _setUp() async {
    await showAppWindow<void>(
      context: context,
      width: WindowWidth.small,
      barrierDismissible: false,
      builder: (context) => AppWindow(
        key: const ValueKey('authenticator-window'),
        title: 'Your authenticator',
        width: WindowWidth.small,
        child: AuthenticatorSetup(
          leave: 'Not now',
          onLeave: () => Navigator.of(context).pop(),
          onDone: () => Navigator.of(context).pop(),
        ),
      ),
    );
    if (mounted) _again();
  }

  Future<void> _run(Future<void> Function() what) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await what();
      if (mounted) _again();
    } catch (e) {
      if (mounted) _say(context, signInSafetyProblem(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _newCodes() => _run(() async {
    final codes = await ref.read(signInSafetyProvider).newRecoveryCodes();
    if (!mounted) return;
    await showAppWindow<void>(
      context: context,
      width: WindowWidth.small,
      barrierDismissible: false,
      builder: (context) => AppWindow(
        key: const ValueKey('recovery-window'),
        title: 'New recovery codes',
        width: WindowWidth.small,
        child: RecoveryCodes(codes, onKept: () => Navigator.of(context).pop()),
      ),
    );
  });

  Future<void> _off() async {
    final sure = await askToDelete(
      context,
      title: 'Switch off your authenticator?',
      what:
          'Your password alone will let anyone who knows it into an admin '
          'account.',
      action: 'Switch off',
    );
    if (!sure || !mounted) return;
    await _run(ref.read(signInSafetyProvider).switchOff);
  }

  @override
  Widget build(BuildContext context) {
    final asked = ref.watch(codeStateProvider);
    final s = asked.value;
    final Widget body;
    if (s == null) {
      body = asked.hasError && !asked.isLoading
          ? AppNote(
              title: 'Couldn’t load this',
              text: signInSafetyProblem(asked.error!),
              tone: Tone.red,
              action: AppButton(
                'Try again',
                size: ButtonSize.small,
                onPressed: _again,
              ),
            )
          : const Skeleton(lines: 2);
    } else if (!s.on) {
      body = AppNote(
        key: const ValueKey('authenticator-off'),
        title: 'Not set up yet',
        text:
            'An admin account opens everything. With an authenticator, a '
            'stolen password isn’t enough: signing in also needs the code on '
            'your phone.',
        tone: Tone.amber,
        action: AppButton(
          'Set it up',
          key: const ValueKey('authenticator-set-up'),
          kind: ButtonKind.main,
          size: ButtonSize.small,
          onPressed: _setUp,
        ),
      );
    } else {
      final since = s.since;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppNote(
            key: const ValueKey('authenticator-on'),
            title: since == null
                ? 'It’s on'
                : 'On since ${DateFormat('d MMM y').format(since)}',
            text: s.recovery > 3
                ? '${s.recovery} recovery codes left.'
                : s.recovery == 0
                ? 'No recovery codes left. Make new ones, in case you lose '
                      'your phone.'
                : 'Only ${s.recovery} recovery '
                      '${s.recovery == 1 ? 'code' : 'codes'} left. Make new '
                      'ones soon.',
            tone: s.recovery > 3 ? Tone.green : Tone.amber,
            icon: Icons.verified_user_outlined,
          ),
          const SizedBox(height: Dt.s12),
          Wrap(
            spacing: Dt.s8,
            runSpacing: Dt.s8,
            children: [
              AppButton(
                'New recovery codes',
                key: const ValueKey('authenticator-codes'),
                working: _busy,
                onPressed: _newCodes,
              ),
              AppButton(
                'New phone',
                key: const ValueKey('authenticator-move'),
                onPressed: _busy ? null : _setUp,
              ),
              if (!s.needed)
                AppButton(
                  'Switch off',
                  key: const ValueKey('authenticator-switch-off'),
                  kind: ButtonKind.quiet,
                  onPressed: _busy ? null : _off,
                ),
            ],
          ),
        ],
      );
    }
    return AppPanel(
      key: const ValueKey('authenticator-section'),
      title: 'Two-step sign-in',
      icon: Icons.phonelink_lock_outlined,
      subtitle: 'A code from your phone, when you sign in and once a week.',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: body,
      ),
    );
  }
}

/// Settings › People (admins): the office's rules for signing in, devices
/// waiting to be let in, and admins without an authenticator.
class SignInRulesSection extends ConsumerStatefulWidget {
  const SignInRulesSection({super.key});

  @override
  ConsumerState<SignInRulesSection> createState() => _SignInRulesSectionState();
}

class _SignInRulesSectionState extends ConsumerState<SignInRulesSection> {
  /// Which rule is being saved.
  String? _saving;

  Future<void> _save(String what, Map<String, Object?> change) =>
      _run(what, () => ref.read(signInSafetyProvider).saveRules(change));

  Future<void> _run(String what, Future<void> Function() call) async {
    if (_saving != null) return;
    setState(() => _saving = what);
    try {
      await call();
    } catch (e) {
      if (mounted) _say(context, signInSafetyProblem(e));
    }
    if (!mounted) return;
    ref.invalidate(signInRulesProvider);
    ref.invalidate(codeStateProvider);
    setState(() => _saving = null);
  }

  Future<void> _hours(SignInRules r, {required bool from}) async {
    final now = (from ? r.hoursFrom : r.hoursTo)!;
    final at = await showTimePicker(
      context: context,
      initialTime: _time(now),
      helpText: from ? 'Opens at' : 'Closes at',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (at == null || !mounted) return;
    final said =
        '${'${at.hour}'.padLeft(2, '0')}:${'${at.minute}'.padLeft(2, '0')}';
    if (said == (from ? r.hoursTo : r.hoursFrom)) {
      _say(context, 'It can’t open and close at the same time.');
      return;
    }
    await _save('hours', {
      'hours_from': from ? said : r.hoursFrom,
      'hours_to': from ? r.hoursTo : said,
    });
  }

  static TimeOfDay _time(String hhmm) => TimeOfDay(
    hour: int.parse(hhmm.substring(0, 2)),
    minute: int.parse(hhmm.substring(3, 5)),
  );

  Future<void> _version(SignInRules r) async {
    final chosen = await showAppWindow<String>(
      context: context,
      width: WindowWidth.small,
      builder: (_) => _VersionWindow(r.minVersion),
    );
    if (chosen == null || chosen == r.minVersion || !mounted) return;
    await _save('version', {'min_version': chosen});
  }

  Future<void> _reset(({int id, String name, bool code}) admin) async {
    final sure = await askToDelete(
      context,
      title: 'Reset ${admin.name}’s authenticator?',
      what:
          'For a lost phone. They are signed out everywhere and sign in with '
          'their password alone, until they set up a new one. Check that it’s '
          'really them asking.',
      action: 'Reset',
    );
    if (!sure || !mounted) return;
    await _run(
      'admins',
      () => ref.read(signInSafetyProvider).resetFor(admin.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final asked = ref.watch(signInRulesProvider);
    final r = asked.value;
    void again() => ref.invalidate(signInRulesProvider);
    return AppPanel(
      key: const ValueKey('sign-in-rules'),
      title: 'Rules for signing in',
      subtitle:
          'For everyone in the office. Each is off until you switch it on.',
      compactHeader: true,
      trailingWidget: AppIconButton(
        AppIcons.refresh,
        key: const ValueKey('sign-in-rules-refresh'),
        name: 'Refresh',
        small: true,
        onPressed: asked.isLoading ? null : again,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: r != null
            ? _rules(context, r)
            : asked.hasError && !asked.isLoading
            ? AppNote(
                title: 'Couldn’t load this',
                text: signInSafetyProblem(asked.error!),
                tone: Tone.red,
                action: AppButton(
                  'Try again',
                  size: ButtonSize.small,
                  onPressed: again,
                ),
              )
            : const Skeleton(lines: 4),
      ),
    );
  }

  Widget _rules(BuildContext context, SignInRules r) {
    final busy = _saving != null;
    final waiting = [
      for (final d in r.devices)
        if (d.waiting) d,
    ];
    final others = [
      for (final d in r.devices)
        if (!d.waiting) d,
    ];
    final hours = r.hoursFrom != null && r.hoursTo != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (waiting.isNotEmpty) ...[
          GroupHeading('Waiting to be let in', count: waiting.length),
          const SizedBox(height: Dt.s4),
          AppRows(children: [for (final d in waiting) _device(d)]),
          const SizedBox(height: Dt.s16),
        ],
        _Rule(
          key: const ValueKey('rule-admins'),
          title: 'Admins need an authenticator',
          text: r.ownCode || r.adminsNeedCode
              ? 'Every admin sets one up the next time they open S&A Hub.'
              : 'Set up your own first, in Settings › You.',
          on: r.adminsNeedCode,
          onChanged: busy || (!r.ownCode && !r.adminsNeedCode)
              ? null
              : (v) => _save('admins', {'admins_need_code': v}),
        ),
        _Rule(
          key: const ValueKey('rule-devices'),
          title: 'An admin lets new devices in',
          text: r.ownCode || r.approveDevices
              ? 'Devices in use now stay. On a new one, staff wait until an '
                    'admin says yes here.'
              : 'Set up your own authenticator first, in Settings › You.',
          on: r.approveDevices,
          onChanged: busy || (!r.ownCode && !r.approveDevices)
              ? null
              : (v) => _save('devices', {'approve_devices': v}),
        ),
        _Rule(
          key: const ValueKey('rule-hours'),
          title: 'Only at office hours',
          text: 'For staff, in Nairobi time. Admins can always come in.',
          on: hours,
          onChanged: busy
              ? null
              : (v) => _save('hours', {
                  'hours_from': v ? '07:00' : null,
                  'hours_to': v ? '19:00' : null,
                  if (v) 'hours_days': const [1, 2, 3, 4, 5, 6],
                }),
          child: hours ? _hoursLine(r, busy) : null,
        ),
        _Rule(
          key: const ValueKey('rule-version'),
          title: 'Only new enough versions',
          text: r.minVersion.isEmpty
              ? 'Older ones must update before they go on.'
              : '${r.minVersion} or newer. Older ones must update first.',
          on: r.minVersion.isNotEmpty,
          onChanged: busy
              ? null
              : (v) => v ? _version(r) : _save('version', {'min_version': ''}),
          child: r.minVersion.isEmpty
              ? null
              : Align(
                  alignment: Alignment.centerLeft,
                  child: AppButton(
                    'Change the version',
                    size: ButtonSize.small,
                    onPressed: busy ? null : () => _version(r),
                  ),
                ),
        ),
        if (r.admins.isNotEmpty) ...[
          const SizedBox(height: Dt.s8),
          GroupHeading('Admins', count: r.admins.length),
          const SizedBox(height: Dt.s4),
          AppRows(
            children: [
              for (final a in r.admins)
                AppListRow(
                  leading: PersonFace(a.name, size: 28),
                  title: a.name,
                  second: a.code ? 'Has an authenticator' : 'Password only',
                  trailing: [
                    StatusWord(
                      a.code ? 'Two steps' : 'One step',
                      tone: a.code ? Tone.green : Tone.amber,
                    ),
                  ],
                  button: a.code
                      ? AppButton(
                          'Reset',
                          key: ValueKey('reset-code-${a.id}'),
                          size: ButtonSize.small,
                          onPressed: busy ? null : () => _reset(a),
                        )
                      : null,
                ),
            ],
          ),
        ],
        if (others.isNotEmpty) ...[
          const SizedBox(height: Dt.s16),
          GroupHeading('Devices', count: others.length),
          const SizedBox(height: Dt.s4),
          _Few([for (final d in others) _device(d)]),
        ],
      ],
    );
  }

  Widget _hoursLine(SignInRules r, bool busy) => Wrap(
    spacing: Dt.s8,
    runSpacing: Dt.s8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      AppButton(
        'From ${r.hoursFrom}',
        key: const ValueKey('hours-from'),
        size: ButtonSize.small,
        onPressed: busy ? null : () => _hours(r, from: true),
      ),
      AppButton(
        'To ${r.hoursTo}',
        key: const ValueKey('hours-to'),
        size: ButtonSize.small,
        onPressed: busy ? null : () => _hours(r, from: false),
      ),
      for (final (i, day) in const [
        'Mon',
        'Tue',
        'Wed',
        'Thu',
        'Fri',
        'Sat',
        'Sun',
      ].indexed)
        AppChip(
          day,
          key: ValueKey('hours-day-${i + 1}'),
          selected: r.hoursDays.contains(i + 1),
          onTap: busy
              ? null
              : () {
                  final days = {...r.hoursDays};
                  days.contains(i + 1) ? days.remove(i + 1) : days.add(i + 1);
                  if (days.isEmpty) {
                    _say(context, 'Leave at least one day.');
                    return;
                  }
                  _save('hours', {'hours_days': days.toList()..sort()});
                },
        ),
    ],
  );

  Widget _device(SignInDevice d) {
    final busy = _saving != null;
    final seen = d.lastSeen ?? d.firstSeen;
    AppButton button(String label, {required bool letIn}) => AppButton(
      label,
      key: ValueKey('device-${letIn ? 'in' : 'out'}-${d.id}'),
      size: ButtonSize.small,
      kind: letIn && d.waiting ? ButtonKind.main : ButtonKind.second,
      onPressed: busy
          ? null
          : () => _run(
              'device',
              () => ref.read(signInSafetyProvider).decide(d.id, letIn: letIn),
            ),
    );
    return AppListRow(
      leading: PersonFace(d.person, size: 28),
      title: d.person,
      second: [
        if (d.device.isNotEmpty) d.device,
        if (seen != null)
          '${d.waiting ? 'asked' : 'last used'} '
              '${DateFormat('d MMM, HH:mm').format(seen)}',
      ].join(' · '),
      // (On a phone what's here goes under the name.)
      trailing: [
        if (d.refused) const StatusWord('Kept out', tone: Tone.red),
        if (d.waiting) ...[
          button('Keep out', letIn: false),
          button('Let in', letIn: true),
        ],
      ],
      button: d.waiting
          ? null
          : button(d.refused ? 'Let in' : 'Keep out', letIn: d.refused),
    );
  }
}

/// One rule: what it does, its switch, and what goes with it when it's on.
class _Rule extends StatelessWidget {
  const _Rule({
    super.key,
    required this.title,
    required this.text,
    required this.on,
    required this.onChanged,
    this.child,
  });

  final String title;
  final String text;
  final bool on;
  final ValueChanged<bool>? onChanged;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Dt.s8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // (Its press shows on the panel, not under it.)
        Material(
          type: MaterialType.transparency,
          child: SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: TrText(title),
            subtitle: TrText(
              text,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: context.clarity.textMuted),
            ),
            value: on,
            onChanged: onChanged,
          ),
        ),
        if (child case final child?)
          Padding(
            padding: const EdgeInsets.only(top: Dt.s4, bottom: Dt.s8),
            child: child,
          ),
      ],
    ),
  );
}

/// The first few rows, the rest on a press.
class _Few extends StatefulWidget {
  const _Few(this.rows);
  final List<Widget> rows;

  @override
  State<_Few> createState() => _FewState();
}

class _FewState extends State<_Few> {
  static const _first = 5;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final all = _all || rows.length <= _first + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppRows(children: all ? rows : rows.take(_first).toList()),
        if (!all)
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(
              'Show all ${rows.length}',
              kind: ButtonKind.quiet,
              onPressed: () => setState(() => _all = true),
            ),
          ),
      ],
    );
  }
}

class _VersionWindow extends StatefulWidget {
  const _VersionWindow(this.now);
  final String now;

  @override
  State<_VersionWindow> createState() => _VersionWindowState();
}

class _VersionWindowState extends State<_VersionWindow> {
  late final _version = TextEditingController(
    text: widget.now.isEmpty ? AppInfo.version : widget.now,
  );
  String? _error;

  @override
  void dispose() {
    _version.dispose();
    super.dispose();
  }

  void _send() {
    final v = _version.text.trim();
    if (!RegExp(r'^\d{1,3}\.\d{1,3}\.\d{1,3}$').hasMatch(v)) {
      setState(() => _error = 'Three numbers with dots, like 4.0.0.');
      return;
    }
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) => AppWindow(
    key: const ValueKey('version-window'),
    title: 'The oldest version allowed',
    width: WindowWidth.small,
    main: AppButton(
      'Save',
      key: const ValueKey('version-save'),
      kind: ButtonKind.main,
      onPressed: _send,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TrText(
          'Anyone on an older one is asked to update, and can’t go on until '
          'they have. Give people a few days with a new version first.',
        ),
        const SizedBox(height: Dt.s16),
        AppTextField(
          'Version',
          key: const ValueKey('version-field'),
          controller: _version,
          autofocus: true,
          error: _error,
          formatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.]'))],
          onSubmitted: (_) => _send(),
        ),
      ],
    ),
  );
}
