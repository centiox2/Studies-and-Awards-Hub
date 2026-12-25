import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/grid_search.dart';
import '../../services/grid_tables.dart';
import '../students/students_tools.dart' show studentLinkOpenerProvider;
import 'grid_editing.dart' show gridSay;

/// Opens record [rec] of [table] in Airtable, or says why it couldn't.
/// Where the table is there comes from the online database.
Future<void> openGridInAirtable(
  BuildContext context,
  WidgetRef ref,
  int table,
  String rec,
) async {
  final open = ref.read(studentLinkOpenerProvider);
  final Uri? url;
  try {
    final about = gridAboutProvider(table);
    if (ref.read(about).hasError) ref.invalidate(about);
    url = (await ref.read(about.future)).recordUrl(rec);
  } catch (e) {
    if (context.mounted) gridSay(context, describeGridError(e));
    return;
  }
  if (url == null) {
    if (context.mounted) gridSay(context, 'This record isn’t in Airtable.');
    return;
  }
  var ok = false;
  try {
    ok = await open(url);
  } catch (_) {
    ok = false;
  }
  if (!ok && context.mounted) {
    gridSay(context, 'Couldn’t open Airtable in the browser.');
  }
}
