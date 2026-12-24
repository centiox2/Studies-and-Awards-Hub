import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'grid_tables.dart';
import 'grid_view_config.dart';
import 'profile_service.dart' show staffDirectoryProvider;

/// The words a table's cells are shown with: people's names, and what the
/// records it links to are called.

/// What the records of a table are called, by their id. Null while they
/// aren't read, or can't be.
final gridNamesProvider = Provider.family<Map<String, String>?, int>((
  ref,
  table,
) {
  final data = gridDataShown(ref.watch(gridDataProvider(table)));
  return data == null ? null : gridNames(data);
});

Map<String, String> gridNames(GridData data) => {
  for (final r in data.rows) r.rec: const GridWords().name(data, r),
};

/// The other tables [data] of [table] links to, that are among [open].
Set<int> gridLinkedTables(int table, GridData data, Iterable<GridTable> open) {
  final ids = {for (final t in open) t.id};
  return {
    for (final f in data.fields)
      if (f.linkTable case final to? when to != table && ids.contains(to)) to,
  };
}

/// The words of a table. Linked records get their names once the table
/// they're in is read, and only when the person may open it.
final gridWordsProvider = Provider.family<GridWords, int>((ref, table) {
  final data = gridDataShown(ref.watch(gridDataProvider(table)));
  if (data == null) return const GridWords();
  final people = data.fields.any((f) => f.type == GridType.people)
      ? ref.watch(staffDirectoryProvider).value
      : null;
  final open = ref.watch(gridTablesProvider).value ?? const <GridTable>[];
  return GridWords(
    people: {for (final p in people ?? const []) p.id: p.fullName},
    links: {
      if (data.fields.any((f) => f.linkTable == table)) table: gridNames(data),
      for (final to in gridLinkedTables(table, data, open))
        to: ?ref.watch(gridNamesProvider(to)),
    },
  );
});
