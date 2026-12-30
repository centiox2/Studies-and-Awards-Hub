import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/app_links.dart';
import '../../services/favourites_service.dart';
import '../../services/grid_make.dart';
import '../../services/grid_tables.dart';
import '../../state/app_state.dart';
import '../../state/menu_pages.dart' show starredTableRef;
import '../../widgets/menu_row.dart';
import '../../widgets/phone_bits.dart';
import '../../widgets/star_button.dart' show toggleStar;
import '../inbox/share_things.dart';
import 'grid_access_dialog.dart';
import 'grid_editing.dart' show gridSay;
import 'grid_make_dialog.dart';
import 'grid_manage.dart';

/// What can be done with a table as a whole: the menu of its tab, the same
/// on a right click, and part of a phone's ⋯ menu.

/// [items] in a menu under [button] (a button's own context), or at [at].
/// Picking one runs it.
Future<void> showGridMenu(
  BuildContext button,
  List<PhoneMenuItem> items, {
  Offset? at,
}) async {
  final box = button.findRenderObject()! as RenderBox;
  final over = Overlay.of(button).context.findRenderObject()! as RenderBox;
  final place = at == null
      ? box.localToGlobal(Offset(0, box.size.height), ancestor: over) &
            Size(box.size.width, 0)
      : over.globalToLocal(at) & Size.zero;
  final picked = await showMenu<int>(
    context: button,
    position: RelativeRect.fromRect(place, Offset.zero & over.size),
    items: [
      for (final (i, item) in items.indexed)
        PopupMenuItem(
          key: item.key,
          value: i,
          height: Dt.menuRow,
          child: MenuRow(item.icon, item.label),
        ),
    ],
  );
  if (picked != null) items[picked].onTap();
}

/// Copies the link that opens [table] in the app, and says so.
Future<void> copyGridTableLink(BuildContext context, int table) async {
  await copyAppLink(AppLink(LinkKind.table, '$table'));
  if (context.mounted) {
    gridSay(context, 'Link copied. It opens this table in S&A Hub.');
  }
}

/// What [table] is called, as this device knows it.
String gridTableName(WidgetRef ref, int table) =>
    ref
        .read(gridTablesProvider)
        .value
        ?.where((t) => t.id == table)
        .firstOrNull
        ?.name ??
    'Tables';

/// Leaves [table] out of the tabs, or puts it back, for everyone.
Future<void> hideGridTable(
  BuildContext context,
  WidgetRef ref,
  GridTable table,
) async {
  final hide = !table.hidden;
  try {
    await ref.read(gridTablesProvider.notifier).setHidden(table.id, hide);
    if (context.mounted) {
      gridSay(
        context,
        hide
            ? '“${table.name}” is out of the tabs. The list of all tables '
                  'still has it.'
            : '“${table.name}” is back in the tabs',
      );
    }
  } catch (e) {
    if (context.mounted) gridSay(context, describeGridError(e));
  }
}

/// The actions for [table]. [page]: the Tables page, which stays when the
/// table goes. [short]: only those a phone's ⋯ menu doesn't have already.
List<PhoneMenuItem> gridTableActions(
  BuildContext page,
  WidgetRef ref,
  GridTable table, {
  bool short = false,
}) {
  final admin = ref.read(isAdminProvider);
  final maker = ref.read(gridMakerProvider).value ?? const GridMaker();
  final star = starredTableRef(table.id);
  final starred = ref
      .read(favouriteRefsProvider(FavouriteKind.page))
      .contains(star);
  Future<void> say(Future<String?> what) async {
    final said = await what;
    if (said != null && page.mounted) gridSay(page, said);
  }

  PhoneMenuItem item(
    String key,
    IconData icon,
    String label,
    VoidCallback run,
  ) => (key: ValueKey('tables-do-$key'), icon: icon, label: label, onTap: run);

  return [
    if (!short && ref.read(favouritesAvailableProvider))
      item(
        'star',
        starred ? Icons.star : Icons.star_border,
        starred ? 'Unstar this table' : 'Star this table',
        () => toggleStar(page, ref, FavouriteKind.page, star),
      ),
    item(
      'link',
      Icons.link_rounded,
      'Copy a link to this table',
      () => copyGridTableLink(page, table.id),
    ),
    if (mayShareToChat(ref))
      item(
        'share',
        AppIcons.share,
        'Share to a chat',
        () => shareToChat(
          page,
          tableCard(table.id, table.name, table.description),
        ),
      ),
    if (!short && maker.change(table.id))
      item(
        'rename',
        Icons.edit_outlined,
        'Rename the table',
        () => say(renameGridTable(page, table)),
      ),
    if (maker.change(table.id))
      item(
        'describe',
        Icons.info_outline,
        table.description.isEmpty ? 'Add a description' : 'Edit description',
        () => say(describeGridTable(page, table)),
      ),
    if (!short && table.level >= 3)
      item(
        'fields',
        Icons.view_column_outlined,
        'Fields',
        () => showGridFields(page, table.id),
      ),
    if (!short && (admin || maker.share(table.id)))
      item(
        'access',
        Icons.group_outlined,
        'Who has access',
        () => say(
          showGridAccess(
            page,
            table,
          ).then((saved) => saved ? 'Access saved' : null),
        ),
      ),
    if (admin)
      item(
        'hide',
        table.hidden
            ? Icons.visibility_outlined
            : Icons.visibility_off_outlined,
        table.hidden ? 'Show in the tabs' : 'Hide from the tabs',
        () => hideGridTable(page, ref, table),
      ),
    if (!short && maker.change(table.id))
      item(
        'delete',
        Icons.delete_outline,
        'Delete the table',
        () => say(deleteGridTable(page, ref, table)),
      ),
  ];
}
