import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../l10n/words.dart';
import '../services/inbox_service.dart' show inboxCountProvider;
import '../state/app_state.dart';
import '../state/menu_pages.dart';
import '../state/mobile_navigation.dart';
import '../widgets/motion.dart';
import '../widgets/parts/parts.dart';
import 'app_insights/note_window.dart';
import 'auth/login_screen.dart' show showChangeOwnPassword;
import 'menu_stars.dart';
import 'recent_changes/recent_changes_dialog.dart';
import 'reports/reports_screen.dart' show showStaffProfile;
import 'settings/about_section.dart';
import 'settings/navigation_section.dart' show NavigationEditor;
import 'todo/quick_todo.dart' show todoNewCountProvider;

/// The phone's "More": what's starred, then the pages that don't fit the
/// bottom bar, in the menu's order; under them who is signed in, Settings
/// and changing the bar. Marked like the bar (the open page on grey, the
/// same counts).
void showMorePages(
  BuildContext context,
  WidgetRef ref,
  List<MenuEntry> entries,
  AppTab current, {
  int reportCount = 0,
  bool reportDue = false,
}) {
  // Each page once: one that's starred isn't below too, and one on the bar
  // isn't here.
  final stars = [
    for (final s in ref.read(menuStarsProvider))
      if (s.entry == null || entries.any((e) => e.page == s.entry!.page)) s,
  ];
  final starred = {for (final s in stars) ?s.entry?.page};
  final settings = entries
      .where((e) => e.page == MenuPage.settings)
      .firstOrNull;
  final user = ref.read(currentUserProvider);
  final name = user?.fullName ?? ref.read(sessionProvider)?.label ?? '';
  showPhoneSheet(
    context,
    key: const ValueKey('more-sheet'),
    build: (sheet) {
      VoidCallback then(VoidCallback open) => () {
        Navigator.of(sheet).pop();
        open();
      };
      Widget badge(MenuEntry e, IconData icon) =>
          EntryBadge(e, reportCount, reportDue, Icon(icon));
      final pages = [
        for (final e in entries)
          if (e != settings && !starred.contains(e.page))
            PhoneTile(
              key: ValueKey('more-${e.lead.name}'),
              label: tr(e.label),
              icon: badge(e, e.icon),
              selected: e.has(current),
              onTap: then(() => openMenuEntry(ref, e)),
            ),
      ];
      return [
        if (stars.isNotEmpty) ...[
          PhoneSheetHeading(tr('Starred')),
          PhoneTiles([
            for (final s in stars)
              PhoneTile(
                key: ValueKey('more-star-${s.id}'),
                label: tr(s.label),
                icon: s.entry == null ? Icon(s.icon) : badge(s.entry!, s.icon),
                selected: s.entry?.has(current) ?? s.view == current,
                onTap: then(() => s.open(ref)),
              ),
          ]),
          if (pages.isNotEmpty) PhoneSheetHeading(tr('Pages')),
        ],
        if (pages.isNotEmpty) PhoneTiles(pages),
        AppRows(
          children: [
            PhoneSheetRow(
              key: const ValueKey('more-account'),
              icon: PersonFace(name, size: 36),
              label: name,
              detail: user == null ? 'Profile' : user.role.label,
              opens: true,
              onTap: then(() => showAccountSheet(context, ref)),
            ),
            if (settings != null)
              PhoneSheetRow(
                key: const ValueKey('more-settings'),
                icon: Icon(settings.icon),
                label: tr(settings.label),
                selected: settings.has(current),
                onTap: then(() => openMenuEntry(ref, settings)),
              ),
            PhoneSheetRow(
              key: const ValueKey('more-edit-bar'),
              icon: const Icon(Icons.tune_rounded),
              label: tr('Change the bottom bar'),
              onTap: then(
                () => showAppDialog<void>(
                  page: true,
                  context: context,
                  builder: (_) => const NavigationEditor(),
                ),
              ),
            ),
          ],
        ),
      ];
    },
  );
}

