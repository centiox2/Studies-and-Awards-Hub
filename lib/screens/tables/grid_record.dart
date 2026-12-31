import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/app_links.dart';
import '../../services/edit_queue.dart';
import '../../services/grid_edits.dart';
import '../../services/grid_print.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../services/grid_words.dart';
import '../../services/students_service.dart' show studentsCacheProvider;
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart' show availableAppTabsProvider;
import '../../widgets/app_dialog.dart';
import '../../widgets/detail_pane.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/phone_bits.dart';
import '../../widgets/queued_edits.dart';
import '../daily_reports/report_style.dart' show SoftSegments;
import 'grid_airtable.dart';
import 'grid_cells.dart';
import 'grid_contact.dart';
import 'grid_editing.dart';
import 'grid_files.dart';
import 'grid_here.dart';
import 'grid_links.dart';
import 'grid_talk.dart';
import 'grid_tasks.dart';
import 'grid_print_dialog.dart';
import '../inbox/share_things.dart';
import '../open_link.dart' show openAppLink;
import 'grid_table_menu.dart' show gridTableName;
import '../../l10n/words.dart';

/// Everything in one record of [table], and its history; changed here too
/// by whoever may ([editing]: as the page it's opened from does). [among]:
/// the records of the view, to go to the one before or after. [another]:
/// this one was just added, and adds the next like it. [comments]: opens on
/// what was said about it.
Future<void> showGridRecord(
  BuildContext context, {
  required int table,
  required String rec,
  GridEditing? editing,
  List<String> Function()? among,
  Future<String?> Function()? another,
  bool comments = false,
}) => showDetails<void>(
  context: context,
  builder: (_) => _RecordDialog(
    table: table,
    rec: rec,
    editing: editing,
    among: among,
    another: another,
    comments: comments,
  ),
);

class _RecordDialog extends ConsumerStatefulWidget {
  const _RecordDialog({
    required this.table,
    required this.rec,
    this.editing,
    this.among,
    this.another,
    this.comments = false,
  });
  final bool comments;
  final int table;
  final String rec;
  final GridEditing? editing;
  final List<String> Function()? among;
  final Future<String?> Function()? another;

  @override
  ConsumerState<_RecordDialog> createState() => _RecordDialogState();
}

class _RecordDialogState extends ConsumerState<_RecordDialog> {
  late final GridEditing _editing =
      widget.editing ?? GridEditing(this, ref, widget.table);
  GridWords _words = const GridWords();

  /// The one open: another than it was opened on, after the arrows.
  late String _rec = widget.rec;

  /// The view's records when it was opened: one changed here so that it
  /// leaves the view, or moves in it, doesn't lose the place.
  late final List<String> _among = widget.among?.call() ?? const [];

  /// What was just done from here; a message under the page wouldn't be seen.
  String? _note;

  bool _history = false;
  late bool _talk = widget.comments;
  bool _showEmpty = false;

  /// The next (or the one before) that is still there. Null: none.
  String? _beside(GridData? data, int step) {
    final at = _among.indexOf(_rec);
    if (at < 0 || data == null) return null;
    for (var i = at + step; i >= 0 && i < _among.length; i += step) {
      if (data.rowByRec.containsKey(_among[i])) return _among[i];
    }
    return null;
  }

  /// Adds a record with [run] and goes to it. Asked for twice: once.
  Future<void> _add(Future<String?> Function() run, String note) async {
    if (_adding) return;
    // Being typed: that's this record's, not the next one's.
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _adding = true);
    try {
      // What was typed is saved as the box is left, in a moment: first, so
      // the new record is the last thing to undo.
      await Future<void>.value();
      final rec = await run();
      if (rec != null && mounted) _go(rec, note: note);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _from = widget.editing?.place ?? _from;
    widget.editing?.here(_rec, null);
  }

  /// Where the person was before: the cell in the sheet, or another record.
  (String?, int?) _from = (null, null);

  @override
  void dispose() {
    widget.editing?.here(_from.$1, _from.$2);
    super.dispose();
  }

  void _go(String rec, {String? note}) {
    widget.editing?.here(rec, null);
    setState(() {
      _rec = rec;
      _note = note;
      _changes = null;
      _error = null;
    });
    if (_history) _load();
  }

  Future<void> _print(GridData data, GridRow row) {
    final tables = ref.read(gridTablesProvider).value ?? const <GridTable>[];
    final at = DateTime.now();
    return showGridPrint(
      context,
      (empty) => gridPrintRecord(
        table:
            tables.where((t) => t.id == widget.table).firstOrNull?.name ??
            'Record',
        data: data,
        row: row,
        words: _words,
        by: ref.read(currentUserProvider)?.fullName ?? '',
        at: at,
        empty: empty,
      ),
    );
  }

