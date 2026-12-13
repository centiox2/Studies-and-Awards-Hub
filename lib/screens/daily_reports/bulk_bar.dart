import 'package:flutter/material.dart';

import 'report_style.dart';

import 'package:flutter/services.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';
import '../../widgets/motion.dart';

/// One thing to do with every chosen card.
class BulkAction {
  const BulkAction({
    required this.id,
    required this.icon,
    required this.label,
    this.onPressed,
    this.menu,
    this.danger = false,
    this.hint,
  });

  /// For its key: `bulk-<id>`.
  final String id;
  final IconData icon;
  final String label;

  /// Null (and no [menu]): it doesn't apply to what's chosen.
  final VoidCallback? onPressed;

  /// Choices under it instead (Snooze: Tomorrow, Next Monday…).
  final List<(String, VoidCallback)>? menu;
  final bool danger;

  /// Why it's off, as a tooltip.
  final String? hint;
}

/// The bar over the board while choosing cards: how many are chosen,
/// what can be done with them, and Done. Esc leaves it too.
class BulkBar extends StatelessWidget {
  const BulkBar({
    super.key,
    required this.count,
    required this.actions,
    required this.onDone,
    this.onAll,
    this.busy = false,
  });

  final int count;
  final List<BulkAction> actions;
  final VoidCallback onDone;

  /// Chooses every card on the board.
  final VoidCallback? onAll;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    Widget button(BulkAction a) {
      final fg = a.danger ? c.negativeFg : c.text;
      final style = TextButton.styleFrom(
        foregroundColor: fg,
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 10),
      );
      final off = busy || count == 0;
      if (a.menu != null) {
        return MenuAnchor(
          menuChildren: [
            for (final (label, go) in a.menu!)
              MenuItemButton(
                key: ValueKey('bulk-${a.id}-$label'),
                onPressed: go,
                child: Text(label),
              ),
          ],
          builder: (context, controller, _) => TextButton.icon(
            key: ValueKey('bulk-${a.id}'),
            style: style,
            onPressed: off
                ? null
                : () => controller.isOpen
                      ? controller.close()
                      : controller.open(),
            icon: Icon(a.icon, size: 16),
            label: Text(a.label),
          ),
        );
      }
      final b = TextButton.icon(
        key: ValueKey('bulk-${a.id}'),
        style: style,
        onPressed: off ? null : a.onPressed,
        icon: Icon(a.icon, size: 16),
        label: Text(a.label),
      );
      return a.onPressed == null && a.hint != null
          ? Tooltip(message: a.hint!, child: b)
          : b;
    }

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onDone},
      child: Focus(
        autofocus: true,
        child: Container(
          key: const ValueKey('bulk-bar'),
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          decoration: BoxDecoration(
            color: c.surfaceRaised,
            border: Border.all(color: c.accent.withValues(alpha: .55)),
            borderRadius: BorderRadius.circular(Dt.rMd),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: theme.brightness == Brightness.dark ? .3 : .06,
                ),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final chosen = Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(Dt.rPill),
                ),
                child: Text(
                  '$count chosen',
                  key: const ValueKey('bulk-count'),
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: c.text,
                  ),
                ),
              );
              final spinner = [
                if (busy) ...[
                  const SizedBox(width: 10),
                  const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
              ];
              final tools = Wrap(
                spacing: 2,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [for (final a in actions) button(a)],
              );
              final ends = [
                if (onAll != null)
                  TextButton(
                    key: const ValueKey('bulk-all'),
                    onPressed: busy ? null : onAll,
                    style: TextButton.styleFrom(
                      foregroundColor: c.textSecondary,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('All'),
                  ),
                Tooltip(
                  message: 'Done (Esc)',
                  child: IconButton(
                    key: const ValueKey('bulk-done'),
                    onPressed: onDone,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ),
              ];
              // On a phone the count, All and close make the top line and
              // the actions wrap underneath, left-aligned.
              if (box.maxWidth < 480) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [chosen, ...spinner, const Spacer(), ...ends],
                    ),
                    tools,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  chosen,
                  ...spinner,
                  const SizedBox(width: 6),
                  Expanded(child: tools),
                  ...ends,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Picks one person from [people] (searchable); null if cancelled.
Future<ReportPerson?> pickPerson(
  BuildContext context, {
  required ReportsMeta meta,
  required List<ReportPerson> people,
  required String title,
}) => showAppDialog<ReportPerson>(
  page: true,
  context: context,
  builder: (_) => ReportTheme(
    child: _PersonDialog(meta: meta, people: people, title: title),
  ),
);

class _PersonDialog extends StatefulWidget {
  const _PersonDialog({
    required this.meta,
    required this.people,
    required this.title,
  });

  final ReportsMeta meta;
  final List<ReportPerson> people;
  final String title;

  @override
  State<_PersonDialog> createState() => _PersonDialogState();
}

class _PersonDialogState extends State<_PersonDialog> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final q = _search.text.trim().toLowerCase();
    final shown = [
      for (final p in widget.people)
        if (q.isEmpty ||
            p.fullName.toLowerCase().contains(q) ||
            (widget.meta.department(p.departmentId)?.name ?? '')
                .toLowerCase()
                .contains(q))
          p,
    ];
    return AlertDialog(
      key: const ValueKey('person-dialog'),
      title: Text(widget.title),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      content: SizedBox(
        width: 400,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('person-search'),
              controller: _search,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (shown.length == 1) Navigator.pop(context, shown.single);
              },
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'Name or department',
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'No one matches.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final p = shown[i];
                        final dept = widget.meta.department(p.departmentId);
                        return ListTile(
                          key: ValueKey('person-${p.id}'),
                          dense: true,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(Dt.rSm),
                          ),
                          leading: CircleAvatar(
                            radius: 14,
                            backgroundColor: c.accentSoft,
                            child: Text(
                              p.fullName.isEmpty
                                  ? '?'
                                  : p.fullName.characters.first.toUpperCase(),
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          title: Text(p.fullName),
                          subtitle: dept == null ? null : Text(dept.name),
                          onTap: () => Navigator.pop(context, p),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
