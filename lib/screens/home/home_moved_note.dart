import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/update_package.dart' show isNewer;
import '../../state/app_state.dart';
import '../../state/menu_pages.dart';
import '../../state/mobile_navigation.dart';

/// The version in which the menu's pages were put together.
const menuMovedIn = '3.34.0';

/// Whether to say where pages went: from the first start after the update,
/// on a device that had the app before it, until it's closed.
final menuMovedProvider = NotifierProvider<MenuMovedNotifier, bool>(
  MenuMovedNotifier.new,
);

class MenuMovedNotifier extends Notifier<bool> {
  static const _key = 'home.menu_moved';

  @override
  bool build() => ref.read(uiPrefProvider).get(_key) == '1';

  /// The app was updated from [before] (null: it's new on this device, and
  /// there's nothing to explain).
  void updatedFrom(String? before) {
    if (before == null || !isNewer(menuMovedIn, before)) return;
    ref.read(uiPrefProvider).set(_key, '1');
    state = true;
  }

  void close() {
    ref.read(uiPrefProvider).remove(_key);
    state = false;
  }
}

/// "The menu is shorter. Nothing was removed.": each page that moved and
/// that this person has, with the way to it.
class MenuMovedNote extends ConsumerWidget {
  const MenuMovedNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(menuMovedProvider)) return const SizedBox.shrink();
    final views = ref.watch(availableAppTabsProvider);
    final menu = ref.watch(menuEntriesProvider);
    final moved = [
      for (final (view, name) in const [
        (AppTab.todo, 'To-do'),
        (AppTab.history, 'History'),
        (AppTab.home, 'Overview'),
        (AppTab.aiSummary, 'AI summary'),
        (AppTab.staff, 'Staff'),
      ])
        if (views.contains(view))
          // (Someone with only that part still has it in the menu.)
          if (menuEntryOf(menu, view) case final e when e.views.length > 1)
            (view, name, e.label),
    ];
    if (moved.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final c = context.clarity;
    return Container(
      key: const ValueKey('menu-moved'),
      margin: const EdgeInsets.only(top: Dt.s20),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 14),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'The menu is shorter. Nothing was removed.',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              IconButton(
                key: const ValueKey('menu-moved-close'),
                tooltip: 'Close',
                onPressed: ref.read(menuMovedProvider.notifier).close,
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8, bottom: 12),
            child: Text(
              'Pages that belong together are now tabs of one page. '
              'Search still finds them by their old names.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: c.textSecondary,
              ),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (view, name, page) in moved)
                OutlinedButton(
                  key: ValueKey('menu-moved-${view.name}'),
                  onPressed: () => ref.read(appActionsProvider).selectTab(view),
                  child: Text.rich(
                    TextSpan(
                      text: name,
                      children: [
                        TextSpan(
                          text: '  in $page',
                          style: TextStyle(
                            color: c.textMuted,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ],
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
