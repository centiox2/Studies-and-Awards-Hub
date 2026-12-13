import '../../widgets/motion.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/app_info.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../design/app_theme.dart';
import '../../widgets/panels.dart';
import '../../widgets/app_layout.dart';

class NavigationSection extends ConsumerWidget {
  const NavigationSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pinned = ref.watch(mobileBarTabsProvider);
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
              pinned.map((tab) => tab.label).join(' · '),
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
              label: const Text('Customize bottom bar'),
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
  if (ref.read(availableAppTabsProvider).length <= 4) return;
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
  late List<AppTab> _pinned = widget.firstTime
      ? suggestedMobileBarTabs(
          ref.read(availableAppTabsProvider),
          ref.read(sessionProvider),
        )
      : [...ref.read(mobileBarTabsProvider)];
  bool _defaults = false;

  static const _max = 4;

  void _move(int from, int to) => setState(() {
    _pinned.insert(to, _pinned.removeAt(from));
    _defaults = false;
  });

  void _remove(AppTab tab) => setState(() {
    _pinned.remove(tab);
    _defaults = false;
  });

  void _add(AppTab tab) => setState(() {
    _pinned.add(tab);
    _defaults = false;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final allowed = ref.watch(availableAppTabsProvider);
    _pinned.removeWhere((t) => !allowed.contains(t));
    final remaining = allowed.where((t) => !_pinned.contains(t)).toList();
    final full = _pinned.length >= _max;
    final phone = MediaQuery.sizeOf(context).width < 600;
    final section = theme.textTheme.labelMedium?.copyWith(
      color: c.textMuted,
      fontWeight: FontWeight.w600,
      letterSpacing: .2,
    );
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);

    return AlertDialog(
      key: ValueKey(widget.firstTime ? 'nav-first-time' : 'nav-editor'),
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.firstTime
                ? 'Choose your bottom bar'
                : 'Customize bottom bar',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            widget.firstTime
                ? 'We picked these for your role. Keep up to $_max pages in '
                      'the bar; everything else stays under More.'
                : 'Keep up to $_max pages in the bar; everything else stays '
                      'under More.',
            style: muted,
          ),
        ],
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
            // What the bar will look like.
            _BarPreview(tabs: _pinned),
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text.rich(
                  TextSpan(
                    text: 'IN YOUR BAR   ',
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
                    _pinned = defaultMobileBarTabs(allowed);
                    _defaults = true;
                  }),
                  style: TextButton.styleFrom(
                    foregroundColor: c.textSecondary,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('Reset'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _Group(
              children: [
                for (final (index, tab) in _pinned.indexed)
                  _PinnedRow(
                    key: ValueKey('pinned-${tab.name}'),
                    tab: tab,
                    index: index,
                    count: _pinned.length,
                    onUp: index == 0 ? null : () => _move(index, index - 1),
                    onDown: index == _pinned.length - 1
                        ? null
                        : () => _move(index, index + 1),
                    onRemove: _pinned.length == 1 ? null : () => _remove(tab),
                  ),
              ],
            ),
            if (remaining.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text('UNDER MORE', style: section),
              const SizedBox(height: 4),
              Text(
                full
                    ? 'The bar is full: remove a page above to add one of these.'
                    : 'Add a page to put it in the bar.',
                key: const ValueKey('nav-more-hint'),
                style: muted,
              ),
              const SizedBox(height: 8),
              _Group(
                children: [
                  for (final tab in remaining)
                    _Line(
                      icon: tab.icon,
                      label: tab.label,
                      faded: full,
                      trailing: TextButton.icon(
                        key: ValueKey('nav-add-${tab.name}'),
                        onPressed: full ? null : () => _add(tab),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Add'),
                      ),
                    ),
                ],
              ),
            ],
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
                  _defaults ? settings.reset() : settings.save(_pinned);
                  Navigator.pop(context);
                },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// The bottom bar as it will look: the chosen pages, then More.
class _BarPreview extends StatelessWidget {
  const _BarPreview({required this.tabs});

  final List<AppTab> tabs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    Widget item(IconData icon, String label, {bool first = false}) => Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20, color: first ? c.accent : c.textSecondary),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: first ? c.accent : c.textSecondary,
              fontWeight: first ? FontWeight.w600 : null,
            ),
          ),
        ],
      ),
    );
    return Semantics(
      label:
          'Bottom bar preview: ${[for (final t in tabs) t.label, 'More'].join(', ')}',
      excludeSemantics: true,
      child: Container(
        key: const ValueKey('nav-preview'),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(
          color: c.surfaceRaised,
          border: Border.all(color: c.borderSubtle),
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        child: Row(
          children: [
            for (final (i, t) in tabs.indexed)
              item(t.icon, t.shortLabel, first: i == 0),
            for (var i = tabs.length; i < 4; i++)
              Expanded(
                child: Center(
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(Dt.rSm),
                      border: Border.all(color: c.border),
                    ),
                    child: Icon(Icons.add, size: 14, color: c.textMuted),
                  ),
                ),
              ),
            item(Icons.menu, 'More'),
          ],
        ),
      ),
    );
  }
}

/// Rows in one bordered box, divided by hairlines.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = Clarity.of(Theme.of(context));
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: c.borderSubtle),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, w) in children.indexed) ...[
            if (i > 0) Divider(height: 1, color: c.borderSubtle),
            w,
          ],
        ],
      ),
    );
  }
}

/// One page: its icon and name, then [trailing] controls.
class _Line extends StatelessWidget {
  const _Line({
    required this.icon,
    required this.label,
    required this.trailing,
    this.leading,
    this.faded = false,
  });

  final IconData icon;
  final String label;
  final Widget trailing;
  final Widget? leading;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
        child: Row(
          children: [
            ?leading,
            Icon(icon, size: 18, color: faded ? c.textMuted : c.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                  color: faded ? c.textMuted : c.text,
                ),
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }
}

/// A page in the bar: its place, then move up / down and remove.
class _PinnedRow extends StatelessWidget {
  const _PinnedRow({
    super.key,
    required this.tab,
    required this.index,
    required this.count,
    required this.onUp,
    required this.onDown,
    required this.onRemove,
  });

  final AppTab tab;
  final int index;
  final int count;
  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final small = IconButton.styleFrom(
      visualDensity: VisualDensity.compact,
      foregroundColor: c.textSecondary,
    );
    return _Line(
      icon: tab.icon,
      label: tab.label,
      leading: SizedBox(
        width: 22,
        child: Text(
          '${index + 1}',
          style: Dt.tab(theme.textTheme.labelMedium!)
              .copyWith(color: c.textMuted),
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: ValueKey('nav-up-${tab.name}'),
            tooltip: 'Move ${tab.label} earlier',
            style: small,
            onPressed: onUp,
            icon: const Icon(Icons.arrow_upward, size: 16),
          ),
          IconButton(
            key: ValueKey('nav-down-${tab.name}'),
            tooltip: 'Move ${tab.label} later',
            style: small,
            onPressed: onDown,
            icon: const Icon(Icons.arrow_downward, size: 16),
          ),
          IconButton(
            key: ValueKey('nav-remove-${tab.name}'),
            tooltip: onRemove == null
                ? 'The bar needs at least one page'
                : 'Remove ${tab.label} from the bar',
            style: small,
            onPressed: onRemove,
            icon: const Icon(Icons.close, size: 16),
          ),
        ],
      ),
    );
  }
}
