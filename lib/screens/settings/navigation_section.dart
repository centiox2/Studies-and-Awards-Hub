import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/app_info.dart';
import '../../state/app_state.dart';
import '../../state/menu_pages.dart';
import '../../state/mobile_navigation.dart';
import '../../design/app_theme.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/phone_bar.dart';
import '../../widgets/app_layout.dart';
import '../../l10n/words.dart';
import 'bar_order.dart';

class NavigationSection extends ConsumerWidget {
  const NavigationSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pinned = ref.watch(mobileBarProvider);
    return AppPanel(
      title: 'Mobile and tablet navigation',
      subtitle:
          'Choose up to four pages for your bottom bar and put them in '
          'the order you prefer. Other pages stay in More. Saved for you on this device.',
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              pinned.map((e) => e.label).join(' · '),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('customize-navigation'),
              onPressed: () => showAppDialog<void>(
                page: true,
                context: context,
                builder: (_) => const NavigationEditor(),
              ),
              icon: const Icon(Icons.dock_outlined),
              label: const Text('Change the bottom bar'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The first time someone signs in on a phone: choose the four pages of
/// the bottom bar, starting from those suggested for their role. Once only
/// (Settings › Navigation changes it later); the real app only.
Future<void> maybeAskBottomBar(BuildContext context, WidgetRef ref) async {
  if (!AppInfo.showWhatsNew) return;
  if (AppLayout.sidebar(context)) return;
  if (ref.read(sessionProvider) == null) return;
  if (ref.read(menuEntriesProvider).length <= 4) return;
  if (ref.read(mobileNavigationAskedProvider)) return;
  markMobileNavigationAsked(ref);
  await showAppDialog<void>(
    context: context,
    builder: (_) => const NavigationEditor(firstTime: true),
  );
}

class NavigationEditor extends ConsumerStatefulWidget {
  const NavigationEditor({super.key, this.firstTime = false});

  /// Asked on first sign-in: starts from the role's suggested pages.
  final bool firstTime;

  @override
  ConsumerState<NavigationEditor> createState() => _NavigationEditorState();
}

class _NavigationEditorState extends ConsumerState<NavigationEditor> {
  late List<MenuEntry> _pinned = widget.firstTime
      ? suggestedMobileBar(
          ref.read(menuEntriesProvider),
          ref.read(sessionProvider),
        )
      : [...ref.read(mobileBarProvider)];
  bool _defaults = false;

  static const _max = MobileNavigationNotifier.maxPinned;

  /// The page being dragged: lit in the preview, wherever it goes.
  MenuPage? _held;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final menu = ref.watch(menuEntriesProvider);
    // As they are now: a page taken away goes, one with another part stays.
    _pinned = [for (final p in _pinned) ...menu.where((e) => e.page == p.page)];
    final full = _pinned.length >= _max;
    final phone = MediaQuery.sizeOf(context).width < 600;
    final section = theme.textTheme.labelMedium?.copyWith(
      color: c.textMuted,
      fontWeight: FontWeight.w600,
    );
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);

    return AppDialog(
      key: ValueKey(widget.firstTime ? 'nav-first-time' : 'nav-editor'),
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      title: Text(
        widget.firstTime ? 'Choose your bottom bar' : 'Change the bottom bar',
      ),
      insetPadding: phone
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
          : null,
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.firstTime
                  ? 'We picked these for your role. Drag pages to where you '
                        'want them: $_max fit in the bar, and the rest stay '
                        'under More.'
                  : 'Drag pages to where you want them: $_max fit in the bar, '
                        'and the rest stay under More.',
              style: muted,
            ),
            const SizedBox(height: 16),
            // What the bar will look like.
            _BarPreview(tabs: _pinned, held: _held),
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text.rich(
                  TextSpan(
                    text: 'In your bar   ',
                    children: [
                      TextSpan(
                        text: '${_pinned.length} of $_max',
                        style: TextStyle(color: full ? c.text : c.textMuted),
                      ),
                    ],
                  ),
                  key: const ValueKey('nav-count'),
                  style: section,
                ),
                TextButton(
                  key: const ValueKey('nav-reset'),
                  onPressed: () => setState(() {
                    // Read defaults without changing the saved choice until Save.
                    _pinned = suggestedMobileBar(
                      menu,
                      ref.read(sessionProvider),
                    );
                    _defaults = true;
                  }),
                  style: TextButton.styleFrom(
                    foregroundColor: c.textSecondary,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const TrText('Reset'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            BarOrder(
              menu: menu,
              bar: _pinned,
              onChanged: (bar) => setState(() {
                _pinned = bar;
                _defaults = false;
              }),
              onHeld: (page) => setState(() => _held = page),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('nav-cancel'),
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: c.textSecondary),
          child: Text(widget.firstTime ? 'Not now' : 'Cancel'),
        ),
        FilledButton(
          key: const ValueKey('nav-save'),
          onPressed: _pinned.isEmpty
              ? null
              : () {
                  final settings = ref.read(mobileNavigationProvider.notifier);
                  _defaults
                      ? settings.reset()
                      : settings.save([for (final e in _pinned) e.page]);
                  Navigator.pop(context);
                },
          child: const TrText('Save'),
        ),
      ],
    );
  }
}

/// The bottom bar as it will look: the chosen pages, then More.
class _BarPreview extends StatelessWidget {
  const _BarPreview({required this.tabs, this.held});

  final List<MenuEntry> tabs;

  /// The one being dragged: the open page's mark follows it.
  final MenuPage? held;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final at = tabs.indexWhere((t) => t.page == held);
    return Semantics(
      label:
          'Bottom bar preview: ${[for (final t in tabs) t.label, 'More'].join(', ')}',
      excludeSemantics: true,
      child: IgnorePointer(
        child: Container(
          key: const ValueKey('nav-preview'),
          clipBehavior: Clip.antiAlias,
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(Dt.rMd),
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Dt.rMd),
          ),
          // (In a window there's no edge of the screen to keep clear of.)
          child: MediaQuery.removePadding(
            context: context,
            removeBottom: true,
            child: PhoneBar(
              selected: held == null
                  ? (tabs.isEmpty ? -1 : 0)
                  : at >= 0
                  ? at
                  : MobileNavigationNotifier.maxPinned,
              items: [
                for (final t in tabs)
                  PhoneBarItem(icon: Icon(t.icon), label: tr(t.shortLabel)),
                for (
                  var i = tabs.length;
                  i < MobileNavigationNotifier.maxPinned;
                  i++
                )
                  PhoneBarItem(
                    icon: Icon(Icons.add, color: c.faint),
                    label: '',
                  ),
                PhoneBarItem(icon: const Icon(Icons.menu), label: tr('More')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
