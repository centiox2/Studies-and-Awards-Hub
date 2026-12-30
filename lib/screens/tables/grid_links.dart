import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../services/grid_words.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import 'grid_cells.dart';
import 'grid_editing.dart' show GridEditing, GridKeepPicks, gridTouch;

/// The records a cell of [field] links to, as a list that opens them; with
/// [onChange], links are added and taken off too.
class GridLinksBox extends ConsumerWidget {
  const GridLinksBox({
    super.key,
    required this.field,
    required this.value,
    required this.words,
    required this.onOpen,
    this.onChange,
    this.onPick,
  });

  final GridField field;
  final Object? value;
  final GridWords words;

  /// Opens a record of the other table.
  final ValueChanged<String> onOpen;

  /// The links are now these (null: none).
  final ValueChanged<Object?>? onChange;

  /// Asks which records to link to.
  final VoidCallback? onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final linked = words.linked(field, value);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    if (linked == null) {
      final open = ref.watch(gridTablesProvider).value ?? const [];
      return Text(
        value == null
            ? '—'
            : open.any((t) => t.id == field.linkTable)
            ? words.text(field, value)
            : '${words.text(field, value)}, in a table that isn’t open to you',
        style: muted,
      );
    }
    final all = value is List ? value! as List : const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (linked.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final r in linked)
                GridLinkChip(
                  r.name,
                  key: ValueKey('grid-link-${field.id}-${r.rec}'),
                  onOpen: () => onOpen(r.rec),
                  onRemove: onChange == null
                      ? null
                      : () {
                          final left = [
                            for (final x in all)
                              if (x != r.rec) x,
                          ];
                          onChange!(left.isEmpty ? null : left);
                        },
                ),
            ],
          )
        else if (onPick == null)
          Text('—', style: TextStyle(color: c.textMuted)),
        if (onPick != null)
          TextButton.icon(
            key: ValueKey('grid-link-add-${field.id}'),
            onPressed: onPick,
            icon: const Icon(Icons.add, size: 16),
            label: Text(
              field.single
                  ? (linked.isEmpty ? 'Link a record' : 'Link another instead')
                  : 'Link records',
            ),
          ),
      ],
    );
  }
}

/// Which records of the other table a cell links to. Null when cancelled.
/// With [editing], one that isn't there yet can be added. [find]: typed
/// already, to look for.
Future<({Object? value})?> showGridLinks(
  BuildContext context,
  GridField field,
  Object? value, {
  GridEditing? editing,
  String? find,
}) => showAppDialog<({Object? value})>(
  page: true,
  context: context,
  builder: (_) => _LinksDialog(
    field: field,
    value: value,
    editing: editing?.of(field.linkTable!),
    find: find,
  ),
);

class _LinksDialog extends ConsumerStatefulWidget {
  const _LinksDialog({
    required this.field,
    required this.value,
    this.editing,
    this.find,
  });
  final GridField field;
  final Object? value;

  /// Of the other table.
  final GridEditing? editing;
  final String? find;

  @override
  ConsumerState<_LinksDialog> createState() => _LinksDialogState();
}

class _LinksDialogState extends ConsumerState<_LinksDialog> {
  static const _most = 500;

  late final _find = TextEditingController(text: widget.find)
    ..selection = TextSelection.collapsed(offset: widget.find?.length ?? 0);
  bool _adding = false;
  String? _error;

  /// In the order they were linked. Deleted ones too, though they don't
  /// show: put back, they're linked again.
  late final List<String> _chosen = [
    for (final r in switch (widget.value) {
      final List l => l,
      _ => const [],
    })
      '$r',
  ];

  /// Those linked when it was opened come first, and stay in their place.
  late final Set<String> _before = {..._chosen};

  late final int _table = widget.field.linkTable!;

