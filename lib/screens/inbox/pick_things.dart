import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../design/tone.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';
import '../tables/grid_find.dart' show GridTinted, gridTintPattern;

/// One thing to pick, as a row.
class PickRow<T> {
  const PickRow(
    this.value, {
    required this.id,
    required this.title,
    this.second,
    this.leading,
    this.end,
  });

  final T value;

  /// Tells it from the others, also when it's found again by other words.
  final String id;
  final String title;
  final String? second;
  final Widget? leading;

  /// At the end of the row: an amount.
  final String? end;
}

/// One kind of thing in a list that has several, each found its own way.
class PickTab<T> {
  const PickTab({
    required this.id,
    required this.label,
    required this.hint,
    required this.load,
    this.describe,
    this.none = 'Nothing found. Try fewer letters.',
  });

  final String id;
  final String label;
  final String hint;
  final Future<List<PickGroup<T>>> Function(String words) load;
  final String Function(Object e)? describe;
  final String none;
}

/// A thing's icon on a tile in its colour, at the start of a row.
class PickIcon extends StatelessWidget {
  const PickIcon(this.icon, this.tone, {super.key, this.size = 36});

  final IconData icon;
  final Tone tone;
  final double size;

  @override
  Widget build(BuildContext context) {
    final look = context.clarity.tone(tone);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: look.bg,
        borderRadius: BorderRadius.circular(size * .28),
      ),
      child: Icon(icon, size: size * .54, color: look.fg),
    );
  }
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
  List<PickTab<T>> tabs = const [],
  String? tab,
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
    tabs: tabs,
    tab: tab,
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
    required this.tabs,
    this.tab,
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

  /// Several kinds to switch between, in place of [load], and the first.
  final List<PickTab<T>> tabs;
  final String? tab;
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

  /// Being looked for: what was found before stays until it's here.
  bool _busy = false;

  /// The words the rows on screen were found by.
  String _by = '';
  late PickTab<T>? _tab =
      widget.tabs.where((t) => t.id == widget.tab).firstOrNull ??
      widget.tabs.firstOrNull;
  final _scroll = ScrollController();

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
    _scroll.dispose();
    super.dispose();
  }

  void _switch(PickTab<T> tab) {
    if (tab == _tab) return;
    _typing?.cancel();
    setState(() {
      _tab = tab;
      _found = null;
      _error = null;
    });
    unawaited(_search());
  }

  Future<void> _search() async {
    final asked = ++_asked;
    final words = _query.text.trim();
    final tab = _tab;
    setState(() => _busy = true);
    try {
      final found = await (tab?.load ?? widget.load)(words);
      if (!mounted || asked != _asked) return;
      if (_by != words && _scroll.hasClients) _scroll.jumpTo(0);
      setState(() {
        _busy = false;
        _by = words;
        _error = null;
        _found = [
          for (final g in found)
            if (g.$2.isNotEmpty) g,
        ];
      });
    } catch (e) {
      if (mounted && asked == _asked) {
        setState(() {
          _busy = false;
          _error = (tab?.describe ?? widget.describe)(e);
        });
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

  /// What was looked for, marked in the rows it found.
  RegExp? get _tint =>
      _by.length < 2 ? null : gridTintPattern(_by.split(RegExp(r'\s+')));

  Widget _row(PickRow<T> row, {bool ticks = true}) {
    final on = _chosen.containsKey(row.id);
    final theme = Theme.of(context);
    final c = context.clarity;
    final small = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final tint = ticks ? _tint : null;
    final list = Material(
      key: ValueKey('${widget.keys}-${row.id}'),
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(Dt.rSm),
        onTap: () => _press(row),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: context.sizes.listRow),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: Row(
              children: [
                if (_many && ticks) ...[
                  TickMark(on: on, enabled: on || _chosen.length < widget.most),
                  const SizedBox(width: Dt.s12),
                ],
                if (row.leading case final leading?) ...[
                  leading,
                  const SizedBox(width: Dt.s12),
                ],
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GridTinted(
                        row.title,
                        pattern: tint,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (row.second case final second? when second.isNotEmpty)
                        GridTinted(second, pattern: tint, style: small),
                    ],
                  ),
                ),
                if (row.end case final end?) ...[
                  const SizedBox(width: Dt.s12),
                  Text(
                    end,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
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
                hintText: _tab?.hint ?? widget.hint,
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        key: ValueKey('${widget.keys}-clear'),
                        tooltip: 'Clear',
                        icon: Icon(AppIcons.close, size: context.sizes.icon),
                        onPressed: () {
                          _query.clear();
                          _typed('');
                        },
                      ),
              ),
            ),
            if (widget.tabs.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: Dt.s8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final t in widget.tabs)
                        Padding(
                          padding: const EdgeInsets.only(right: Dt.s6),
                          child: AppChip(
                            t.label,
                            key: ValueKey('${widget.keys}-tab-${t.id}'),
                            selected: t == _tab,
                            onTap: () => _switch(t),
                          ),
                        ),
                    ],
                  ),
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
            // Looking: a line that's there without moving the list.
            SizedBox(
              height: 8,
              child: _busy && found != null
                  ? const Align(
                      child: LinearProgressIndicator(minHeight: 2),
                    ) // style: over the rows, which stay
                  : null,
            ),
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
                        _tab?.none ?? widget.none,
                        textAlign: TextAlign.center,
                        style: muted,
                      ),
                    )
                  : Material(
                      type: MaterialType.transparency,
                      child: ListView.builder(
                        controller: _scroll,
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
