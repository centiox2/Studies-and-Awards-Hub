import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import 'menu_row.dart';
import 'parts/buttons.dart';
import 'parts/tags.dart';
import 'parts/people.dart' show PersonFace;
import '../l10n/words.dart';

/// Phones: a page's main action, floating over the bottom right corner.
class PhoneFab extends StatelessWidget {
  const PhoneFab({
    super.key,
    required this.tooltip,
    required this.onPressed,
    this.icon = AppIcons.add,
  });

  /// What it does, written on it too.
  final String tooltip;
  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    excludeFromSemantics: true,
    child: FloatingAction(tooltip, icon: icon, onPressed: onPressed),
  );
}

/// [page] with [fab] in its bottom right corner (nothing when null).
class WithPhoneFab extends StatelessWidget {
  const WithPhoneFab({super.key, required this.page, this.fab});

  final Widget page;
  final Widget? fab;

  @override
  Widget build(BuildContext context) {
    // The same shape with and without it: the page would start again, back
    // at its top, when the button comes or goes.
    return Stack(
      children: [
        Positioned.fill(child: page),
        if (fab case final fab?)
          PositionedDirectional(end: 16, bottom: 16, child: fab),
      ],
    );
  }
}

/// One choice in a [PhoneMoreMenu].
typedef PhoneMenuItem = ({
  Key key,
  IconData icon,
  String label,
  VoidCallback onTap,
});

/// Phones: a page's other actions behind "⋯" (a row of buttons wraps
/// into a muddle on a narrow screen).
class PhoneMoreMenu extends StatelessWidget {
  const PhoneMoreMenu({
    super.key,
    required this.items,
    this.tooltip = 'More actions',
    this.outlined = false,
  });

  final List<PhoneMenuItem> items;
  final String tooltip;

  /// A ring round it; without, it sits among plain icon buttons.
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final c = context.clarity;
    return PopupMenuButton<int>(
      tooltip: tooltip,
      onSelected: (i) => items[i].onTap(),
      itemBuilder: (_) => [
        for (final (i, item) in items.indexed)
          PopupMenuItem(
            key: item.key,
            value: i,
            height: context.sizes.menuRow,
            child: MenuRow(item.icon, item.label),
          ),
      ],
      child: Container(
        width: 48,
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: outlined ? Border.all(color: c.border) : null,
        ),
        child: Icon(Icons.more_horiz, size: 24, color: c.text),
      ),
    );
  }
}

/// Phones: what a page shows, as words with an arrow ("To review 2"), and
/// what goes with it at the other end. The one line between a page's tabs
/// and its work; it takes the place of a second row of tabs.
class PhoneChoice<T> extends StatelessWidget {
  const PhoneChoice({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.trailing = const [],
  });

  /// (value, label, key, how many) for each.
  final List<(T, String, Key?, int?)> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final open = options.where((o) => o.$1 == selected).firstOrNull;
    final words = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            open?.$2 ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(fontSize: 16),
          ),
        ),
        if (open?.$4 case final n? when n > 0) ...[
          const SizedBox(width: 8),
          CountBadge(n),
        ],
        const SizedBox(width: 2),
        Icon(Icons.expand_more, size: 20, color: c.textMuted),
      ],
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: PopupMenuButton<int>(
                tooltip: 'Choose what to see',
                position: PopupMenuPosition.under,
                onSelected: (i) => onChanged(options[i].$1),
                itemBuilder: (_) => [
                  for (final (i, (value, label, key, n)) in options.indexed)
                    PopupMenuItem(
                      key: key,
                      value: i,
                      height: context.sizes.menuRow,
                      child: Row(
                        children: [
                          Expanded(child: TrText(label)),
                          if (n != null && n > 0) ...[
                            const SizedBox(width: 16),
                            CountBadge(n),
                          ],
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 18,
                            child: value == selected
                                ? Icon(Icons.check, size: 18, color: c.text)
                                : null,
                          ),
                        ],
                      ),
                    ),
                ],
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Center(widthFactor: 1, child: words),
                ),
              ),
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

/// Phones: the button that opens a page's filters, with how many are on.
class PhoneFilterButton extends StatelessWidget {
  const PhoneFilterButton({
    super.key,
    required this.onPressed,
    this.active = 0,
  });

  final VoidCallback onPressed;
  final int active;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: active == 0 ? 'Filters' : 'Filters, $active on',
    onPressed: onPressed,
    icon: Badge.count(
      count: active,
      isLabelVisible: active > 0,
      child: const Icon(Icons.filter_list),
    ),
  );
}

