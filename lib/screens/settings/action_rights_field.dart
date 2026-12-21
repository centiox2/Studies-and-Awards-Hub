import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../models/action_rights.dart';
import '../../models/user_role.dart';

/// The ACTIONS part of the account and role editors: a chip for each
/// action, ticked when allowed. Unticking takes the action away; admins
/// always keep every action, so they see a note instead.
class ActionRightsField extends StatelessWidget {
  const ActionRightsField({
    super.key,
    required this.level,
    required this.blocked,
    required this.onChanged,
    this.seesMoney = false,
    this.keyPrefix = 'action',
  });

  /// The access level the actions are for.
  final UserRole level;

  /// The action codes taken away.
  final Set<String> blocked;

  /// Null while saving.
  final ValueChanged<Set<String>>? onChanged;

  /// Also sees revenue (its own access level, or All transactions): the
  /// money actions show.
  final bool seesMoney;
  final String keyPrefix;

  /// The actions that mean something for [level].
  static List<ActionRight> shownFor(UserRole level, {bool seesMoney = false}) =>
      [
        for (final a in ActionRight.values)
          if (a.group != ActionGroup.money || level.seesRevenue || seesMoney) a,
      ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
      height: 1.4,
    );
    final header = [
      const SizedBox(height: 14),
      Text('ACTIONS', style: microLabel(theme)),
      const SizedBox(height: 6),
    ];
    if (level == UserRole.admin) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...header,
          Text('Admins can do everything.', style: muted),
        ],
      );
    }
    final shown = shownFor(level, seesMoney: seesMoney);
    final off = [
      for (final a in shown)
        if (blocked.contains(a.code)) a,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...header,
        for (final group in ActionGroup.values)
          if (shown.any((a) => a.group == group)) ...[
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 6),
              child: Row(
                children: [
                  Icon(group.icon, size: 14, color: Dt.textMuted(theme)),
                  const SizedBox(width: 6),
                  Text(
                    group.label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: Clarity.of(theme).textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final a in shown.where((a) => a.group == group))
                  Tooltip(
                    message: a.detail,
                    waitDuration: const Duration(milliseconds: 400),
                    child: FilterChip(
                      key: ValueKey('$keyPrefix-${a.code}'),
                      label: Text(a.label),
                      selected: !blocked.contains(a.code),
                      onSelected: onChanged == null
                          ? null
                          : (allowed) {
                              final next = {...blocked};
                              allowed ? next.remove(a.code) : next.add(a.code);
                              onChanged!(next);
                            },
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
          ],
        Text(
          off.isEmpty
              ? 'Every action the ${level.label} level allows. Untick one to '
                    'take it away.'
              : 'Taken away: ${off.map((a) => a.label.toLowerCase()).join(', ')}.',
          key: ValueKey('$keyPrefix-summary'),
          style: muted,
        ),
      ],
    );
  }
}
