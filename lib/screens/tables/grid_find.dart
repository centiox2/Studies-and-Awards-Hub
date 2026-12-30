import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../widgets/app_dialog.dart';
import '../../design/app_theme.dart';
import '../../services/grid_search.dart';
import '../../services/grid_tables.dart' show gridServiceProvider;
import '../../services/grid_view_config.dart' show gridSearchTerms;
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import 'grid_editing.dart' show gridTouch;

/// Finds a record in any table: by a name, a phone number, an email or
/// whatever else a record holds. The online database looks, in the tables
/// and fields the person may see. Opens on [query].
Future<void> showGridFind(BuildContext context, {String query = ''}) =>
    showAppDialog<void>(
      page: true,
      context: context,
      barrierColor: context.clarity.scrim,
      builder: (_) => _GridFindDialog(query: query),
    );

/// A record chosen in any table, found the same way: not one of [without]
/// (table and record). Null: none.
Future<GridPicked?> pickGridRecord(
  BuildContext context, {
  String query = '',
  Set<(int, String)> without = const {},
}) => showAppDialog<GridPicked>(
  page: true,
  context: context,
  barrierColor: context.clarity.scrim,
  builder: (_) => _GridFindDialog(query: query, without: without),
);

/// A record, with its name and its table's.
typedef GridPicked = ({int table, String tableName, String rec, String name});

/// What finds [terms] in a text: a number is found however it's spaced
/// ("0712 345 678" by 0712345678), as the online database does.
RegExp? gridTintPattern(List<String> terms) {
  final parts = <String>{};
  for (final t in terms) {
    parts.add(RegExp.escape(t));
    final digits = t.replaceAll(RegExp(r'[\s().,+-]'), '');
    if (digits.length < 3 || !RegExp(r'^\d+$').hasMatch(digits)) continue;
    String spaced(String d) => d.split('').join(r'[\s().,-]*');
    parts.add(spaced(digits));
    if (digits.length < 9) continue;
    // 0712… and +254712… are the same phone.
    if (digits.startsWith('0')) parts.add(spaced(digits.substring(1)));
    if (digits.startsWith('254')) parts.add(spaced(digits.substring(3)));
  }
  if (parts.isEmpty) return null;
  // The longest first: "+254 712" rather than "712" in it.
  final longest = parts.toList()..sort((a, b) => b.length - a.length);
  return RegExp(longest.join('|'), caseSensitive: false);
}

/// [text] with the words looked for tinted, as the cells of a sheet are.
class GridTinted extends StatelessWidget {
  const GridTinted(
    this.text, {
    super.key,
    required this.pattern,
    this.before,
    this.style,
    this.maxLines = 1,
  });

  final String text;
  final RegExp? pattern;