/// The account sheet (phones): who's signed in, then their record,
/// Settings, password and sessions, text size, light or dark, refresh and
/// sign out.
void showAccountSheet(BuildContext from, WidgetRef ref) {
  // What a row opens stands on the app itself: the sheet or menu this was
  // opened from may be gone by then.
  final context = Navigator.of(from, rootNavigator: true).context;
  final role = ref.read(sessionProvider);
  final user = ref.read(currentUserProvider);
  final me = ref.read(linkedStaffProvider);
  final name = user?.fullName ?? role?.label ?? '';
  showPhoneSheet(
    context,
    key: const ValueKey('account-sheet'),
    build: (sheet) {
      final text = Theme.of(sheet).textTheme;
      final c = sheet.clarity;
      final dark = c.brightness == Brightness.dark;
      Widget row(
        String key,
        IconData icon,
        String label,
        VoidCallback onTap, {
        bool danger = false,
      }) => PhoneSheetRow(
        key: ValueKey(key),
        icon: Icon(icon),
        label: label,
        danger: danger,
        onTap: () {
          Navigator.of(sheet).pop();
          onTap();
        },
      );
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(Dt.s4, 0, Dt.s4, Dt.s4),
          child: Row(
            children: [
              PersonFace(name, size: 44),
              const SizedBox(width: Dt.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      user != null
                          ? '${user.username} · ${user.role.label}'
                          : '${role?.label ?? ''} profile',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        AppRows(
          children: [
            if (me != null)
              row(
                'account-record',
                Icons.badge_outlined,
                'Your record',
                () => showStaffProfile(context, me.id),
              ),
            row(
              'account-settings',
              Icons.settings_outlined,
              'Settings',
              () => ref.read(appActionsProvider).selectTab(AppTab.settings),
            ),
            if (user != null) ...[
              row(
                'account-password',
                Icons.key_outlined,
                'Change password',
                () => showChangeOwnPassword(context),
              ),
              row(
                'account-sessions',
                Icons.devices_outlined,
                'Your sessions',
                () => showSessions(context),
              ),
              row(
                'account-recent-changes',
                Icons.history_toggle_off,
                'Recent changes',
                () => showRecentChanges(context),
              ),
            ],
          ],
        ),
        AppRows(
          children: [
            row(
              'account-text-size',
              Icons.format_size,
              'Text size',
              () => showTextSize(context),
            ),
            row(
              'theme-toggle',
              dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              dark ? 'Switch to light' : 'Switch to dark',
              () => ref
                  .read(themeModeProvider.notifier)
                  .toggle(MediaQuery.platformBrightnessOf(context)),
            ),
            row(
              'account-refresh',
              Icons.refresh,
              'Refresh data',
              () => ref.read(dataVersionProvider.notifier).bump(),
            ),
            if (user != null)
              row(
                'account-better',
                Icons.lightbulb_outline,
                'What could be better?',
                () => showNoteWindow(context),
              ),
          ],
        ),
        AppRows(
          children: [
            row(
              user != null ? 'sign-out' : 'switch-profile',
              user != null ? Icons.logout : Icons.switch_account_outlined,
              user != null
                  ? 'Sign out'
                  : 'Switch profile (${role?.label ?? ''})',
              () => ref.read(sessionProvider.notifier).signOut(),
              danger: user != null,
            ),
          ],
        ),
      ];
    },
  );
}

/// Phones: a page's [icon] with what's waiting on it. Tasks counts the
/// notifications and reviews ([count]) with the to-dos given by a colleague;
/// a dot when there are none and today's report isn't sent ([due]).
class EntryBadge extends ConsumerWidget {
  const EntryBadge(this.entry, this.count, this.due, this.icon, {super.key});

  final MenuEntry entry;
  final int count;
  final bool due;
  final Widget icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (entry.page == MenuPage.inbox) {
      final chats = ref.watch(inboxCountProvider);
      return chats == 0
          ? icon
          : Badge.count(
              key: const ValueKey('inbox-count'),
              count: chats,
              maxCount: 99,
              child: icon,
            );
    }
    final daily = entry.has(AppTab.dailyReports);
    final reports = daily ? count : 0;
    final given = entry.has(AppTab.todo) ? ref.watch(todoNewCountProvider) : 0;
    if (reports + given > 0) {
      return Badge.count(
        key: ValueKey(reports > 0 ? 'report-count' : 'todo-new-count'),
        count: reports + given,
        maxCount: 99,
        child: icon,
      );
    }
    return daily && due ? Badge(smallSize: 8, child: icon) : icon;
  }
}

/// Phones: More, with what's waiting on the pages under it. The Inbox's
/// chats, else the tasks'.
class MoreBadge extends ConsumerWidget {
  const MoreBadge(this.more, this.count, this.due, this.icon, {super.key});

  final List<MenuEntry> more;
  final int count;
  final bool due;
  final Widget icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    MenuEntry? of(MenuPage page) =>
        more.where((e) => e.page == page).firstOrNull;
    final entry = ref.watch(inboxCountProvider) > 0
        ? of(MenuPage.inbox) ?? of(MenuPage.tasks)
        : of(MenuPage.tasks);
    return entry == null ? icon : EntryBadge(entry, count, due, icon);
  }
}