  List<GridChange>? _changes;
  Object? _error;
  String? _loading;

  Future<void> _load() async {
    final rec = _rec;
    if (_loading == rec) return;
    setState(() {
      _loading = rec;
      _error = null;
    });
    try {
      final list = await ref
          .read(gridServiceProvider)
          .history(widget.table, rec);
      if (mounted && rec == _rec) setState(() => _changes = list);
    } catch (e) {
      if (mounted && rec == _rec) setState(() => _error = e);
    } finally {
      if (mounted && _loading == rec) setState(() => _loading = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final phone = MediaQuery.sizeOf(context).width < 600;
    // The newest: a refresh behind the dialog shows here too.
    final data = gridDataShown(ref.watch(gridDataProvider(widget.table)));
    final row = data?.rowByRec[_rec];
    // Looked at each time: the right to change it may have gone.
    final editing = data?.mayEdit ?? false ? _editing : null;
    _words = ref.watch(gridWordsProvider(widget.table));
    final page = PhonePageScope.here(context);
    // Following it. On a phone's page beside the tabs, so the name has
    // the room.
    final bell = data == null || row == null
        ? null
        : GridRecordButtons(
            table: widget.table,
            rec: _rec,
            say: (text) => setState(() => _note = text),
          );

    final Widget body;
    if (data == null || row == null) {
      body = const PanelEmpty(
        icon: Icons.delete_outline,
        title: 'This record isn’t in the table any more',
        message: 'It was deleted, or the table is no longer open to you.',
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_note case final note?)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                key: const ValueKey('grid-record-note'),
                children: [
                  Icon(Icons.check, size: 16, color: c.accent),
                  const SizedBox(width: 8),
                  Expanded(child: Text(note, style: theme.textTheme.bodySmall)),
                ],
              ),
            ),
          QueuedEditsBox(area: EditArea.grid, target: '${widget.table}/$_rec'),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  // Smaller rather than cut off, with large text on a small phone.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SoftSegments<String>(
                      selected: _talk
                          ? 'comments'
                          : _history
                          ? 'history'
                          : 'details',
                      options: [
                        (
                          'details',
                          'Details',
                          const ValueKey('grid-record-details'),
                        ),
                        (
                          'comments',
                          gridCommentsLabel(ref, widget.table, _rec),
                          const ValueKey('grid-record-comments'),
                        ),
                        (
                          'history',
                          'History',
                          const ValueKey('grid-record-history'),
                        ),
                      ],
                      onChanged: (v) {
                        setState(() {
                          _talk = v == 'comments';
                          _history = v == 'history';
                        });
                        // Again each time: something may have been changed here.
                        if (_history) _load();
                      },
                    ),
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: GridHereFaces(
                  table: widget.table,
                  rec: _rec,
                  words: !phone,
                ),
              ),
              if (page) ?bell,
            ],
          ),
          const SizedBox(height: 14),
          if (_talk)
            GridTalkPanel(
              key: ValueKey('grid-talk-$_rec'),
              table: widget.table,
              rec: _rec,
              inAirtable: data.fromAirtable,
            )
          else if (_history)
            _historyList(theme, c, data, row, editing)
          else ...[
            GridRecordTasks(
              key: ValueKey('grid-tasks-$_rec'),
              table: widget.table,
              tableName:
                  ref
                      .watch(gridTablesProvider)
                      .value
                      ?.where((t) => t.id == widget.table)
                      .firstOrNull
                      ?.name ??
                  '',
              rec: _rec,
              name: _words.name(data, row),
              say: (text) => setState(() => _note = text),
            ),
            ..._details(theme, c, data, row, phone, editing),
          ],
        ],
      );
    }
    final name = Text(
      data == null || row == null ? 'Record' : _words.name(data, row),
      maxLines: page ? 2 : 3,
      overflow: TextOverflow.ellipsis,
    );
    void remove(GridRow row) {
      Navigator.pop(context);
      _editing.delete(row);
    }

    // A record of the table the Students page is filled from: it's one of
    // the students there.
    final student =
        ref.watch(studentsCacheProvider.select((d) => d?.tableId)) ==
            widget.table &&
        ref.watch(availableAppTabsProvider).contains(AppTab.students);

    final buttons = <Widget>[
      if (_among.length > 1)
        for (final (key, tip, icon, step) in const [
          ('prev', 'Record before', Icons.keyboard_arrow_up, -1),
          ('next', 'Next record', Icons.keyboard_arrow_down, 1),
        ])
          IconButton(
            key: ValueKey('grid-record-$key'),
            tooltip: tip,
            visualDensity: VisualDensity.compact,
            onPressed: switch (_beside(data, step)) {
              final rec? => () => _go(rec),
              null => null,
            },
            icon: Icon(icon, size: 22),
          ),
      if (!page) ?bell,
      if (data != null && row != null)
        PhoneMoreMenu(
          key: const ValueKey('grid-record-more'),
          outlined: false,
          items: [
            if (student)
              (
                key: const ValueKey('grid-record-student'),
                icon: Icons.person_search_outlined,
                label: 'Open the student',
                onTap: () =>
                    openAppLink(context, ref, AppLink(LinkKind.student, _rec)),
              ),
            (
              key: const ValueKey('grid-record-copy'),
              icon: Icons.copy_outlined,
              label: 'Copy as text',
              onTap: () {
                Clipboard.setData(
                  ClipboardData(text: _editing.recordText(row)),
                );
                setState(() => _note = 'Copied');
              },
            ),
            (
              key: const ValueKey('grid-record-link'),
              icon: Icons.link_rounded,
              label: 'Copy link',
              onTap: () {
                copyGridLink(widget.table, _rec);
                setState(() => _note = gridLinkCopied);
              },
            ),
            if (mayShareToChat(ref))
              (
                key: const ValueKey('grid-record-share'),
                icon: AppIcons.share,
                label: 'Share to a chat',
                onTap: () => shareToChat(
                  context,
                  recordCard(
                    widget.table,
                    gridTableName(ref, widget.table),
                    _rec,
                    _words.name(data, row),
                  ),
                ),
              ),
            if (data.fromAirtable)
              (
                key: const ValueKey('grid-record-airtable'),
                icon: Icons.open_in_new,
                label: 'Open in Airtable',
                onTap: () =>
                    openGridInAirtable(context, ref, widget.table, _rec),
              ),
            if (ref.watch(mayDoProvider(ActionRight.exportStudents)))
              (
                key: const ValueKey('grid-record-print'),
                icon: Icons.print_outlined,
                label: 'Print or save as PDF',
                onTap: () => _print(data, row),
              ),
            if (editing != null)
              (
                key: const ValueKey('grid-record-duplicate'),
                icon: Icons.library_add_outlined,
                label: 'Duplicate record',
                onTap: () => _add(
                  () => editing.duplicate(row),
                  'This is the copy. Files stay with the first one.',
                ),
              ),
            if (page && editing != null && data.mayDelete)
              (
                key: const ValueKey('grid-record-delete'),
                icon: Icons.delete_outline,
                label: 'Delete record',
                onTap: () => remove(row),
              ),
            if (editing != null && data.fromAirtable)
              (
                key: const ValueKey('grid-record-delete-there'),
                icon: Icons.delete_outline,
                label: 'Delete record…',
                onTap: () => editing.tellDelete(context),
              ),
          ],
        ),
    ];

    return AppDialog(
      key: const ValueKey('grid-record-dialog'),
      title: page
          ? name
          : Row(
              children: [
                Expanded(child: name),
                ...buttons,
              ],
            ),
      tools: page ? buttons : const [],
      insetPadding: phone
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
          : null,
      content: SizedBox(
        width: 680,
        // Another record: its own boxes, from the top.
        child: SingleChildScrollView(
          key: ValueKey(_rec),
          // The scroll bar has a place of its own beside the boxes.
          padding: EdgeInsets.only(right: phone || gridTouch ? 0 : 14),
          child: body,
        ),
      ),
      actions: [
        // On a phone's page it's in the ⋯ menu.
        if (!page && editing != null && row != null && data!.mayDelete)
          TextButton.icon(
            key: const ValueKey('grid-record-delete'),
            style: TextButton.styleFrom(foregroundColor: c.negativeFg),
            onPressed: () => remove(row),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const TrText('Delete'),
          ),
        if (widget.another case final another? when editing != null)
          TextButton.icon(
            key: const ValueKey('grid-record-another'),
            onPressed: _adding
                ? null
                : () => _add(another, 'Added. This is the next one.'),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add another'),
          ),
        DismissButton('Close', onPressed: () => Navigator.pop(context)),
      ],
    );
  }

  List<Widget> _details(
    ThemeData theme,
    Clarity c,
    GridData data,
    GridRow row,
    bool phone,
    GridEditing? editing,
  ) {
    if (editing != null) {
      // Everything, empty or not: that's where it's filled in.
      return [
        for (final f in data.fields)
          _field(
            theme,
            c,
            f,
            row,
            phone,
            edit: gridCanEdit(f) ? _editor(theme, c, f, row, editing) : null,
          ),
      ];
    }
    // The name is the title.
    final fields = data.fields.skip(1).toList();
    final filled = [
      for (final f in fields)
        if (row[f] != null) f,
    ];
    final empty = fields.length - filled.length;
    return [
      for (final f in _showEmpty ? fields : filled)
        _field(theme, c, f, row, phone),
      if (empty > 0)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('grid-record-empty'),
            onPressed: () => setState(() => _showEmpty = !_showEmpty),
            child: Text(
              _showEmpty
                  ? 'Hide empty columns'
                  : 'Show $empty empty ${empty == 1 ? 'column' : 'columns'}',
            ),
          ),
        ),
    ];
  }

  Widget _field(
    ThemeData theme,
    Clarity c,
    GridField f,
    GridRow row,
    bool phone, {
    Widget? edit,
  }) {
    final label = Row(
      children: [
        Icon(
          f.sensitive ? Icons.lock_outline : gridTypeIcon(f.type),
          size: 15,
          color: c.textMuted,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            f.name,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ),
      ],
    );
    final actions = gridActions(f, row[f]);
    final plain = edit ?? _value(theme, c, f, row);
    // The same shape with or without them: a box being typed in stays.
    final value = !gridTyped(f) || f.type.isNumber
        ? plain
        : Row(
            children: [
              Expanded(child: plain),
              for (final a in actions)
                IconButton(
                  key: ValueKey('grid-record-${a.key}-${f.id}'),
                  tooltip: a.label,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => a.run(context),
                  icon: Icon(a.icon, size: 18),
                ),
            ],
          );
    final stacked =
        phone || f.type == GridType.longText || f.type == GridType.files;
    return Container(
      key: ValueKey('grid-record-field-${f.id}'),
      padding: EdgeInsets.symmetric(vertical: edit == null ? 9 : 6),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.borderSubtle)),
      ),
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label,
                const SizedBox(height: 4),
                Padding(padding: const EdgeInsets.only(left: 23), child: value),
              ],
            )
          : Row(
              crossAxisAlignment: edit == null
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                Expanded(flex: 2, child: label),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Align(alignment: Alignment.centerLeft, child: value),
                ),
              ],
            ),
    );
  }

  /// Column [f] of [row], to change.
  Widget _editor(
    ThemeData theme,
    Clarity c,
    GridField f,
    GridRow row,
    GridEditing editing,
  ) {
    final v = row[f];
    void save(Object? to) => editing.save(row, {f: to});
    if (gridTyped(f)) {
      return GridTextBox(
        key: ValueKey('grid-edit-${f.id}'),
        field: f,
        value: v,
        onSave: (to, from) => editing.save(row, {f: to}, seen: {f: from}),
        say: editing.say,
        onTyping: (on) => editing.here(row.rec, on ? f.id : null, editing: on),
      );
    }
    if (f.type == GridType.checkbox) {
      return Checkbox(
        key: ValueKey('grid-edit-${f.id}'),
        value: v == true,
        onChanged: (on) => save(on == true ? true : null),
        semanticLabel: f.name,
      );
    }
    if (f.type == GridType.files) {
      return GridFilesBox(
        table: widget.table,
        rec: row.rec,
        field: f,
        editing: editing,
      );
    }
    if (f.type == GridType.links) {
      final open = ref.watch(gridTablesProvider).value ?? const [];
      final may = open.any((t) => t.id == f.linkTable);
      return _links(
        f,
        v,
        onChange: may ? save : null,
        onPick: may ? () => editing.ask(context, row, f) : null,
      );
    }
    return Builder(
      builder: (context) => InkWell(
        key: ValueKey('grid-edit-${f.id}'),
        borderRadius: BorderRadius.circular(Dt.rSm),
        onTap: () {
          final box = context.findRenderObject()! as RenderBox;
          editing.ask(
            context,
            row,
            f,
            near: gridTouch ? null : box.localToGlobal(Offset.zero) & box.size,
          );
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Dt.rSm),
            border: Border.all(color: c.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: v == null
                    ? Text(
                        f.type.isDate ? 'Pick a date' : 'Choose',
                        style: TextStyle(color: c.textMuted),
                      )
                    : f.type.isDate
                    ? Text(_words.text(f, v), style: theme.textTheme.bodyMedium)
                    : _value(theme, c, f, row),
              ),
              if (f.type.isDate && v != null)
                IconButton(
                  key: ValueKey('grid-clear-${f.id}'),
                  tooltip: 'Clear',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => save(null),
                  icon: const Icon(Icons.close, size: 16),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Icon(
                    f.type.isDate ? gridTypeIcon(f.type) : Icons.expand_more,
                    size: 16,
                    color: c.textMuted,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _links(
    GridField f,
    Object? v, {
    ValueChanged<Object?>? onChange,
    VoidCallback? onPick,
  }) => GridLinksBox(
    field: f,
    value: v,
    words: _words,
    onOpen: (rec) => showGridRecord(
      context,
      table: f.linkTable!,
      rec: rec,
      editing: _editing.of(f.linkTable!),
    ),
    onChange: onChange,
    onPick: onPick,
  );

  /// Puts back what [h] changed.
  Future<void> _putBack(
    GridData data,
    GridRow row,
    GridChange h,
    GridEditing editing,
  ) async {
    await editing.save(row, {
      for (final f in _backable(data, row, h)) f: h.before[f.key],
    });
    if (mounted && _history) await _load();
  }

  /// The columns of [h] that can still be put back, and aren't already.
  static List<GridField> _backable(GridData data, GridRow row, GridChange h) =>
      [
        for (final f in data.fields)
          if (gridCanEdit(f) &&
              (h.before.containsKey(f.key) || h.after.containsKey(f.key)) &&
              !gridSameCell(row[f], h.before[f.key]))
            f,
      ];

  Widget _value(ThemeData theme, Clarity c, GridField f, GridRow row) {
    final v = row[f];
    if (v == null) {
      return Text('—', style: TextStyle(color: c.textMuted));
    }
    if (f.type.isChoice) {
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final t in GridWords.choicesOf(f, v)) GridTag(t, wrap: true),
        ],
      );
    }
    if (f.type == GridType.files) {
      return GridFilesBox(table: widget.table, rec: row.rec, field: f);
    }
    if (f.type == GridType.links) return _links(f, v);
    final text = _words.text(f, v);
    return SelectableText(text, style: theme.textTheme.bodyMedium);
  }

  Widget _historyList(
    ThemeData theme,
    Clarity c,
    GridData data,
    GridRow row,
    GridEditing? editing,
  ) {
    final list = _changes;
    if (list == null) {
      return _error == null
          ? const Skeleton(lines: 4)
          : PanelEmpty(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn’t read the history',
              message: describeGridError(_error!),
              actions: [('Try again', _load)],
            );
    }
    if (list.isEmpty) {
      return const PanelEmpty(
        icon: Icons.history,
        title: 'No changes yet',
        message: 'Changes since the table was copied into the app show here.',
      );
    }
    final when = DateFormat('d MMM y, h:mm a');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final h in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    text: h.who.isEmpty ? 'Someone' : h.who,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    children: [
                      TextSpan(
                        text: switch (h.action) {
                          'added' => ' added this record',
                          'deleted' => ' deleted this record',
                          'restored' => ' put this record back',
                          _ => ' made a change',
                        },
                        style: const TextStyle(fontWeight: FontWeight.w400),
                      ),
                    ],
                  ),
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  when.format(h.at),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
                if (h.action == 'changed')
                  for (final f in data.fields)
                    if (h.before.containsKey(f.key) ||
                        h.after.containsKey(f.key))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: _change(theme, c, f, h),
                      ),
                if (editing != null &&
                    h.action == 'changed' &&
                    _backable(data, row, h).isNotEmpty)
                  TextButton.icon(
                    key: ValueKey(
                      'grid-put-back-${h.at.microsecondsSinceEpoch}',
                    ),
                    onPressed: () => _putBack(data, row, h, editing),
                    icon: const Icon(Icons.undo, size: 16),
                    label: const Text('Put back what it was'),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _change(ThemeData theme, Clarity c, GridField f, GridChange h) {
    String say(Object? v) => v == null
        ? 'empty'
        : f.type == GridType.checkbox
        ? 'ticked'
        : _words.text(f, v);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: c.neutralBg.withValues(alpha: .6),
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${f.name}: ',
              style: TextStyle(color: c.textMuted),
            ),
            TextSpan(
              text: say(h.before[f.key]),
              style: TextStyle(
                color: c.textMuted,
                decoration: h.before[f.key] == null
                    ? null
                    : TextDecoration.lineThrough,
              ),
            ),
            const TextSpan(text: '  →  '),
            TextSpan(text: say(h.after[f.key])),
          ],
        ),
        style: theme.textTheme.bodySmall?.copyWith(color: c.text),
      ),
    );
  }
}
