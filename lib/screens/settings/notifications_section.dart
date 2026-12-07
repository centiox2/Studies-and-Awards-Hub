import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/account_services.dart';
import '../../services/desktop_alerts.dart';
import '../../services/desktop_shell.dart';
import '../../services/phone_alerts.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/panels.dart';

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
  Set<String>? _off;
  bool _failed = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (ref.read(availableAppTabsProvider).contains(AppTab.dailyReports)) {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final off = await ref.read(notifyPrefsProvider).off();
      if (mounted) setState(() => _off = off);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _set(String kind, bool on) async {
    final before = _off!;
    final next = {...before};
    on ? next.remove(kind) : next.add(kind);
    setState(() {
      _off = next;
      _saving = true;
    });
    try {
      final saved = await ref.read(notifyPrefsProvider).setOff(next);
      if (mounted) setState(() => _off = saved);
    } catch (_) {
      if (!mounted) return;
      setState(() => _off = before);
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
    );
    final tabs = ref.watch(availableAppTabsProvider);
    final prefs = ref.watch(uiPrefProvider);
    final reportsTab = tabs.contains(AppTab.dailyReports);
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
          TextButton(onPressed: _load, child: const Text('Try again')),
        ],
      );
    } else if (_off == null) {
      body = const LinearProgressIndicator(minHeight: 2);
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Daily reports: what appears under the bell. Kept for your '
            'account, on every device.',
            style: muted,
          ),
          const SizedBox(height: 4),
          for (final (kind, label, hint) in notificationKinds)
            SwitchListTile(
              key: ValueKey('notify-$kind'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(label),
              subtitle: hint.isEmpty ? null : Text(hint, style: muted),
              value: !_off!.contains(kind),
              onChanged: _saving ? null : (v) => _set(kind, v),
            ),
        ],
      );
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
                    PhoneAlerts.enabled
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
                        ? 'Tasks given to you or returned, @mentions, to-dos '
                              'whose time has come and your overdue offer '
                              'letters, also with the app closed while you '
                              'stay signed in. On this phone.'
                        : 'Tasks given to you or returned, @mentions, to-dos '
                              'whose time has come and your overdue offer '
                              'letters, even while S&A Hub is minimised or in '
                              'the tray. On this computer.',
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
                  },
                ),
              ],
              // Windows: they keep coming with the window closed.
              if (DesktopShell.enabled) ...[
                const Divider(height: 24),
                SwitchListTile(
                  key: const ValueKey('desktop-tray'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Keep running in the tray'),
                  subtitle: Text(
                    'Closing the window keeps notifications coming. Quit '
                    'from the icon by the clock.',
                    style: muted,
                  ),
                  value: keepInTrayOn(prefs),
                  onChanged: (v) {
                    setState(
                      () => v
                          ? prefs.remove(keepInTrayPref)
                          : prefs.set(keepInTrayPref, 'off'),
                    );
                    DesktopShell.configure(prefs);
                  },
                ),
                SwitchListTile(
                  key: const ValueKey('desktop-startup'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Start with Windows'),
                  subtitle: Text(
                    'Waits in the tray when you sign in to Windows.',
                    style: muted,
                  ),
                  value: startWithWindowsOn(prefs),
                  onChanged: keepInTrayOn(prefs)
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
