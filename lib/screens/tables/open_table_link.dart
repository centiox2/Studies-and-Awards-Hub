import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/app_links.dart';
import '../../services/grid_tables.dart';
import '../../state/app_state.dart';
import 'grid_record.dart';

/// Opens a sahub://table/… link: the Tables page on that table, and the
/// record over it. Says ([say]) when the person doesn't have the table, or
/// the record was deleted. Returns whether it opened.
Future<bool> openTableLink(
  BuildContext context,
  WidgetRef ref,
  AppLink link,
  void Function(String text) say,
) async {
  final parts = link.id.split('/');
  final table = int.parse(parts.first);
  final rec = parts.elementAtOrNull(1);

  bool listed() => (ref.read(gridTablesProvider).value ?? const <GridTable>[])
      .any((t) => t.id == table && !t.archived);
  if (!listed()) {
    // It may have been given to them since the list was read.
    try {
      final now = await ref.read(gridServiceProvider).tables();
      if (!context.mounted) return false;
      if (now.any((t) => t.id == table && !t.archived)) {
        await ref.read(gridTablesProvider.notifier).refresh();
        if (!context.mounted) return false;
      }
    } catch (e) {
      say(describeGridError(e));
      return false;
    }
    if (!listed()) {
      ref
          .read(recentlyViewedProvider.notifier)
          .forget(AppLink(LinkKind.table, '$table'));
      say(
        'That link is for a table you don’t have. An admin can give it to you.',
      );
      return false;
    }
  }
  ref.read(tableRequestProvider.notifier).set(table);
  ref.read(appActionsProvider).selectTab(AppTab.tables);
  if (rec == null) return true;

  final data = gridDataProvider(table);
  try {
    if (gridDataShown(ref.read(data)) == null) {
      // One that failed before is read again.
      if (ref.read(data).hasError) ref.invalidate(data);
      await ref.read(data.future);
    }
    if (!context.mounted) return false;
    if (gridDataShown(ref.read(data))?.rowByRec[rec] == null) {
      await ref.read(data.notifier).refreshAfter();
    }
  } catch (e) {
    say(describeGridError(e));
    return false;
  }
  if (!context.mounted) return false;
  if (gridDataShown(ref.read(data))?.rowByRec[rec] == null) {
    say('That record was deleted.');
    return false;
  }
  await showGridRecord(
    context,
    table: table,
    rec: rec,
    comments: parts.length > 2,
  );
  return true;
}