/// Phones: everything that narrows a page, in one sheet from the bottom.
/// [build] makes its rows, again after each change ([PhoneFilterRow],
/// [PhoneFilterSwitch]); [done] is the button that closes it ("Show 4
/// students"). What's picked applies at once behind it.
Future<void> showPhoneFilters(
  BuildContext context, {
  String title = 'Show',
  required Listenable changes,
  required List<Widget> Function(BuildContext context) build,
  required String Function() done,
  VoidCallback? Function()? onClear,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  constraints: BoxConstraints(
    maxHeight: MediaQuery.sizeOf(context).height * 0.85,
  ),
  builder: (sheet) => ListenableBuilder(
    listenable: changes,
    builder: (sheet, _) {
      final clear = onClear?.call();
      return SafeArea(
        child: Column(
          key: const ValueKey('phone-filters'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: TrText(
                        title,
                        style: Theme.of(sheet).textTheme.titleLarge,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('phone-filters-close'),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(sheet).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: build(sheet),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  if (onClear != null) ...[
                    OutlinedButton(
                      key: const ValueKey('filters-clear'),
                      onPressed: clear,
                      child: const TrText('Clear'),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('phone-filters-done'),
                      onPressed: () => Navigator.of(sheet).pop(),
                      child: Text(
                        done(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  ),
);

/// One filter in [showPhoneFilters]: its name, what's picked, and the
/// choices in a menu when it's pressed.
class PhoneFilterRow<T> extends StatelessWidget {
  const PhoneFilterRow({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.keyFor,
  });

  final String label;
  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;

  /// A key for a choice in the menu.
  final Key? Function(T value)? keyFor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final all = items.entries.toList();
    // By place, not value: a menu can't return null as a choice.
    return PopupMenuButton<int>(
      tooltip: label,
      position: PopupMenuPosition.under,
      constraints: BoxConstraints(
        minWidth: 220,
        maxWidth: MediaQuery.sizeOf(context).width - 32,
      ),
      onSelected: (i) => onChanged(all[i].key),
      itemBuilder: (_) => [
        for (final (i, e) in all.indexed)
          PopupMenuItem(
            key: keyFor?.call(e.key),
            value: i,
            height: context.sizes.menuRow,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    e.value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (e.key == value) ...[
                  const SizedBox(width: 12),
                  Icon(Icons.check, size: 18, color: c.text),
                ],
              ],
            ),
          ),
      ],
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: context.sizes.listRow),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(child: TrText(label, style: theme.textTheme.bodyMedium)),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  items[value] ?? '',
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: value == all.first.key ? c.textMuted : c.text,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.expand_more, size: 20, color: c.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// A filter that's on or off in [showPhoneFilters].
class PhoneFilterSwitch extends StatelessWidget {
  const PhoneFilterSwitch({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
    title: TrText(label, style: Theme.of(context).textTheme.bodyMedium),
    value: value,
    onChanged: onChanged,
  );
}

/// Phones: the one line over a long list. Chips that narrow it, sliding
/// sideways, then its filters and whatever else it can do.
class PhoneListLine extends StatelessWidget {
  const PhoneListLine({super.key, required this.chips, required this.trailing});

  final List<Widget> chips;

  /// [PhoneFilterButton] and [PhoneMoreMenu].
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (i, chip) in chips.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                chip,
              ],
            ],
          ),
        ),
      ),
      const SizedBox(width: 4),
      ...trailing,
    ],
  );
}

/// Phones: someone in a list. Their face and name, one line about them
/// (what needs doing first, in [lineColor]), and one thing at the end.
class PhoneRecordRow extends StatelessWidget {
  const PhoneRecordRow({
    super.key,
    required this.name,
    required this.line,
    required this.onTap,
    this.lineKey,
    this.lineColor,
    this.end,
    this.starred = false,
    this.selected,
    this.selectKey,
    this.last = false,
  });

  final String name;
  final String line;
  final Key? lineKey;
  final Color? lineColor;
  final Widget? end;

  /// Said by the name; the star itself is on their page.
  final bool starred;

  /// Ticked (while choosing many); null when not choosing.
  final bool? selected;
  final Key? selectKey;

  /// No line under it.
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final on = selected;
    return Material(
      color: (on ?? false) ? c.accentSoft : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          decoration: BoxDecoration(
            border: last
                ? null
                : Border(bottom: BorderSide(color: c.borderSubtle)),
          ),
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              if (on == null)
                PersonFace(name, size: 36)
              else
                SizedBox.square(
                  dimension: 36,
                  child: Checkbox(
                    key: selectKey,
                    value: on,
                    onChanged: (_) => onTap(),
                  ),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        if (starred) ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.star,
                            size: 14,
                            color: c.warningFg,
                            semanticLabel: 'Starred',
                          ),
                        ],
                      ],
                    ),
                    if (line.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        line,
                        key: lineKey,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: lineColor ?? c.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (end != null) ...[
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .36,
                  ),
                  child: end,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