  /// Said before it, never tinted: the field's name.
  final InlineSpan? before;
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint = TextStyle(
      backgroundColor: const Color(0xFFFFC93C)
          .withValues(alpha: dark ? .32 : .45),
    );
    final spans = <InlineSpan>[?before];
    var at = 0;
    for (final m in pattern?.allMatches(text) ?? const <RegExpMatch>[]) {
      if (m.end == m.start) continue;
      if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
      spans.add(TextSpan(text: m[0], style: tint));
      at = m.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return Text.rich(
      TextSpan(children: spans),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}

class _GridFindDialog extends ConsumerStatefulWidget {
  const _GridFindDialog({required this.query, this.without});
  final String query;

  /// Choosing a record: those that are chosen already. Null: opening one.
  final Set<(int, String)>? without;

  @override
  ConsumerState<_GridFindDialog> createState() => _GridFindDialogState();
}

class _GridFindDialogState extends ConsumerState<_GridFindDialog> {
  static const _wait = Duration(milliseconds: 300);

  /// How many of one table's records are read when all are asked for.
  static const _more = 50;

  late final _text = TextEditingController(text: widget.query);
  final _scroll = ScrollController();
  final _rowKeys = <int, GlobalKey>{};
  Timer? _timer;

  /// Counts the searches asked for: an answer to an older one is dropped.
  int _asked = 0;
  bool _busy = false;
  Object? _error;

  /// What was found, and the words it was found by.
  List<GridFoundTable> _found = const [];
  String _foundBy = '';

  /// The table more is being read of, and the one that couldn't be.
  int? _moreOf;
  (int, String)? _moreError;
  int _highlight = 0;

  String get _query => _text.text.trim().replaceAll(RegExp(r'\s+'), ' ');
  bool get _short => _query.length < gridSearchLetters;

  @override
  void initState() {
    super.initState();
    if (!_short) _search();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _typed() {
    _timer?.cancel();
    // Whatever is on its way is for other words.
    _asked++;
    setState(() {
      _highlight = 0;
      _moreOf = null;
      _moreError = null;
      _error = null;
      if (_short) {
        _busy = false;
        _found = const [];
        _foundBy = '';
      } else {
        _busy = _query != _foundBy;
      }
    });
    if (_busy) _timer = Timer(_wait, _search);
  }

  Future<void> _search() async {
    _timer?.cancel();
    _timer = null;
    final q = _query, asked = ++_asked;
    setState(() {
      _busy = true;
      _error = null;
      _moreOf = null;
    });
    try {
      final found = await ref.read(gridServiceProvider).search(q);
      if (!mounted || asked != _asked) return;
      setState(() {
        _busy = false;
        _found = found;
        _foundBy = q;
        _highlight = 0;
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } catch (e) {
      if (!mounted || asked != _asked) return;
      setState(() {
        _busy = false;
        _error = e;
        _found = const [];
        _foundBy = '';
      });
    }
  }

  /// Reads more of what was found in one table.
  Future<void> _showMore(GridFoundTable t) async {
    if (_moreOf != null || _busy) return;
    final asked = _asked;
    setState(() {
      _moreOf = t.id;
      _moreError = null;
    });
    try {
      final more = await ref
          .read(gridServiceProvider)
          .search(_foundBy, table: t.id, limit: _more);
      if (!mounted || asked != _asked) return;
      setState(() {
        _found = [
          for (final x in _found)
            if (x.id != t.id)
              x
            else
              ?more.where((m) => m.id == t.id).firstOrNull,
        ];
      });
    } catch (e) {
      if (!mounted || asked != _asked) return;
      setState(() => _moreError = (t.id, describeGridSearchError(e)));
    } finally {
      if (mounted && asked == _asked) setState(() => _moreOf = null);
    }
  }

  bool _chosen(GridFoundTable t, GridFoundRecord r) =>
      widget.without?.contains((t.id, r.rec)) ?? false;

  void _open(GridFoundTable t, GridFoundRecord r) {
    if (widget.without != null) {
      if (_chosen(t, r)) return;
      Navigator.of(context)
          .pop((table: t.id, tableName: t.name, rec: r.rec, name: r.name));
      return;
    }
    openGridRecordAt(ref, t.id, r.rec);
    Navigator.of(context).pop();
  }

  KeyEventResult _key(List<VoidCallback> rows, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is! KeyDownEvent) return KeyEventResult.handled;
      // What shows may be for other words still: those first.
      if (_busy) {
        if (_timer != null) _search();
      } else if (rows.isNotEmpty) {
        rows[_highlight.clamp(0, rows.length - 1)]();
      }
      return KeyEventResult.handled;
    }
    final step = switch (key) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => 0,
    };
    if (step == 0 || rows.isEmpty) return KeyEventResult.ignored;
    final before = _highlight.clamp(0, rows.length - 1);
    setState(() => _highlight = (before + step) % rows.length);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = mounted ? _rowKeys[_highlight]?.currentContext : null;
      if (row == null) return;
      Scrollable.ensureVisible(
        row,
        alignmentPolicy: _highlight >= before
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final phone = MediaQuery.sizeOf(context).width < 600;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final number = NumberFormat.decimalPattern('en');
    final pattern = gridTintPattern(gridSearchTerms(_foundBy));
    final side = phone ? 16.0 : 20.0;

    // What the arrows go through, and what Enter does there.
    final runs = <VoidCallback>[];
    Widget choice(Key key, VoidCallback run, Widget child) {
      final i = runs.length;
      runs.add(run);
      return KeyedSubtree(
        key: _rowKeys.putIfAbsent(i, GlobalKey.new),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: side - 10),
          child: Material(
            key: key,
            color: i == _highlight && !gridTouch
                ? c.selectedBg
                : Colors.transparent,
            borderRadius: BorderRadius.circular(Dt.rSm),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: run,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: gridTouch ? 48 : 36),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    heightFactor: 1,
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget record(GridFoundTable t, GridFoundRecord r) => choice(
      ValueKey('grid-find-${t.id}-${r.rec}'),
      () => _open(t, r),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          GridTinted(
            r.name,
            pattern: pattern,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w500,
              color: _chosen(t, r) ? c.textMuted : null,
            ),
          ),
          if (_chosen(t, r)) Text('Linked already', style: muted),
          for (final h in r.hits.where((h) => h.text != r.name).take(3))
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: GridTinted(
                h.text,
                pattern: pattern,
                before: TextSpan(
                  text: '${h.name}  ',
                  style: TextStyle(color: c.textMuted),
                ),
                maxLines: 2,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: c.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );

    List<Widget> table(GridFoundTable t) {
      final left = t.total - t.records.length;
      return [
        Padding(
          padding: EdgeInsets.fromLTRB(side, 14, side, 4),
          child: Row(
            children: [
              Icon(Icons.table_chart_outlined, size: 15, color: c.textMuted),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  t.name,
                  key: ValueKey('grid-find-table-${t.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: c.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(number.format(t.total), style: Dt.tab(muted!)),
            ],
          ),
        ),
        for (final r in t.records) record(t, r),
        if (_moreError case (final id, final why) when id == t.id)
          Padding(
            padding: EdgeInsets.fromLTRB(side, 4, side, 0),
            child: Text(
              why,
              style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
            ),
          ),
        if (left > 0 && t.records.length < _more)
          choice(
            ValueKey('grid-find-more-${t.id}'),
            () => _showMore(t),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_moreOf == t.id) ...[
                  const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    '${number.format(left)} more in this table',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.accent,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          )
        else if (left > 0)
          Padding(
            padding: EdgeInsets.fromLTRB(side, 4, side, 0),
            child: Text(
              'The first ${t.records.length} of ${number.format(t.total)}. '
              'Type more to find the one you want.',
              style: muted,
            ),
          ),
      ];
    }

    Widget message(
      IconData icon,
      String title,
      String text, {
      bool again = false,
    }) => SingleChildScrollView(
      child: PanelEmpty(
        icon: icon,
        title: title,
        message: text,
        actions: [if (again) ('Try again', _search)],
      ),
    );

    final Widget found;
    if (_short) {
      found = message(
        Icons.manage_search,
        widget.without == null ? 'Search every table' : 'Link a record',
        'Type a name, a phone number, an email or anything else a record '
        'holds. Two letters or more.',
      );
    } else if (_error case final e?) {
      found = message(
        Icons.cloud_off_outlined,
        'Couldn’t search',
        describeGridSearchError(e),
        again: true,
      );
    } else if (_found.isEmpty && _foundBy.isNotEmpty && !_busy) {
      found = message(
        Icons.search_off,
        'No record with “$_foundBy”',
        'It was looked for in every table and field you can see. Try fewer '
            'words, or a part of one.',
      );
    } else {
      found = SingleChildScrollView(
        key: const ValueKey('grid-find-results'),
        controller: _scroll,
        padding: const EdgeInsets.only(bottom: 14),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final t in _found) ...table(t),
            if (_found.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Searching…',
                  textAlign: TextAlign.center,
                  style: muted,
                ),
              ),
          ],
        ),
      );
    }

    final body = Focus(
      onKeyEvent: (_, event) => _key(runs, event),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              phone ? 4 : 12,
              phone ? 8 : 10,
              12,
              10,
            ),
            child: Row(
              children: [
                if (phone) const PhoneBackButton(),
                Expanded(
                  child: TextField(
                    key: const ValueKey('grid-find-text'),
                    controller: _text,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => _typed(),
                    // A phone's own search key: now, not in a moment.
                    onSubmitted: (_) {
                      if (_timer != null) _search();
                    },
                    decoration: InputDecoration(
                      isDense: !phone,
                      hintText: widget.without == null
                          ? 'Search every table'
                          : 'Find a record to link',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      suffixIcon: _text.text.isEmpty
                          ? null
                          : IconButton(
                              key: const ValueKey('grid-find-clear'),
                              tooltip: 'Clear',
                              onPressed: () {
                                _text.clear();
                                _typed();
                              },
                              icon: const Icon(Icons.close, size: 16),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 2,
            child: _busy
                ? const LinearProgressIndicator(minHeight: 2)
                : ColoredBox(color: c.border),
          ),
          Flexible(child: found),
          if (!phone && !gridTouch)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: Text(
                '↑↓ to move · Enter to ${widget.without == null ? 'open' : 'link'} · '
                'Esc to close',
                style: theme.textTheme.labelSmall?.copyWith(color: c.textMuted),
              ),
            ),
        ],
      ),
    );
    if (phone) {
      // A page of its own, with its way back over it.
      return Dialog.fullscreen(
        key: const ValueKey('grid-find'),
        child: OwnPhoneBar(child: SafeArea(child: body)),
      );
    }
    return Dialog(
      key: const ValueKey('grid-find'),
      alignment: const Alignment(0, -.6),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 640),
        child: body,
      ),
    );
  }
}
