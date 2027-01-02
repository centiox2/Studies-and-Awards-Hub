import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../daily_reports/week_view.dart' show clockText;
import '../../services/account_services.dart';
import '../../services/desktop_alerts.dart';
import '../../services/desktop_shell.dart';
import '../../services/kept_notify_settings.dart';
import '../../services/phone_alerts.dart';
import '../../services/windows_notifier.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import 'background_notify_tile.dart';
import 'notification_sound_section.dart';
import '../../l10n/words.dart';

/// On this device: whether to-dos with a time pop up a reminder.
const todoRemindersPref = 'todo.time_reminders';

bool todoRemindersOn(UiPrefs prefs) => prefs.get(todoRemindersPref) != 'off';

/// Settings › Your account › Notifications: which Daily reports
/// notifications you get (kept online, for every device), and to-do
/// reminders on this device.
class NotificationsSection extends ConsumerStatefulWidget {
  const NotificationsSection({super.key});

  @override
  ConsumerState<NotificationsSection> createState() =>
      _NotificationsSectionState();
}

class _NotificationsSectionState extends ConsumerState<NotificationsSection> {
  NotifySettings? _s;
  bool _failed = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (_hasBell) _load();
  }

  /// Everyone with an account has the bell, whatever their pages.
  bool get _hasBell =>
      ref.read(availableAppTabsProvider).contains(AppTab.dailyReports) ||
      (ref.read(accountsEnabledProvider) &&
          ref.read(currentUserProvider) != null);

  /// Quiet hours count at once on this device too, also offline.
  void _keep(NotifySettings s) {
    final user = ref.read(currentUserProvider)?.id;
    if (user != null) keepNotifySettings(ref.read(uiPrefProvider), user, s);
    // To-do reminders already set on the phone are loud or quiet by them.
    if (PhoneAlerts.enabled) ref.read(phoneAlertsProvider.notifier).apply();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final s = await ref.read(notifyPrefsProvider).settings();
      if (!mounted) return;
      _keep(s);
      setState(() => _s = s);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Shows [next] at once and saves it; back as it was if that fails.
  Future<void> _save(NotifySettings next) async {
    final before = _s!;
    setState(() {
      _s = next;
      _saving = true;
    });
    try {
      final saved = await ref.read(notifyPrefsProvider).save(next);
      if (!mounted) return;
      _keep(saved);
      setState(() => _s = saved);
    } catch (_) {
      if (!mounted) return;
      setState(() => _s = before);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Couldn’t save that. Check the internet and try again.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _bell(String kind, bool on) {
    final off = {..._s!.off};
    on ? off.remove(kind) : off.add(kind);
    _save(_s!.copyWith(off: off));
  }

  void _popUp(String kind, bool on) {
    final pushOff = {..._s!.pushOff};
    on ? pushOff.remove(kind) : pushOff.add(kind);
    _save(_s!.copyWith(pushOff: pushOff));
  }

  Future<int?> _pickTime(int minute, String help) async {
    final picked = await showTimePicker(
      context: context,
      helpText: help,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    );
    return picked == null ? null : picked.hour * 60 + picked.minute;
  }

  Widget _reports(ThemeData theme, TextStyle? muted) {
    final s = _s!;
    final c = Clarity.of(theme);
    final head = theme.textTheme.labelMedium?.copyWith(
      color: c.textMuted,
      fontWeight: FontWeight.w600,
    );
    final quiet = s.hasQuietHours;
    final digestOn = s.digestMinute != null && s.underBell('digest');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Tasks, kept for your account on every device. Under the '
          'bell: listed when you open it. Pop-up: also shown on your phone '
          'or computer straight away.',
          style: muted,
        ),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            border: Border.all(color: c.borderSubtle),
            borderRadius: BorderRadius.circular(Dt.rLg),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Container(
                color: c.chrome,
                padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                child: Row(
                  children: [
                    Expanded(child: Text('Notification', style: head)),
                    _Cell(child: Text('Bell', style: head)),
                    _Cell(child: Text('Pop-up', style: head)),
                  ],
                ),
              ),
              for (final (kind, label, hint, popsUp) in s.kinds)
                if (kind != 'digest' &&
                    // The admins' own.
                    (!kind.startsWith('app_') || ref.watch(isAdminProvider)))
                  _KindRow(
                    key: ValueKey('notify-row-$kind'),
                    kind: kind,
                    label: label,
                    hint: hint,
                    bell: s.underBell(kind),
                    popUp: popsUp ? s.wants(kind) : null,
                    onBell: _saving ? null : (v) => _bell(kind, v),
                    onPopUp: _saving || !s.underBell(kind)
                        ? null
                        : (v) => _popUp(kind, v),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _Heading(
          icon: Icons.bedtime_outlined,
          title: 'Quiet hours',
          detail:
              'No pop-ups then; they wait under the bell. Office time '
              '(East Africa).',
        ),
        _SwitchRow(
          switchKey: const ValueKey('notify-quiet'),
          title: 'Every day',
          value: quiet,
          onChanged: _saving
              ? null
              : (v) => _save(
                  s.copyWith(
                    quietFrom: () => v ? 22 * 60 : null,
                    quietTo: () => v ? 7 * 60 : null,
                  ),
                ),
          trailing: quiet
              ? Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _TimeButton(
                      key: const ValueKey('notify-quiet-from'),
                      minute: s.quietFrom!,
                      onPressed: _saving
                          ? null
                          : () async {
                              final m = await _pickTime(
                                s.quietFrom!,
                                'Quiet from',
                              );
                              if (m != null && mounted) {
                                _save(_s!.copyWith(quietFrom: () => m));
                              }
                            },
                    ),
                    Text('to', style: muted),
                    _TimeButton(
                      key: const ValueKey('notify-quiet-to'),
                      minute: s.quietTo!,
                      onPressed: _saving
                          ? null
                          : () async {
                              final m = await _pickTime(
                                s.quietTo!,
                                'Quiet until',
                              );
                              if (m != null && mounted) {
                                _save(_s!.copyWith(quietTo: () => m));
                              }
                            },
                    ),
                  ],
                )
              : null,
        ),
        _SwitchRow(
          switchKey: const ValueKey('notify-quiet-weekends'),
          title: 'All weekend',
          subtitle: 'Saturday and Sunday',
          value: s.quietWeekends,
          onChanged: _saving
              ? null
              : (v) => _save(s.copyWith(quietWeekends: v)),
        ),
        if (quiet && s.quietFrom == s.quietTo)
          Padding(
            padding: const EdgeInsets.only(left: 28, top: 4),
            child: Text(
              'Both times are the same, so there are no quiet hours.',
              key: const ValueKey('notify-quiet-same'),
              style: muted,
            ),
          ),
        if (s.quietNow) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const SizedBox(width: 28),
              Icon(Icons.nightlight_round, size: 14, color: c.textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Quiet hours now: pop-ups are paused.',
                  style: muted,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 20),
        _Heading(
          icon: Icons.wb_sunny_outlined,
          title: 'Morning summary',
          detail:
              'One line on working days: what’s due today, overdue, '
              'waiting for your review and unread. Nothing when nothing '
              'waits.',
        ),
        _SwitchRow(
          switchKey: const ValueKey('notify-digest'),
          title: 'Send me a summary',
          value: digestOn,
          onChanged: _saving
              ? null
              : (v) => _save(
                  s.copyWith(
                    digestMinute: () => v ? (s.digestMinute ?? 8 * 60) : null,
                    off: {...s.off}..remove('digest'),
                  ),
                ),
          trailing: digestOn
              ? _TimeButton(
                  key: const ValueKey('notify-digest-time'),
                  minute: s.digestMinute!,
                  onPressed: _saving
                      ? null
                      : () async {
                          final m = await _pickTime(
                            s.digestMinute!,
                            'Summary at',
                          );
                          if (m != null && mounted) {
                            _save(_s!.copyWith(digestMinute: () => m));
                          }
                        },
                )
              : null,
        ),
        if (digestOn)
          _SwitchRow(
            switchKey: const ValueKey('notify-push-digest'),
            title: 'Pop up too',
            subtitle: 'Otherwise it waits under the bell',
            value: s.popsUp('digest'),
            onChanged: _saving ? null : (v) => _popUp('digest', v),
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
    final tabs = ref.watch(availableAppTabsProvider);
    final prefs = ref.watch(uiPrefProvider);
    final reportsTab = _hasBell;
    final todoTab = tabs.contains(AppTab.todo);

    Widget body;
    if (!reportsTab) {
      body = const SizedBox.shrink();
    } else if (_failed) {
      body = Row(
        children: [
          Expanded(
            child: Text(
              'Couldn’t load your notification settings.',
              style: muted,
            ),
          ),
          TextButton(onPressed: _load, child: const TrText('Try again')),
        ],
      );
    } else if (_s == null) {
      body = const Skeleton(lines: 4);
    } else {
      body = _reports(theme, muted);
    }

    return AppPanel(
      title: 'Notifications',
      icon: Icons.notifications_outlined,
      // The switches' own Material, so their splash shows on the panel.
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              body,
              if (todoTab) ...[
                if (reportsTab) const Divider(height: 24),
                SwitchListTile(
                  key: const ValueKey('notify-todo-reminders'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('To-do reminders'),
                  subtitle: Text(
                    PhoneAlerts.enabled || backgroundNotifyReady(prefs)
                        ? 'A message when a to-do’s time comes, also with the '
                              'app closed. On this device.'
                        : 'A message when a to-do’s time comes, while S&A Hub '
                              'is open. On this device.',
                    style: muted,
                  ),
                  value: todoRemindersOn(prefs),
                  onChanged: (v) {
                    setState(
                      () => v
                          ? prefs.remove(todoRemindersPref)
                          : prefs.set(todoRemindersPref, 'off'),
                    );
                    ref.read(phoneAlertsProvider.notifier).apply();
                    // Windows: with the app closed.
                    ref.read(windowsNotifierProvider.notifier).apply();
                  },
                ),
              ],
              // Windows: the same, in the corner of the screen.
              if (ref.watch(desktopToasterProvider).value != null) ...[
                const Divider(height: 24),
                SwitchListTile(
                  key: const ValueKey('notify-desktop'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    PhoneAlerts.enabled
                        ? 'Phone notifications'
                        : 'Windows notifications',
                  ),
                  subtitle: Text(
                    PhoneAlerts.enabled
                        ? 'The Tasks pop-ups chosen above, and '
                              'to-dos whose time has come, also with the app '
                              'closed while you stay signed in. On this '
                              'phone.'
                        : 'The Tasks pop-ups chosen above, and '
                              'to-dos whose time has come, even while S&A Hub '
                              'is minimised or in the tray. On this '
                              'computer.',
                    style: muted,
                  ),
                  value: desktopAlertsOn(prefs),
                  onChanged: (v) {
                    setState(
                      () => v
                          ? prefs.remove(desktopAlertsPref)
                          : prefs.set(desktopAlertsPref, 'off'),
                    );
                    ref.read(phoneAlertsProvider.notifier).apply();
                    ref.read(windowsNotifierProvider.notifier).apply();
                  },
                ),
              ],
              if (reportsTab || todoTab) ...[
                const Divider(height: 24),
                const NotificationSoundSection(),
              ],
              // Windows: they keep coming with the window closed.
              if (DesktopShell.enabled) ...[
                const Divider(height: 24),
                const BackgroundNotifyTile(),
                SwitchListTile(
                  key: const ValueKey('desktop-tray'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Keep running in the tray'),
                  subtitle: Text(
                    backgroundNotifyReady(prefs)
                        ? 'Closing the window only hides it, so it opens '
                              'faster but keeps using memory. Notifications '
                              'come either way.'
                        : 'Closing the window keeps notifications coming. '
                              'Quit from the icon by the clock.',
                    style: muted,
                  ),
                  value: keepInTrayOn(prefs),
                  onChanged: (v) {
                    setState(() => prefs.set(keepInTrayPref, v ? 'on' : 'off'));
                    DesktopShell.configure(prefs);
                  },
                ),
                SwitchListTile(
                  key: const ValueKey('desktop-startup'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Start with Windows'),
                  subtitle: Text(
                    keepInTrayOn(prefs)
                        ? 'Waits in the tray when you sign in to Windows.'
                        : 'Only the notifications; S&A Hub itself stays '
                              'closed until you open it.',
                    style: muted,
                  ),
                  value: startWithWindowsOn(prefs),
                  onChanged: canStartWithWindows(prefs)
                      ? (v) {
                          setState(
                            () => v
                                ? prefs.remove(startWithWindowsPref)
                                : prefs.set(startWithWindowsPref, 'off'),
                          );
                          DesktopShell.configure(prefs);
                        }
                      : null,
                ),
              ],
              if (!reportsTab && !todoTab)
                Text('No notifications for your pages.', style: muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: 64, child: Center(child: child));
}

/// One kind in the table: what, and its Bell and Pop-up switches (a dash
/// where it can't pop up).
class _KindRow extends StatelessWidget {
  const _KindRow({
    required this.kind,
    required this.label,
    required this.hint,
    required this.bell,
    required this.popUp,
    required this.onBell,
    required this.onPopUp,
    super.key,
  });

  final String kind;
  final String label;
  final String hint;
  final bool bell;

  /// Null: this kind only waits under the bell.
  final bool? popUp;
  final ValueChanged<bool>? onBell;
  final ValueChanged<bool>? onPopUp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.borderSubtle)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: theme.textTheme.bodyMedium),
                  if (hint.isNotEmpty)
                    Text(
                      hint,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            _Cell(
              child: Semantics(
                label: '$label: under the bell',
                child: Transform.scale(
                  scale: .8,
                  child: Switch(
                    key: ValueKey('notify-$kind'),
                    value: bell,
                    onChanged: onBell,
                  ),
                ),
              ),
            ),
            _Cell(
              child: popUp == null
                  ? Tooltip(
                      message: 'Only under the bell',
                      child: Text(
                        '—',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: Dt.textFaint(theme),
                        ),
                      ),
                    )
                  : Semantics(
                      label: '$label: pop-up',
                      child: Transform.scale(
                        scale: .8,
                        child: Switch(
                          key: ValueKey('notify-push-$kind'),
                          value: popUp! && bell,
                          onChanged: onPopUp,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 18, color: c.textSecondary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A switch with its words, and something beside it once on (the times).
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.trailing,
    this.switchKey,
  });

  final Key? switchKey;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Padding(
      padding: const EdgeInsets.only(left: 28, top: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 4,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Transform.scale(
                scale: .8,
                child: Switch(
                  key: switchKey,
                  value: value,
                  onChanged: onChanged,
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.bodyMedium),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// "22:00", to tap and change.
class _TimeButton extends StatelessWidget {
  const _TimeButton({required this.minute, required this.onPressed, super.key});

  final int minute;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 36),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
    ),
    onPressed: onPressed,
    icon: const Icon(Icons.schedule, size: 16),
    label: Text(clockText(minute)),
  );
}
