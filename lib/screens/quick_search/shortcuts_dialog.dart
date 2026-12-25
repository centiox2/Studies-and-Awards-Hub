import '../../widgets/motion.dart';

import 'package:flutter/material.dart';

import '../../design/app_theme.dart';

/// The "?" help sheet: every keyboard shortcut the app supports.
Future<void> showShortcutsDialog(BuildContext context) => showAppDialog<void>(
  context: context,
  builder: (_) => const _ShortcutsDialog(),
);

const _shortcuts = <(String, String)>[
  (
    'Ctrl K',
    'Search and commands: clients, students, tasks, staff, weeks, payments, '
        'pages; type > for commands only',
  ),
  ('Ctrl 1 – 8', 'Open the pages in the menu, top to bottom (1 is Home)'),
  ('/', 'Quick search · Tasks and reports: search tasks'),
  (
    'N',
    'Revenue: new payment · Weekly tracker, History: new week · Daily '
        'reports: new task',
  ),
  ('Ctrl N', 'New week'),
  (
    'Ctrl Z',
    'Undo: the last tracker number, else your newest recent change (last 10 '
        'minutes)',
  ),
  ('Ctrl V', 'Revenue: read a pasted screenshot or payment message'),
  ('T', 'Add a to-do from any page'),
  ('?', 'This list of shortcuts'),
  (
    'Enter',
    'Weekly tracker: move to the next field · Tasks and reports: put it on '
        'Today’s list',
  ),
  ('Esc', 'Close a dialog · Tasks and reports: stop choosing cards'),
  ('@', 'In a comment or details: pick someone to tell (↑ ↓, Enter)'),
  ('Ctrl Enter', 'Tasks and reports: submit Today’s list · Save a task'),
  ('↑ ↓, Space', 'Tasks and reports: move between tasks, tick one'),
  ('↑ ↓, Space, E', 'To-do: move, tick, open an item'),
  ('S, X, Delete', 'To-do: star, select, delete the item you are on'),
];

/// Over the ones after it.
const _heading = ('', 'In a table');

const _tables = <(String, String)>[
  ('Enter, F2', 'Change the cell · Enter saves and goes down, Tab right'),
  ('Ctrl F', 'Search this table (↓ goes to the records, Esc closes it)'),
  ('F3', 'Next match (Enter in the search box) · with Shift, the one before'),
  ('Ctrl Shift F', 'Search every table'),
  ('Ctrl Z, Ctrl Y', 'Undo, redo'),
  ('Ctrl C, X, V', 'Copy, cut, paste: one cell or many'),
  ('Ctrl D', 'Fill down: the first cell into those under it'),
  ('Ctrl A', 'Pick every cell'),
  ('Shift + arrows', 'Pick several cells (Ctrl + arrows: to the edge)'),
  ('Home, End', 'First or last field · with Ctrl, the first or last cell'),
  ('Page Up, Down', 'A screenful of records at a time'),
  ('Delete', 'Empty the cells'),
  ('Space', 'Open the record · Shift + Space: tick it'),
  ('Shift Enter', 'Add a record'),
];

class _ShortcutsDialog extends StatelessWidget {
  const _ShortcutsDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      title: const Text('Keyboard shortcuts'),
      // A short window: the list scrolls rather than being cut off.
      scrollable: true,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (keys, action) in [..._shortcuts, _heading, ..._tables])
              if (keys.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Dt.s12, bottom: Dt.s4),
                  child: Text(action, style: theme.textTheme.titleSmall),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Dt.s4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 96,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHigh,
                              border: Border.all(color: scheme.outline),
                              borderRadius: BorderRadius.circular(Dt.rSm),
                            ),
                            child: Text(
                              keys,
                              style: theme.textTheme.labelSmall,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(action, style: theme.textTheme.bodySmall),
                      ),
                    ],
                  ),
                ),
            const SizedBox(height: Dt.s12),
            Text(
              'Numbers save automatically as you type. Values are the running '
              'total for the day: typing 5 after 3 stores 5, not 8.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
