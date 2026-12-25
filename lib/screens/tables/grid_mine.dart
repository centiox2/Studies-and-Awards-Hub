import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/grid_search.dart';
import '../../services/grid_tables.dart';
import 'grid_editing.dart' show gridSay;

/// "My records": only the ones assigned to the signed-in person, on top of
/// whatever the view shows. The online database says which field holds whose
/// a record is; nothing of it is kept in a view.

/// Shows only the person's own records of [table], or all of them again.
/// Says why when that can't be told.
Future<void> toggleGridMine(
  BuildContext context,
  WidgetRef ref,
  int table,
) async {
  final on = ref.read(gridMineOnProvider(table).notifier);
  if (ref.read(gridMineOnProvider(table))) return on.set(false);
  final about = gridAboutProvider(table);
  Object? wrong;
  try {
    // Asked again each time: a field, or a name in it, may be new.
    ref.invalidate(about);
    await ref.read(about.future);
  } catch (e) {
    wrong = e;
  }
  if (!context.mounted) return;
  // Offline: as it was the last time.
  final known = ref.read(about).value;
  if (known == null) {
    return gridSay(context, describeGridError(wrong ?? 'unknown'));
  }
  if (known.mine.isEmpty) {
    return gridSay(
      context,
      'This table has no field that says whose a record is. A person field '
      'does, or one called POC, Contact or Assigned to.',
    );
  }
  on.set(true);
}

/// The records of a table that are the person's own, worked out once.
class GridMineRows {
  (GridData, GridAbout)? _of;
  late GridData _kept;

  /// [data] with only the records that are [mine]; all of them for null.
  GridData of(GridData data, GridAbout? mine) {
    if (mine == null) return data;
    if (_of != (data, mine)) {
      _of = (data, mine);
      _kept = data.withRows([
        for (final r in data.rows)
          if (mine.isMine(r)) r,
      ]);
    }
    return _kept;
  }
}