  @override
  void initState() {
    super.initState();
    // Read before: only what's new.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(gridDataProvider(_table)).hasValue) {
        ref.read(gridDataProvider(_table).notifier).refresh().ignore();
      }
    });
  }

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  void _close() => Navigator.pop<({Object? value})>(context, (
    value: _chosen.isEmpty ? null : [..._chosen],
  ));

  /// Adds a record called [name] to the other table, and links it.
  Future<void> _add(String name) async {
    if (_adding) return;
    setState(() {
      _adding = true;
      _error = null;
    });
    try {
      final rec = await widget.editing!.addNamed(name);
      if (!mounted) return;
      _find.clear();
      _tap(rec);
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = describeGridError(e));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  void _tap(String rec) {
    if (widget.field.single) {
      final on = _chosen.contains(rec);
      _chosen.clear();
      if (!on) _chosen.add(rec);
      return _close();
    }
    setState(() {
      if (!_chosen.remove(rec) && _chosen.length < _most) _chosen.add(rec);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final async = ref.watch(gridDataProvider(_table));
    final data = gridDataShown(async);
    final words = ref.watch(gridWordsProvider(_table));
    final table = ref
        .watch(gridTablesProvider)
        .value
        ?.where((t) => t.id == _table)
        .firstOrNull;

    final Widget body;
    if (data == null) {
      body = async.hasError
          ? PanelEmpty(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn’t read the records',
              message: describeGridError(async.error!),
              actions: [
                ('Try again', () => ref.invalidate(gridDataProvider(_table))),
              ],
            )
          : const Skeleton(lines: 6);
    } else {
      final found = gridShown(
        data,
        GridViewConfig.standard,
        search: _find.text,
        words: words,
      ).rows;
      final rows = [
        for (final r in found)
          if (_before.contains(r.rec)) r,
        for (final r in found)
          if (!_before.contains(r.rec)) r,
      ];
      // What tells two records of the same name apart.
      final others = [
        for (final f in data.fields.skip(1))
          if (f.type != GridType.files &&
              f.type != GridType.links &&
              f.type != GridType.checkbox)
            f,
      ];
      body = rows.isEmpty
          ? Center(
              child: Text(
                data.rows.isEmpty ? 'No records yet' : 'No record like that',
                style: TextStyle(color: c.textMuted),
              ),
            )
          : ListView.builder(
              key: const ValueKey('grid-links-list'),
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final r = rows[i];
                final on = _chosen.contains(r.rec);
                final about = [
                  for (final f in others)
                    if (r[f] != null) words.text(f, r[f]).trim(),
                ].take(3).join(' · ').replaceAll(RegExp(r'\s*\n\s*'), ' ');
                return Semantics(
                  selected: on,
                  button: true,
                  child: Material(
                    color: on ? c.accentSoft : Colors.transparent,
                    borderRadius: BorderRadius.circular(Dt.rSm),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: ValueKey('grid-links-${r.rec}'),
                      onTap: () => _tap(r.rec),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    words.name(data, r),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  if (about.isNotEmpty)
                                    Text(
                                      about,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(color: c.textMuted),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Icon(
                              on ? Icons.check : Icons.add,
                              size: 18,
                              color: on ? c.accent : c.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
    }
    final name = _find.text.trim();
    final mayAdd =
        data != null &&
        name.isNotEmpty &&
        (widget.editing?.mayAddNamed ?? false) &&
        !data.rows.any(
          (r) => words.name(data, r).toLowerCase() == name.toLowerCase(),
        );
    // Deleted ones don't count: they don't show either.
    final n = data == null
        ? _chosen.length
        : _chosen.where(data.rowByRec.containsKey).length;
    final dialog = AppDialog(
      key: const ValueKey('grid-links-dialog'),
      title: Text(widget.field.name),
      content: SizedBox(
        width: 480,
        height: math.min(MediaQuery.sizeOf(context).height * .6, 460),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('grid-links-find'),
              controller: _find,
              // On a phone the keyboard would cover the records.
              autofocus: !gridTouch,
              selectAllOnFocus: false,
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(
                isDense: true,
                hintText: table == null
                    ? 'Find a record'
                    : 'Find in ${table.name}',
                prefixIcon: const Icon(Icons.search, size: 18),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(child: body),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(error, style: TextStyle(color: c.negativeFg)),
              ),
            if (mayAdd)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('grid-links-add'),
                    onPressed: _adding ? null : () => _add(name),
                    icon: _adding
                        ? const SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add, size: 16),
                    label: Text(
                      'Add “$name”${table == null ? '' : ' to ${table.name}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        if (!widget.field.single)
          FilledButton(
            key: const ValueKey('grid-links-done'),
            onPressed: data == null ? null : _close,
            child: Text(n == 0 ? 'Link none' : 'Link $n'),
          ),
      ],
    );
    return widget.field.single || data == null
        ? dialog
        : GridKeepPicks(onKeep: _close, child: dialog);
  }
}
