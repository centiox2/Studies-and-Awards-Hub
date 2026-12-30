import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';

/// One thing to pick, as a row.
class PickRow<T> {
  const PickRow(
    this.value, {
    required this.id,
    required this.title,
    this.second,
    this.leading,
  });

  final T value;

  /// Tells it from the others, also when it's found again by other words.
  final String id;
  final String title;
  final String? second;
  final Widget? leading;
}

/// Some rows under a heading ('' for none).
typedef PickGroup<T> = (String heading, List<PickRow<T>> rows);

/// Asks for one or more things (people, chats, tasks, students…) from a
/// list that is searched as one types. With [most] 1 a press picks; else
/// they're ticked and [main] is pressed. Null: cancelled.
Future<List<T>?> pickThings<T>(
  BuildContext context, {
  required String title,
  required String hint,
  required Future<List<PickGroup<T>>> Function(String words) load,
  required String Function(Object e) describe,
  int most = 1,
  String main = 'Choose',
  String Function(int n)? mainFor,
  String none = 'Nothing found.',
  String keys = 'pick',
  PickRow<T>? first,
}) => showAppDialog<List<T>>(
  page: true,
  context: context,
  builder: (_) => _PickDialog<T>(
    title: title,
    hint: hint,
    load: load,
    describe: describe,
    most: most,
    main: mainFor ?? (_) => main,
    none: none,
    keys: keys,
    first: first,
  ),
);

class _PickDialog<T> extends StatefulWidget {
  const _PickDialog({
    required this.title,
    required this.hint,
    required this.load,
    required this.describe,
    required this.most,
    required this.main,
    required this.none,
    required this.keys,
    this.first,
  });

  final String title;
  final String hint;
  final Future<List<PickGroup<T>>> Function(String words) load;
  final String Function(Object e) describe;
  final int most;
  final String Function(int n) main;
  final String none;
  final String keys;

  /// Over the list, until something is searched ("New group").
  final PickRow<T>? first;

  @override
  State<_PickDialog<T>> createState() => _PickDialogState<T>();
}

class _PickDialogState<T> extends State<_PickDialog<T>> {
  final _query = TextEditingController();
  final _chosen = <String, PickRow<T>>{};
  List<PickGroup<T>>? _found;
  String? _error;
  Timer? _typing;

  /// Answers to older searches are dropped.
  int _asked = 0;

  bool get _many => widget.most > 1;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final asked = ++_asked;
    try {
      final found = await widget.load(_query.text.trim());
      if (!mounted || asked != _asked) return;
      setState(() {
        _error = null;
        _found = [
          for (final g in found)
            if (g.$2.isNotEmpty) g,
        ];
      });
    } catch (e) {
      if (mounted && asked == _asked) {
        setState(() => _error = widget.describe(e));
      }
    }
  }

  void _typed(String _) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 250), _search);
    setState(() {});
  }

  void _press(PickRow<T> row) {
    if (!_many) return Navigator.of(context).pop([row.value]);
    if (!_chosen.containsKey(row.id) && _chosen.length >= widget.most) return;
    setState(
      () => _chosen.containsKey(row.id)
          ? _chosen.remove(row.id)
          : _chosen[row.id] = row,
    );
  }

  Widget _row(PickRow<T> row, {bool ticks = true}) {
    final on = _chosen.containsKey(row.id);
    final list = AppListRow(
      key: ValueKey('${widget.keys}-${row.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: Dt.s8),
      leading: _many && ticks
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TickMark(on: on, enabled: on || _chosen.length < widget.most),
                if (row.leading case final leading?) ...[
                  const SizedBox(width: Dt.s12),
                  leading,
                ],
              ],
            )
          : row.leading,
      title: row.title,
      second: row.second,
      onTap: () => _press(row),
    );
    return _many && ticks ? Semantics(checked: on, child: list) : list;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final found = _found;
    final n = _chosen.length;
    final first = _query.text.trim().isEmpty ? widget.first : null;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final lines = <Widget>[
      if (first != null) _row(first, ticks: false),
      if (found != null)
        for (final (heading, rows) in found) ...[
          if (heading.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 14, 8, 4),
              child: GroupHeading(heading),
            ),
          for (final r in rows) _row(r),
        ],
    ];
    return AppDialog(
      key: ValueKey('${widget.keys}-dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      title: Text(widget.title),
      content: SizedBox(
        width: 440,
        height: (MediaQuery.sizeOf(context).height - 300).clamp(200.0, 460.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: ValueKey('${widget.keys}-search'),
              controller: _query,
              autofocus: !context.sizes.isTouch,
              onChanged: _typed,
              decoration: InputDecoration(
                prefixIcon: Icon(AppIcons.search, size: context.sizes.icon),
                hintText: widget.hint,
              ),
            ),
            if (n > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final r in _chosen.values)
                      AppChip(
                        r.title,
                        selected: true,
                        onTap: () => _press(r),
                        onClear: () => _press(r),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: _error != null
                  ? EmptyMessage(
                      icon: AppIcons.problem,
                      title: _error!,
                      compact: true,
                      actions: [AppButton('Try again', onPressed: _search)],
                    )
                  : found == null
                  ? const AppLoading()
                  : lines.isEmpty
                  ? Center(
                      child: Text(
                        widget.none,
                        textAlign: TextAlign.center,
                        style: muted,
                      ),
                    )
                  : Material(
                      type: MaterialType.transparency,
                      child: ListView.builder(
                        itemCount: lines.length,
                        itemBuilder: (_, i) => lines[i],
                      ),
                    ),
            ),
            if (_many && n >= widget.most)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('That’s the most at once.', style: muted),
              ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.of(context).pop()),
        if (_many)
          FilledButton(
            key: ValueKey('${widget.keys}-send'),
            onPressed: n == 0
                ? null
                : () =>
                      Navigator.of(context)
                          .pop([for (final r in _chosen.values) r.value]),
            child: Text(widget.main(n)),
          ),
      ],
    );
  }
}
