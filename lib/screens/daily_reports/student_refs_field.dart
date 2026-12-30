import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';

/// The students a task was linked to before tasks had records: a chip for
/// each, to look at or take off. New links are records from the tables.
class StudentRefsChips extends StatelessWidget {
  const StudentRefsChips({
    super.key,
    required this.refs,
    required this.onChanged,
    this.enabled = true,
    this.keyPrefix = 'student-refs',
  });

  final TaskRefs refs;
  final ValueChanged<TaskRefs> onChanged;
  final bool enabled;

  /// Each chip is `<keyPrefix>-chip-<name>`.
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final s in [
          for (final n in refs.trackers) (name: n, tracker: true),
          for (final n in refs.applications) (name: n, tracker: false),
        ])
          Tooltip(
            message: s.tracker ? 'In Students' : 'In Applications',
            child: InputChip(
              key: ValueKey('$keyPrefix-chip-${s.name}'),
              avatar: Icon(
                s.tracker ? AppTab.students.icon : AppTab.applications.icon,
                size: 16,
                color: c.textSecondary,
              ),
              label: Text(s.name),
              labelStyle: theme.textTheme.bodyMedium?.copyWith(
                color: c.text,
                fontWeight: FontWeight.w500,
              ),
              backgroundColor: c.surface,
              side: BorderSide(color: c.border),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Dt.rPill),
              ),
              visualDensity: VisualDensity.compact,
              onDeleted: enabled
                  ? () => onChanged(refs.removing(s.name, tracker: s.tracker))
                  : null,
              deleteButtonTooltipMessage: 'Remove ${s.name}',
            ),
          ),
      ],
    );
  }
}
