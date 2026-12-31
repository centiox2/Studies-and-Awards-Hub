import 'package:flutter/material.dart';

import '../../../design/app_theme.dart';
import '../../../models/daily_report.dart';
import '../../../widgets/parts/parts.dart';

/// Who has seen a message sent to several people, whom it has only reached,
/// and whom it hasn't yet.
Future<void> showMessageInfo(
  BuildContext context, {
  required String words,
  required List<ChatPerson> seen,
  required List<ChatPerson> reached,
  required List<ChatPerson> notYet,
}) => showAppWindow<void>(
  context: context,
  width: WindowWidth.small,
  builder: (context) {
    Widget people(String title, List<ChatPerson> all) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupHeading(title, count: all.length),
        const SizedBox(height: Dt.s8),
        AppRows(
          children: [
            for (final p in all)
              AppListRow(
                key: ValueKey('seen-person-${p.id}'),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                leading: PersonFace(p.name, size: 30),
                title: p.name,
              ),
          ],
        ),
      ],
    );
    return AppWindow(
      key: const ValueKey('message-info'),
      title: 'Who has seen it',
      width: WindowWidth.small,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            words,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: context.clarity.textSecondary),
          ),
          for (final (title, all) in [
            ('Seen', seen),
            ('Reached, not seen yet', reached),
            ('Not reached yet', notYet),
          ])
            if (all.isNotEmpty) ...[
              const SizedBox(height: Dt.s20),
              people(title, all),
            ],
        ],
      ),
    );
  },
);
