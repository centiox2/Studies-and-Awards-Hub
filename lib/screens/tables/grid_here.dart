import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/grid_here.dart';
import '../../services/grid_tables.dart';
import '../../widgets/parts/people.dart';
import '../people/person_avatar.dart';

/// Where the others are in a table: a frame with their name around the cell
/// they are in, in the colour they have everywhere in the app, and their
/// faces by the table.

/// What [p] is doing, in words.
String gridHereWords(GridPerson p, {GridData? data, String? record}) {
  final field = p.field == null ? null : data?.fieldById[p.field]?.name;
  final where = [?field, ?record].join(' · ');
  if (p.editing) return where.isEmpty ? 'Editing' : 'Editing $where';
  if (where.isNotEmpty) return 'At $where';
  return p.lately ? 'Editing this table' : 'Looking at this table';
}

/// The frame around what someone is in, and their name in its corner.
class _Frame extends StatelessWidget {
  const _Frame(this.people, {this.radius = 0});
  final List<GridPerson> people;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final first = people.firstWhere(
      (p) => p.editing,
      orElse: () => people.first,
    );
    final look = c.person(first.name);
    final names = people.map(gridFirstName).join(', ');
    return IgnorePointer(
      child: Semantics(
        label:
            '$names ${people.length == 1 ? 'is' : 'are'} '
            '${first.editing ? 'editing this' : 'here'}',
        excludeSemantics: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: first.editing
                  ? look.letters
                  : look.letters.withValues(alpha: .55),
              width: first.editing ? 2 : 1.5,
            ),
          ),
          child: Align(
            alignment: Alignment.topRight,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: look.letters,
                borderRadius: BorderRadius.only(
                  topRight: Radius.circular(radius),
                  bottomLeft: const Radius.circular(4),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (first.editing) ...[
                    Icon(Icons.edit, size: 9, color: c.surface),
                    const SizedBox(width: 3),
                  ],
                  Flexible(
                    child: Text(
                      names,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: AppText.smallest.copyWith(
                        fontSize: 10,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: c.surface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Over one row of a sheet: frames around the cells others are in.
class GridHereRow extends ConsumerWidget {
  const GridHereRow({
    super.key,
    required this.table,
    required this.rec,
    required this.spots,
    this.others,
  });

  final int? table;
  final String rec;

  /// Where each column is in the row: from the left, and how wide.
  final Map<int, (double, double)> spots;

  /// Where someone goes who is in the record, but in no column of the sheet
  /// ([all] of them).
  final ({(double, double) spot, Set<int> all})? others;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = table;
    if (t == null) return const SizedBox.shrink();
    final people = ref.watch(gridHereProvider(t).select((h) => h.at(rec)));
    if (people.isEmpty) return const SizedBox.shrink();
    final at = <(double, double), List<GridPerson>>{};
    for (final p in people) {
      final spot =
          spots[p.field] ??
          (others != null && !others!.all.contains(p.field)
              ? others!.spot
              : null);
      if (spot != null) (at[spot] ??= []).add(p);
    }
    return Stack(
      children: [
        for (final MapEntry(key: (left, width), :value) in at.entries)
          Positioned(
            key: ValueKey('grid-here-$rec-${value.first.id}'),
            left: left,
            width: width,
            top: 0,
            bottom: 0,
            child: _Frame(value),
          ),
      ],
    );
  }
}

/// Around a record's card, when someone else is in the record.
class GridHereCard extends ConsumerWidget {
  const GridHereCard({
    super.key,
    required this.table,
    required this.rec,
    required this.radius,
    this.margin = EdgeInsets.zero,
    required this.child,
  });

  final int table;
  final String rec;
  final double radius;

  /// The space the card keeps around itself.
  final EdgeInsets margin;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people = ref.watch(gridHereProvider(table).select((h) => h.at(rec)));
    // The same shape with and without it, so the card keeps its state.
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        if (people.isNotEmpty)
          Positioned.fill(
            key: ValueKey('grid-here-$rec'),
            child: Padding(
              padding: margin,
              child: _Frame(people, radius: radius),
            ),
          ),
      ],
    );
  }
}

/// The faces of whoever else is in the table, or in one record of it
/// ([rec]). A click says who they are and where.
class GridHereFaces extends ConsumerWidget {
  const GridHereFaces({
    super.key,
    required this.table,
    this.rec,
    this.nameOf,
    this.words = true,
    this.onGo,
  });

  final int table;
  final String? rec;

  /// What a record is called, for the list.
  final String? Function(String rec)? nameOf;

  /// Beside the faces: "Jem is editing".
  final bool words;

  /// Shows the cell someone is in.
  final void Function(String rec, int? field)? onGo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people = ref.watch(
      gridHereProvider(table)
          .select((h) => rec == null ? h.people : h.at(rec!)),
    );
    if (people.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final c = context.clarity;
    final data = gridDataShown(ref.read(gridDataProvider(table)));
    final busy = [
      for (final p in people)
        if (p.editing || p.lately) p,
    ];
    final said = switch (busy) {
      [] =>
        people.length == 1
            ? '${gridFirstName(people.single)} is here'
            : '${people.length} others are here',
      [final one] => '${gridFirstName(one)} is editing',
      _ => '${busy.length} are editing',
    };
    return PopupMenuButton<VoidCallback>(
      key: const ValueKey('grid-here'),
      tooltip: rec == null ? 'Who else is in this table' : 'Who else is here',
      position: PopupMenuPosition.under,
      onSelected: (run) => run(),
      itemBuilder: (_) => [
        for (final p in people)
          PopupMenuItem(
            key: ValueKey('grid-here-person-${p.id}'),
            height: Dt.menuRow + 12,
            enabled: onGo != null && p.rec != null,
            value: () => onGo?.call(p.rec!, p.field),
            child: Row(
              children: [
                PersonAvatar(userId: p.id, name: p.name),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: c.text,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        gridHereWords(
                          p,
                          data: data,
                          record: rec != null || p.rec == null
                              ? null
                              : nameOf?.call(p.rec!),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PeopleStack([for (final p in people) p.name], size: 22),
            if (words) ...[
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  said,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// On a table's tab: who is changing something in it now.
class GridBusyFaces extends ConsumerWidget {
  const GridBusyFaces(this.table, {super.key, this.behind});
  final int table;

  /// What it lies on.
  final Color? behind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people = ref.watch(gridBusyProvider.select((m) => m[table]));
    if (people == null || people.isEmpty) return const SizedBox.shrink();
    final names = [for (final p in people) p.name];
    return Tooltip(
      key: ValueKey('grid-busy-$table'),
      message: names.length == 1
          ? '${names.single} is editing this table'
          : '${names.join(', ')} are editing this table',
      child: Padding(
        padding: const EdgeInsets.only(left: 6),
        child: PeopleStack(names, size: 18, show: 2, behind: behind),
      ),
    );
  }
}
