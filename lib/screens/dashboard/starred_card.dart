import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../services/favourites_service.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/panels.dart';
import '../applications/applications_screen.dart' show showApplicationDetails;
import '../students/students_screen.dart' show showStudentDetails;
import 'people_cards.dart' show overviewStudentsProvider;

/// Whether the Overview has a Starred clients card: someone signed in who
/// starred a client or an application they can open.
final starredCardShownProvider = Provider<bool>((ref) {
  if (!ref.watch(favouritesAvailableProvider)) return false;
  final tabs = ref.watch(availableAppTabsProvider);
  final clients =
      tabs.contains(AppTab.students) &&
      ref.watch(favouriteRefsProvider(FavouriteKind.client)).isNotEmpty;
  final apps =
      tabs.contains(AppTab.applications) &&
      ref.watch(favouriteRefsProvider(FavouriteKind.application)).isNotEmpty;
  return clients || apps;
});

/// The clients and applications the person starred, to open in one tap.
class StarredClientsPanel extends ConsumerWidget {
  const StarredClientsPanel({super.key});

  static const _most = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final tabs = ref.watch(availableAppTabsProvider);
    final clientIds = tabs.contains(AppTab.students)
        ? ref.watch(favouriteRefsProvider(FavouriteKind.client))
        : const <String>{};
    final appKeys = tabs.contains(AppTab.applications)
        ? ref.watch(favouriteRefsProvider(FavouriteKind.application))
        : const <String>{};
    if (clientIds.isNotEmpty) ref.watch(overviewStudentsProvider);
    final data = ref.watch(studentsCacheProvider);
    final students = data == null
        ? const <Student>[]
        : [
            for (final s in data.students)
              if (clientIds.contains(s.id)) s,
          ];
    ref.watch(dataVersionProvider);
    final apps = appKeys.isEmpty
        ? const <Application>[]
        : [
            for (final a in ref.read(applicationRepositoryProvider).all())
              if (appKeys.contains(a.key)) a,
          ];

    Widget line(String title, String detail, VoidCallback onTap, Key key) =>
        InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(Dt.rSm),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Icon(Icons.star, size: 15, color: c.warningFg),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                if (detail.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
    Widget heading(String label, int n, {bool first = false}) => Padding(
      padding: EdgeInsets.only(top: first ? 0 : 10, bottom: 2),
      child: Text(
        '$label · $n',
        style: theme.textTheme.labelMedium?.copyWith(
          color: c.textMuted,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    // What the card has no room for, a tap away.
    Widget more(int n, AppTab tab) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton(
        key: ValueKey('starred-more-${tab.name}'),
        style: TextButton.styleFrom(padding: EdgeInsets.zero),
        onPressed: () => ref.read(appActionsProvider).selectTab(tab),
        child: Text('$n more'),
      ),
    );

    final body = <Widget>[
      if (clientIds.isNotEmpty) ...[
        heading(
          'Students',
          data == null ? clientIds.length : students.length,
          first: true,
        ),
        if (data == null)
          const InlineEmpty(
            'Starred students show here when you’re online.',
            icon: Icons.person_search_outlined,
          )
        else ...[
          for (final s in students.take(_most))
            line(
              s.name,
              s.status,
              () => showStudentDetails(context, s, data),
              ValueKey('starred-client-${s.id}'),
            ),
          if (students.length > _most)
            more(students.length - _most, AppTab.students),
        ],
      ],
      if (apps.isNotEmpty) ...[
        heading('Applications', apps.length, first: clientIds.isEmpty),
        for (final a in apps.take(_most))
          line(
            a.student,
            a.status,
            () => showApplicationDetails(context, ref, a),
            ValueKey('starred-application-${a.key}'),
          ),
        if (apps.length > _most) more(apps.length - _most, AppTab.applications),
      ],
    ];
    return AppPanel(
      key: const ValueKey('overview-starred'),
      title: 'Starred clients',
      compactHeader: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: body.isEmpty
              ? const [
                  InlineEmpty(
                    'Star a student or an application to keep it here.',
                    icon: Icons.star_border,
                  ),
                ]
              : body,
        ),
      ),
    );
  }
}
