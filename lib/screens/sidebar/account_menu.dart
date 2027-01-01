import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';
import '../../widgets/parts/parts.dart';
import '../app_insights/note_window.dart';
import '../auth/login_screen.dart' show showChangeOwnPassword;
import '../quick_search/shortcuts_dialog.dart';
import '../recent_changes/recent_changes_dialog.dart';
import '../reports/reports_screen.dart' show showStaffProfile;
import '../settings/about_section.dart';
import '../../l10n/words.dart';

/// Who's signed in, at the foot of the sidebar. Pressed, it has all that's
/// theirs: light or dark, their password and devices, and signing out.
class AccountMenu extends ConsumerWidget {
  const AccountMenu({super.key, this.strip = false, this.onOpen});

  /// It was opened, or closed.
  final ValueChanged<bool>? onOpen;

  /// The closed sidebar: only their face.
  final bool strip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final role = ref.watch(sessionProvider);
    final user = ref.watch(currentUserProvider);
    final name = user?.fullName ?? role?.label ?? '';
    final dark = theme.brightness == Brightness.dark;
    final avatar = PersonFace(name, size: 30);
    final account = MenuAnchor(
      onOpen: () => onOpen?.call(true),
      onClose: () => onOpen?.call(false),
      alignmentOffset: const Offset(0, -4),
      menuChildren: [
        if (ref.watch(linkedStaffProvider) case final me?)
          MenuItemButton(
            key: const ValueKey('menu-your-record'),
            leadingIcon: const Icon(Icons.badge_outlined, size: 16),
            onPressed: () => showStaffProfile(context, me.id),
            child: Text('Your record · ${me.name}'),
          ),
        if (user != null) ...[
          MenuItemButton(
            leadingIcon: const Icon(Icons.key_outlined, size: 16),
            onPressed: () => showChangeOwnPassword(context),
            child: const TrText('Change password'),
          ),
          MenuItemButton(
            key: const ValueKey('menu-sessions'),
            leadingIcon: const Icon(Icons.devices_outlined, size: 16),
            onPressed: () => showSessions(context),
            child: const TrText('Your sessions'),
          ),
        ],
        if (user != null || !ref.watch(accountsEnabledProvider))
          MenuItemButton(
            key: const ValueKey('menu-recent-changes'),
            leadingIcon: const Icon(Icons.history_toggle_off, size: 16),
            onPressed: () => showRecentChanges(context),
            child: const TrText('Recent changes'),
          ),
        MenuItemButton(
          key: const ValueKey('menu-text-size'),
          leadingIcon: const Icon(Icons.format_size, size: 16),
          onPressed: () => showTextSize(context),
          child: const TrText('Text size'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.keyboard_outlined, size: 16),
          onPressed: () => showShortcutsDialog(context),
          child: const TrText('Keyboard shortcuts'),
        ),
        if (user != null)
          MenuItemButton(
            key: const ValueKey('menu-better'),
            leadingIcon: const Icon(Icons.lightbulb_outline, size: 16),
            onPressed: () => showNoteWindow(context),
            child: const TrText('What could be better?'),
          ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.refresh, size: 16),
          onPressed: () => ref.read(dataVersionProvider.notifier).bump(),
          child: const TrText('Refresh data'),
        ),
        const Divider(height: 1),
        MenuItemButton(
          key: const ValueKey('theme-toggle'),
          leadingIcon: Icon(
            dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            size: 16,
          ),
          onPressed: () => ref
              .read(themeModeProvider.notifier)
              .toggle(MediaQuery.platformBrightnessOf(context)),
          child: Text(dark ? 'Switch to light' : 'Switch to dark'),
        ),
        MenuItemButton(
          key: ValueKey(user != null ? 'sign-out' : 'switch-profile'),
          leadingIcon: Icon(
            user != null ? Icons.logout : Icons.switch_account_outlined,
            size: 16,
          ),
          onPressed: () => ref.read(sessionProvider.notifier).signOut(),
          child: Text(user != null ? 'Sign out' : 'Switch profile'),
        ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: strip ? name : '',
        child: InkWell(
          key: const ValueKey('account-menu'),
          borderRadius: BorderRadius.circular(Dt.rSm),
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: strip
                ? avatar
                : Row(
                    children: [
                      avatar,
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: c.text,
                              ),
                            ),
                            Text(
                              user?.role == UserRole.admin
                                  ? 'Administrator'
                                  : user?.role.label ??
                                        (role == null ? '' : 'Profile'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: c.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.unfold_more_rounded,
                        size: 18,
                        color: c.textMuted,
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: strip ? Center(child: account) : account,
    );
  }
}
