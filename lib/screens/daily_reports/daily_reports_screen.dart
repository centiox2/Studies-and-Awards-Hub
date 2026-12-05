import '../../widgets/motion.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_report_export.dart';
import '../../services/daily_reports_service.dart';
import '../../services/export_actions.dart';
import '../../state/app_state.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/kept_pages.dart';
import 'add_box.dart';
import 'report_editor.dart';
import 'report_ui.dart';
import 'side_panel.dart';
import 'task_board.dart';
import 'task_detail.dart';
import 'wrap_up.dart';

/// Daily reports, as tasks.
///
/// - Your day: add work, see your open tasks with one main action each
///   (Mark done), what came back to you, and what you sent today.
/// - Sent for review: what you've sent over the last 60 days, by day.
/// - To review (heads, managers, admins, the director, and anyone who
///   assigned work): approve submitted work or return it with a comment.
/// - Team (the same people): figures, who has reported, department totals,
///   everyone's tasks, assigning and exports.
class DailyReportsScreen extends ConsumerStatefulWidget {
  const DailyReportsScreen({super.key});

  @override
  ConsumerState<DailyReportsScreen> createState() => _DailyReportsScreenState();
}

enum _Tab { day, sent, review, team }

/// From this content width the side panel sits beside the page (two
/// thirds and one third, as on the Overview); narrower, there's no panel.
const double _panelFrom = 1000;

class _DailyReportsScreenState extends ConsumerState<DailyReportsScreen> {
  _Tab? _tab;
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'task search');
  final _addFocus = FocusNode(debugLabel: 'add a task');
  Timer? _searchDebounce;
  String _query = '';

  /// The search box shows once the search button (or /) is pressed.
  bool _searchOpen = false;

  void _openSearch() {
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchDebounce?.cancel();
    _search.clear();
    setState(() {
      _query = '';
      _searchOpen = false;
    });
  }

  /// While this page is open, checks for news more often than the badge
  /// does elsewhere, so a submission or a return shows within seconds.
  Timer? _live;
  static const liveEvery = Duration(seconds: 15);

  @override
  void initState() {
    super.initState();
    _onFocusRequest(ref.read(reportFocusProvider));
    _live = Timer.periodic(liveEvery, (_) {
      // Kept open in the background: the shell's badge check is enough.
      if (mounted && PageActivity.read(context)) {
        ref.read(reportBadgeProvider.notifier).refresh();
      }
    });
  }

  bool _active = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = PageActivity.of(context);
    // Back on this page: catch up at once instead of at the next tick.
    if (active && !_active) {
      Future.microtask(() {
        if (mounted) ref.read(reportBadgeProvider.notifier).refresh();
      });
    }
    _active = active;
  }

  @override
  void dispose() {
    _live?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    _addFocus.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  /// N or the 4 pm reminder: Your day, cursor in the add box. /: search.
  void _onFocusRequest(ReportFocus? f) {
    if (f == ReportFocus.quickLine) {
      _tab = _Tab.day;
      _query = '';
      _search.clear();
      _searchOpen = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _addFocus.requestFocus();
        ref.read(reportFocusProvider.notifier).done();
      });
    } else if (f == ReportFocus.search) {
      _searchOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _searchFocus.requestFocus();
        ref.read(reportFocusProvider.notifier).done();
      });
    }
  }

  static _Tab _firstTab(ReportsMeta meta) =>
      meta.seesOthers && meta.myDepartmentId == null ? _Tab.team : _Tab.day;

  void _onSearch(String text) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _query = text.trim());
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(reportFocusProvider, (_, f) {
      if (f != null) setState(() => _onFocusRequest(f));
    });
    // Something saved offline was refused when sent: say why, once.
    ref.listen(reportOutboxProvider, (_, _) {
      final outbox = ref.read(reportOutboxProvider.notifier);
      final why = outbox.refused;
      if (why != null) {
        outbox.refused = null;
        _snack(context, 'Something saved offline couldn’t be sent: $why');
      }
    });
    // Something changed elsewhere (work sent for review, a task returned
    // or assigned): reload what's shown.
    ref.listen(reportBadgeProvider, (before, after) {
      if (before == null || after == null) return;
      if (before.toReview != after.toReview || after.unread > before.unread) {
        ref.read(reportsChangedProvider.notifier).bump();
      }
    });
    final start = ref.watch(reportViewProvider);
    final badge = ref.watch(reportBadgeProvider) ?? start?.badge;
    if (start == null) {
      final error = ref.read(reportStartProvider.notifier).error;
      if (error != null) {
        return EmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'Daily reports aren’t available right now',
          message: describeReportError(error),
          actionLabel: 'Try again',
          onAction: () => ref.read(reportStartProvider.notifier).refresh(),
        );
      }
      return const _Skeleton();
    }
    final meta = start.meta;

    return LayoutBuilder(
      builder: (context, viewport) {
        final phone = viewport.maxWidth < 600;
        final waiting = badge?.toReview ?? 0;
        final tabs = <(_Tab, String)>[
          (_Tab.day, 'Your day'),
          (_Tab.sent, phone ? 'Sent' : 'Sent for review'),
          if (meta.reviews)
            (
              _Tab.review,
              phone
                  ? 'Review${waiting == 0 ? '' : ' $waiting'}'
                  : 'To review${waiting == 0 ? '' : ' ($waiting)'}',
            ),
          if (meta.seesOthers) (_Tab.team, 'Team'),
        ];
        var tab = _tab ?? _firstTab(meta);
        if (!tabs.any((t) => t.$1 == tab)) tab = _Tab.day;
        final pad = clarityHPad(context);
        final frame = (viewport.maxWidth - pad * 2).clamp(
          0.0,
          Dt.contentMaxWidth,
        );
        // The board needs the width: no side panel beside it.
        final board =
            !phone &&
            tab == _Tab.day &&
            _query.isEmpty &&
            ref.watch(reportBoardProvider);
        final withPanel = !phone && frame >= _panelFrom && !board;
        final showSearch = _searchOpen || _query.isNotEmpty;
        final searchField = TextField(
          key: const ValueKey('task-search'),
          controller: _search,
          focusNode: _searchFocus,
          onChanged: _onSearch,
          textInputAction: TextInputAction.search,
          onTapOutside: (_) {
            if (_search.text.isEmpty && _searchOpen) _closeSearch();
          },
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search, size: 18),
            hintText: 'Search tasks: words, a name or #123',
            suffixIcon: IconButton(
              key: const ValueKey('search-close'),
              tooltip: 'Close search',
              onPressed: _closeSearch,
              icon: const Icon(Icons.close, size: 16),
            ),
          ),
        );
        final tools = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!showSearch)
              IconButton(
                key: const ValueKey('search-open'),
                tooltip: 'Search tasks (/)',
                onPressed: _openSearch,
                icon: const Icon(Icons.search, size: 20),
              ),
            if (!phone)
              IconButton(
                key: const ValueKey('reports-refresh'),
                tooltip: 'Refresh',
                onPressed: () =>
                    ref.read(reportStartProvider.notifier).refresh(),
                icon: const Icon(Icons.refresh, size: 20),
              ),
          ],
        );
        return RefreshIndicator(
          onRefresh: () => ref.read(reportStartProvider.notifier).refresh(),
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(pad, 4, pad, 48),
            // Full width under the page title, as on the app's other pages.
            child: _Frame(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  UnderlineTabs<_Tab>(
                    key: const ValueKey('reports-tab'),
                    wrapTabs: phone,
                    tabs: tabs,
                    selected: tab,
                    trailing: tools,
                    segmentedWithTrailing: true,
                    onChanged: (v) => setState(() => _tab = v),
                  ),
                  if (showSearch) ...[const SizedBox(height: 12), searchField],
                  const SizedBox(height: 20),
                  _WithPanel(
                    panel: !withPanel
                        ? null
                        : ReportSidePanel(
                            start: start,
                            toReview: waiting,
                            onOpen: (t) => _openTask(context, ref, meta, t),
                            onReview: () => setState(() {
                              _tab = _Tab.review;
                              if (_query.isNotEmpty || _searchOpen) {
                                _searchDebounce?.cancel();
                                _search.clear();
                                _query = '';
                                _searchOpen = false;
                              }
                            }),
                          ),
                    child: _query.isNotEmpty
                        ? _SearchResults(meta: meta, query: _query)
                        : switch (tab) {
                            _Tab.day => _YourDay(
                              start: start,
                              phone: phone,
                              board: board,
                              addFocus: _addFocus,
                            ),
                            _Tab.sent => _SentTab(start: start),
                            _Tab.review => _ReviewTab(meta: meta),
                            _Tab.team => _TeamTab(meta: meta, phone: phone),
                          },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The page, with the side panel on its right when there's room: two
/// thirds and one third, as the Overview's main and side cards.
class _WithPanel extends StatelessWidget {
  const _WithPanel({required this.child, required this.panel});

  final Widget child;
  final Widget? panel;

  @override
  Widget build(BuildContext context) {
    if (panel == null) return child;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 2, child: child),
        const SizedBox(width: Dt.gap),
        Expanded(child: panel!),
      ],
    );
  }
}

/// Where the page's header is (centred at the app's widest).
class _Frame extends StatelessWidget {
  const _Frame({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
      child: Align(alignment: Alignment.topLeft, child: child),
    ),
  );
}

/// Grey shapes where the page will be, while the first copy loads.
class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) {
    final c = Clarity.of(Theme.of(context));
    Widget box(double h, {double? w}) => Container(
      height: h,
      width: w,
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: c.track,
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
    );
    final pad = clarityHPad(context);
    return _Frame(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: Padding(
          key: const ValueKey('reports-skeleton'),
          padding: EdgeInsets.fromLTRB(pad, 16, pad, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              box(36, w: 380),
              const SizedBox(height: 8),
              box(56),
              box(72),
              box(180),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------- Shared bits ---

int _urgencyRank(TaskUrgency u) => TaskUrgency.values.length - u.index;

/// Most urgent first, then soonest due, then newest.
List<ActivityReport> _byUrgency(Iterable<ActivityReport> tasks) =>
    [...tasks]..sort((a, b) {
      final u = _urgencyRank(a.urgency).compareTo(_urgencyRank(b.urgency));
      if (u != 0) return u;
      final x = a.dueDate, y = b.dueDate;
      if (x != y) {
        if (x == null) return 1;
        if (y == null) return -1;
        return x.compareTo(y);
      }
      return (b.id ?? 0).compareTo(a.id ?? 0);
    });

/// Blocked or overdue first, then by urgency and due date.
List<ActivityReport> _openOrder(Iterable<ActivityReport> tasks, DateTime t) {
  final sorted = _byUrgency(tasks);
  bool first(ActivityReport x) =>
      x.status == ReportStatus.blocked || x.isOverdue(t);
  return [...sorted.where(first), ...sorted.where((x) => !first(x))];
}

void _snack(BuildContext context, String text) =>
    reportSnack(ScaffoldMessenger.of(context), text);

/// Who gave it to them ("Assigned by Ellis"), when someone did.
String _assignedText(ActivityReport t, ReportsMeta meta) {
  if (!t.isAssigned) return '';
  if (t.assignedBy == meta.myId) {
    return t.userId == meta.myId ? '' : 'Assigned by you';
  }
  return 'Assigned by ${t.assignedByName.isEmpty ? 'a manager' : t.assignedByName}';
}

/// Opens a task. One saved on this device only opens once it's sent;
/// one refused online offers to discard it.
Future<void> _openTask(
  BuildContext context,
  WidgetRef ref,
  ReportsMeta meta,
  ActivityReport t,
) async {
  if (!t.pending) {
    await showReportDetails(context, meta: meta, report: t);
    return;
  }
  final outbox = ref.read(reportOutboxProvider.notifier);
  final why = outbox.refusals[t.id];
  if (why == null) {
    _snack(
      context,
      'Not sent yet. It opens once you’re back online and it has been sent.',
    );
    return;
  }
  final discard = await showAppDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Not sent'),
      content: Text(
        '“${t.description}” couldn’t be saved online: $why\n\n'
        'It stays on this device and is tried again with the others. '
        'Discard it if it isn’t needed any more.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Keep'),
        ),
        FilledButton(
          key: const ValueKey('discard-queued'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Discard'),
        ),
      ],
    ),
  );
  if (discard == true && t.id != null) outbox.cancel(t.id!);
}

/// A row for a task in the team, search and review lists.
Widget _taskRow(
  BuildContext context,
  WidgetRef ref,
  ReportsMeta meta,
  ActivityReport t, {
  bool showPerson = true,
}) {
  final theme = Theme.of(context);
  final today = meta.today;
  return ReportRow(
    tapKey: t.id == null ? null : ValueKey('report-${t.id}'),
    leading: StatusTag.of(t, theme),
    title: t.description,
    urgency: t.urgency,
    meta: [
      if (showPerson && t.userId != meta.myId)
        [t.userName, t.departmentName].where((s) => s.isNotEmpty).join(', '),
      if (t.review == ReviewState.none)
        dueText(t, today)
      else
        sentText(t, today),
      _assignedText(t, meta),
      if (t.status == ReportStatus.blocked && t.blocker.isNotEmpty)
        'Blocked: ${t.blocker}',
      countsText(t, meta.department(t.departmentId)),
    ],
    metaColor: t.isOverdue(today) ? negativeTag(theme).fg : null,
    onTap: () => _openTask(context, ref, meta, t),
  );
}

// --------------------------------------------------------------- Search ---

class _SearchResults extends ConsumerStatefulWidget {
  const _SearchResults({required this.meta, required this.query});
  final ReportsMeta meta;
  final String query;

  @override
  ConsumerState<_SearchResults> createState() => _SearchResultsState();
}

class _SearchResultsState extends ConsumerState<_SearchResults> {
  List<ActivityReport>? _results;
  Object? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_SearchResults old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _load();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() => _error = null);
    try {
      final r = await ref
          .read(dailyReportsProvider)
          .list(ReportFilter(search: widget.query, limit: 200));
      if (mounted && seq == _seq) setState(() => _results = r);
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(reportsChangedProvider, (_, _) => _load());
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Dt.textMuted(Theme.of(context)));
    final results = _results;
    if (_error != null) return Text(describeReportError(_error!), style: muted);
    if (results == null) return const LinearProgressIndicator();
    return Column(
      key: const ValueKey('search-results'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReportHeading(
          '${results.length} task${results.length == 1 ? '' : 's'} '
          'matching “${widget.query}”',
        ),
        const SizedBox(height: 8),
        ReportList(
          empty: const ListEmpty(
            'Nothing matches. Try fewer words, a person’s name, or a task '
            'number like #12.',
          ),
          children: [
            for (final t in results) _taskRow(context, ref, widget.meta, t),
          ],
        ),
      ],
    );
  }
}

// ------------------------------------------------------------- Your day ---

class _YourDay extends ConsumerStatefulWidget {
  const _YourDay({
    required this.start,
    required this.phone,
    required this.addFocus,
    this.board = false,
  });

  final ReportsStart start;
  final bool phone;
  final FocusNode addFocus;

  /// Shown as a board of columns rather than a list.
  final bool board;

  @override
  ConsumerState<_YourDay> createState() => _YourDayState();
}

class _YourDayState extends ConsumerState<_YourDay> {
  ReportsMeta get meta => widget.start.meta;

  /// The list itself: Esc in the add box comes here, so N, / and the
  /// arrow keys work.
  final _pageFocus = FocusNode(debugLabel: 'my tasks', skipTraversal: true);

  /// One per row, for moving between them with the arrow keys.
  final Map<int, FocusNode> _rowFocus = {};

  @override
  void dispose() {
    _pageFocus.dispose();
    for (final f in _rowFocus.values) {
      f.dispose();
    }
    super.dispose();
  }

  FocusNode _focusFor(ActivityReport t) =>
      _rowFocus.putIfAbsent(t.id!, () => FocusNode(debugLabel: 'task ${t.id}'));

  /// Up / Down move between rows, Space marks one done, Enter opens it.
  Widget _keys(ActivityReport t, List<ActivityReport> order, Widget row) {
    final node = _focusFor(t);
    return Focus(
      skipTraversal: true,
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final i = order.indexOf(t);
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowDown && i + 1 < order.length) {
          _focusFor(order[i + 1]).requestFocus();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          i > 0
              ? _focusFor(order[i - 1]).requestFocus()
              : widget.addFocus.requestFocus();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.space && event is KeyDownEvent) {
          if (!(t.pending && t.isSubmitted)) _done(t);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: row,
    );
  }

  Future<void> _more(String typed) async {
    final actions = TaskActions(context, ref);
    final saved = await showReportEditor(
      context,
      meta: meta,
      title: typed.isEmpty ? null : typed,
    );
    if (saved != null && mounted) {
      final o = (task: saved, queued: saved.pending);
      saved.isSubmitted
          ? actions.submitted(o, created: true)
          : actions.added(o);
    }
  }

  Future<void> _setStatus(ActivityReport t, ReportStatus s) async {
    if (s == ReportStatus.blocked) {
      final why = await _askWhyBlocked(context, t);
      if (why == null || !mounted) return;
      await TaskActions(
        context,
        ref,
      ).setStatus(t.copyWith(blocker: why), ReportStatus.blocked);
      return;
    }
    await TaskActions(context, ref).setStatus(t, s);
  }

  Future<void> _done(ActivityReport t) =>
      finishTask(context, ref, meta: meta, task: t);

  /// Dropped on another column of the board: onto "In review" sends it;
  /// back onto "To do" takes it back.
  Future<void> _move(ActivityReport t, BoardColumn to) async {
    if (to == BoardColumn.review) return _done(t);
    if (to == BoardColumn.toDo && t.isSubmitted) return _takeBack(t);
  }

  /// The board's columns: everything on your list under To do (returned
  /// work first, then blocked and overdue); work sent for review; what was
  /// approved in the last 7 days.
  Map<BoardColumn, List<ActivityReport>> _columns(
    List<ActivityReport> returned,
    List<ActivityReport> open,
  ) {
    final today = meta.today;
    final weekAgo = today.subtract(const Duration(days: 6));
    // Times come from the server in UTC: the day is the local one.
    DateTime? day(DateTime? d) {
      if (d == null) return null;
      final l = d.toLocal();
      return DateTime(l.year, l.month, l.day);
    }

    final sent = widget.start.submissions;
    bool recent(ActivityReport s) {
      final d = day(s.reviewedAt) ?? day(s.submittedAt) ?? s.date;
      return d != null && !d.isBefore(weekAgo);
    }

    return {
      BoardColumn.toDo: [...returned, ...open],
      BoardColumn.review: [
        for (final s in sent)
          if (s.isSubmitted) s,
      ],
      BoardColumn.approved: [
        for (final s in sent)
          if (s.review == ReviewState.approved && recent(s)) s,
      ],
    };
  }

  /// List or board (wide screens), remembered.
  Widget _viewSwitch() {
    final board = widget.board;
    return SegmentedButton<bool>(
      key: const ValueKey('view-switch'),
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(
          value: false,
          icon: Icon(Icons.view_agenda_outlined, size: 16),
          label: Text('List', key: ValueKey('view-list')),
        ),
        ButtonSegment(
          value: true,
          icon: Icon(Icons.view_kanban_outlined, size: 16),
          label: Text('Board', key: ValueKey('view-board')),
        ),
      ],
      selected: {board},
      onSelectionChanged: (v) =>
          ref.read(reportBoardProvider.notifier).set(v.first),
    );
  }

  Future<void> _takeBack(ActivityReport t) async {
    try {
      await ref.read(dailyReportsProvider).withdraw(t.id!);
      if (mounted) _snack(context, 'Back on your list');
    } catch (e) {
      if (mounted) _snack(context, describeReportError(e));
    }
  }

  Future<void> _wrapUp(List<ActivityReport> open) async {
    final actions = TaskActions(context, ref);
    final all = await showWrapUp(
      context,
      meta: meta,
      tasks: [
        for (final t in open)
          if (!t.pending) t,
      ],
    );
    if (all == null || all.isEmpty || !mounted) return;
    final queued = all.where((o) => o.queued).length;
    actions.snack(
      'Sent ${all.length} task${all.length == 1 ? '' : 's'} for review'
      '${queued == 0 ? '' : ' ($queued not sent yet)'}',
      onUndo: () => actions.undoAll(all),
    );
  }

  /// The task's status tag, which is also where it's changed: To do,
  /// Doing or Blocked (which asks why).
  Widget _statusMenu(ActivityReport t) => MenuAnchor(
    menuChildren: [
      for (final s in ReportStatus.working)
        MenuItemButton(
          key: ValueKey('status-${t.id}-${s.code}'),
          leadingIcon: Icon(s == t.status ? Icons.check : s.icon, size: 18),
          onPressed: s == t.status ? null : () => _setStatus(t, s),
          child: Text(s == ReportStatus.blocked ? 'Blocked…' : s.label),
        ),
    ],
    builder: (context, controller, _) => Semantics(
      button: true,
      label: 'Status: ${t.status.label}. Change',
      excludeSemantics: true,
      child: Tooltip(
        message: 'Change status',
        child: InkWell(
          key: ValueKey('status-menu-${t.id}'),
          borderRadius: BorderRadius.circular(Dt.rTag),
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
          child: StatusTag(
            t.status.label,
            statusTag(t.status, Theme.of(context)),
            menu: true,
          ),
        ),
      ),
    ),
  );

  Widget _openRow(ActivityReport t) {
    final theme = Theme.of(context);
    final today = meta.today;
    final c = Clarity.of(theme);
    return ReportRow(
      key: ValueKey('open-${t.id}'),
      tapKey: ValueKey('report-${t.id}'),
      focusNode: t.id == null ? null : _focusFor(t),
      leading: t.pending ? StatusTag.of(t, theme) : _statusMenu(t),
      title: t.description,
      urgency: t.urgency,
      meta: [
        dueText(t, today),
        _assignedText(t, meta),
        if (t.status == ReportStatus.blocked && t.blocker.isNotEmpty)
          'Blocked: ${t.blocker}',
      ],
      metaColor: t.isOverdue(today) ? negativeTag(theme).fg : null,
      actions: [
        if (t.pending)
          StatusTag('Not sent yet', (
            bg: c.warningBg,
            fg: c.warningFg,
          ), key: ValueKey('pending-${t.id}')),
        FilledButton(
          key: ValueKey('submit-${t.id}'),
          onPressed: () => _done(t),
          child: const Text('Mark done'),
        ),
      ],
      onTap: () => _openTask(context, ref, meta, t),
    );
  }

  Widget _returnedCard(ActivityReport t) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final red = negativeTag(theme);
    final who = t.reviewedByName.isEmpty ? 'Reviewer' : t.reviewedByName;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Returned for changes',
          style: theme.textTheme.labelSmall?.copyWith(
            color: red.fg,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(
            children: [
              urgencyMark(t.urgency),
              TextSpan(text: t.description),
              ?urgencySpan(t.urgency, theme),
            ],
          ),
          style: theme.textTheme.bodyLarge?.copyWith(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '$who: “${t.lastReviewNote.isEmpty ? '—' : t.lastReviewNote}”',
          style: theme.textTheme.bodyMedium?.copyWith(color: c.textSecondary),
        ),
      ],
    );
    final button = FilledButton(
      key: ValueKey('submit-${t.id}'),
      onPressed: () => _done(t),
      child: const Text('Send again'),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: red.bg,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: c.negativeFg),
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('report-${t.id}'),
          onTap: () => _openTask(context, ref, meta, t),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: LayoutBuilder(
              builder: (context, box) => box.maxWidth >= rowWide
                  ? Row(
                      children: [
                        Expanded(child: text),
                        const SizedBox(width: 16),
                        button,
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        text,
                        const SizedBox(height: 12),
                        Align(alignment: Alignment.centerRight, child: button),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sentRow(ActivityReport t) {
    final theme = Theme.of(context);
    final dept = meta.department(t.departmentId);
    return ReportRow(
      tapKey: ValueKey('report-${t.id}'),
      leading: StatusTag.of(t, theme),
      title: t.description,
      urgency: t.urgency,
      meta: [
        t.pending ? 'Sent when you’re back online' : sentText(t, meta.today),
        countsText(t, dept),
      ],
      actions: [
        if (!t.pending && t.isSaved && t.review == ReviewState.submitted)
          OutlinedButton(
            key: ValueKey('undo-${t.id}'),
            onPressed: () => _takeBack(t),
            child: const Text('Undo'),
          ),
      ],
      onTap: () => _openTask(context, ref, meta, t),
    );
  }

  String get _greeting {
    final h = DateTime.now().hour;
    return h < 12
        ? 'Good morning.'
        : h < 17
        ? 'Good afternoon.'
        : 'Good evening.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final today = meta.today;
    final tasks = widget.start.tasks;
    final returned = _byUrgency(
      tasks.where((t) => t.review == ReviewState.returned),
    );
    final open = _openOrder(
      tasks.where((t) => t.review != ReviewState.returned),
      today,
    );
    final sentToday = [
      for (final s in widget.start.submissions)
        if (s.pending || s.date == today) s,
    ];
    int count(ReportStatus s) => open.where((t) => t.status == s).length;
    final wrappable = [
      for (final t in [...returned, ...open])
        if (!t.pending && t.status != ReportStatus.blocked) t,
    ];
    final canWrap = wrappable.isNotEmpty;
    final wrap = OutlinedButton(
      key: const ValueKey('wrap-up'),
      onPressed: () => _wrapUp(wrappable),
      child: const Text('Wrap up my day'),
    );

    final summary = [
      (count(ReportStatus.toDo), 'To do', null),
      (count(ReportStatus.inProgress), 'Doing', doingTag(theme).fg),
      (count(ReportStatus.blocked), 'Blocked', negativeTag(theme).fg),
      (sentToday.length, 'Sent today', c.positiveFg),
    ];

    return Focus(
      focusNode: _pageFocus,
      child: Column(
        key: const ValueKey('my-today'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (meta.myDepartmentId == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'You aren’t in a department, so you aren’t expected to report '
                'daily, but you can still keep your own tasks here.',
                style: muted,
              ),
            ),
          AddBox(
            meta: meta,
            focusNode: widget.addFocus,
            onMore: _more,
            onEscape: _pageFocus.requestFocus,
            onDown: open.isEmpty
                ? null
                : () => _focusFor(open.first).requestFocus(),
          ),
          if (!widget.phone) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Spacer(),
                if (canWrap) ...[wrap, const SizedBox(width: 8)],
                _viewSwitch(),
              ],
            ),
          ],
          if (widget.board) ...[
            const SizedBox(height: 12),
            TaskBoard(
              key: const ValueKey('task-board'),
              columns: _columns(returned, open),
              meta: meta,
              onOpen: (t) => _openTask(context, ref, meta, t),
              onMove: _move,
              onAdd: () => _more(''),
              onTakeBack: _takeBack,
              onStatus: _setStatus,
            ),
          ] else ...[
            const SizedBox(height: 20),
            if (widget.phone)
              Wrap(
                key: const ValueKey('day-summary'),
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (n, label, color) in summary)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: c.surface,
                        border: Border.all(color: c.border),
                        borderRadius: BorderRadius.circular(Dt.rPill),
                      ),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '$n ',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: n == 0 ? null : color,
                              ),
                            ),
                            TextSpan(text: label),
                          ],
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 13,
                        ),
                      ),
                    ),
                ],
              )
            else
              SummaryRow(
                key: const ValueKey('day-summary'),
                tiles: [
                  for (final (n, label, color) in summary)
                    SummaryTile(n, label, color: color),
                ],
              ),
            const SizedBox(height: 20),
            if (returned.isNotEmpty)
              Column(
                key: const ValueKey('section-returned'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final t in returned) _returnedCard(t)],
              ),
            const ReportHeading('Your open tasks'),
            const SizedBox(height: 8),
            ReportList(
              key: const ValueKey('section-open'),
              empty: ListEmpty(
                tasks.isEmpty && sentToday.isEmpty
                    ? '$_greeting Nothing on your list yet. Type your first task '
                          'above to get started.'
                    : 'Nothing open. Add a task above when something comes up.',
              ),
              children: [for (final t in open) _keys(t, open, _openRow(t))],
            ),
            if (canWrap && widget.phone) ...[
              const SizedBox(height: 12),
              SizedBox(width: double.infinity, child: wrap),
            ],
            if (sentToday.isNotEmpty) ...[
              const SizedBox(height: 24),
              const ReportHeading('Sent today'),
              const SizedBox(height: 8),
              ReportList(
                key: const ValueKey('section-today'),
                children: [for (final t in sentToday) _sentRow(t)],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// An urgency in a list of choices: its bars, then its name.
Widget _urgencyChoice(TaskUrgency u) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    UrgencyIcon(u, labelled: false),
    const SizedBox(width: 8),
    Text(u.label),
  ],
);

/// Asks why [t] is blocked; null when cancelled.
Future<String?> _askWhyBlocked(BuildContext context, ActivityReport t) =>
    showAppDialog<String>(
      context: context,
      builder: (_) => _BlockedDialog(task: t),
    );

class _BlockedDialog extends StatefulWidget {
  const _BlockedDialog({required this.task});
  final ActivityReport task;

  @override
  State<_BlockedDialog> createState() => _BlockedDialogState();
}

class _BlockedDialogState extends State<_BlockedDialog> {
  late final _why = TextEditingController(text: widget.task.blocker);
  String? _error;

  @override
  void dispose() {
    _why.dispose();
    super.dispose();
  }

  void _save() {
    final why = _why.text.trim();
    if (why.isEmpty) {
      setState(() => _error = 'Say what is blocking it, so someone can help.');
      return;
    }
    Navigator.pop(context, why);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Why is it blocked?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.task.description,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('block-reason'),
              controller: _why,
              autofocus: true,
              maxLength: 1000,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                hintText: 'The problem, and the help you need',
                counterText: '',
                errorText: _error,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Your manager sees this.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: Dt.textMuted(theme),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('block-save'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

// ------------------------------------------------------ Sent for review ---

enum _SentFilter {
  all('All'),
  waiting('Waiting'),
  approved('Approved'),
  returned('Returned');

  const _SentFilter(this.label);
  final String label;
}

class _SentTab extends ConsumerStatefulWidget {
  const _SentTab({required this.start});
  final ReportsStart start;

  @override
  ConsumerState<_SentTab> createState() => _SentTabState();
}

class _SentTabState extends ConsumerState<_SentTab> {
  var _filter = _SentFilter.all;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      fontSize: 13,
    );
    final meta = widget.start.meta;
    final all = [
      ...widget.start.submissions,
      for (final t in widget.start.tasks)
        if (t.review == ReviewState.returned) t,
    ];
    int count(ReviewState r) => all.where((s) => s.review == r).length;
    final shown =
        [
          for (final s in all)
            if (switch (_filter) {
              _SentFilter.all => true,
              _SentFilter.waiting => s.review == ReviewState.submitted,
              _SentFilter.approved => s.review == ReviewState.approved,
              _SentFilter.returned => s.review == ReviewState.returned,
            })
              s,
        ]..sort((a, b) {
          final x = a.submittedAt, y = b.submittedAt;
          if (x == null || y == null) return (b.id ?? 0).compareTo(a.id ?? 0);
          return y.compareTo(x);
        });
    // By the day each was sent for.
    final days = <DateTime, List<ActivityReport>>{};
    for (final s in shown) {
      final at = s.submittedAt;
      final d =
          s.date ??
          (at == null ? meta.today : DateTime(at.year, at.month, at.day));
      days.putIfAbsent(d, () => []).add(s);
    }
    final dept = meta.myDepartment;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Your submissions from the last 60 days', style: muted),
        const SizedBox(height: 12),
        FilterPills<_SentFilter>(
          keyPrefix: 'subs',
          options: [
            for (final f in _SentFilter.values)
              (
                f,
                switch (f) {
                  _SentFilter.all => 'All (${all.length})',
                  _SentFilter.waiting =>
                    '${f.label} (${count(ReviewState.submitted)})',
                  _SentFilter.approved =>
                    '${f.label} (${count(ReviewState.approved)})',
                  _SentFilter.returned =>
                    '${f.label} (${count(ReviewState.returned)})',
                },
              ),
          ],
          selected: _filter,
          onChanged: (f) => setState(() => _filter = f),
        ),
        const SizedBox(height: 20),
        if (shown.isEmpty)
          ReportList(
            empty: ListEmpty(
              all.isEmpty
                  ? 'Nothing sent yet. When you mark a task done it shows '
                        'here, with how it was reviewed.'
                  : 'None here.',
            ),
            children: const [],
          ),
        for (final entry in days.entries) ...[
          ReportHeading(
            entry.key == meta.today
                ? 'Today · ${taskDay(entry.key, today: meta.today)}'
                : entry.key == meta.today.subtract(const Duration(days: 1))
                ? 'Yesterday · ${taskDay(entry.key, today: meta.today)}'
                : DateFormat('EEEE d MMMM').format(entry.key),
            key: ValueKey('day-${dateKey(entry.key)}'),
            trailing: Text(
              [
                '${entry.value.length} task${entry.value.length == 1 ? '' : 's'}',
                ..._outputTotals(entry.value, dept),
              ].join(' · '),
              style: muted,
            ),
          ),
          const SizedBox(height: 8),
          ReportList(
            children: [
              for (final t in entry.value)
                ReportRow(
                  tapKey: ValueKey('report-${t.id}'),
                  leading: StatusTag.of(t, theme),
                  title: t.description,
                  urgency: t.urgency,
                  meta: [
                    t.pending
                        ? 'Sent when you’re back online'
                        : sentText(t, meta.today),
                    countsText(t, meta.department(t.departmentId)),
                  ],
                  notes: [
                    if (t.review == ReviewState.returned)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '${t.reviewedByName.isEmpty ? 'Reviewer' : t.reviewedByName}: '
                          '“${t.lastReviewNote.isEmpty ? '—' : t.lastReviewNote}”',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 13,
                            color: negativeTag(theme).fg,
                          ),
                        ),
                      ),
                  ],
                  onTap: () => _openTask(context, ref, meta, t),
                ),
            ],
          ),
          const SizedBox(height: 20),
        ],
      ],
    );
  }
}

List<String> _outputTotals(List<ActivityReport> tasks, Department? dept) {
  final totals = <String, int>{};
  for (final t in tasks) {
    t.outputs.forEach((k, v) => totals[k] = (totals[k] ?? 0) + v);
  }
  return [
    for (final e in totals.entries)
      '${dept?.outputLabel(e.key) ?? e.key.replaceAll('_', ' ')} ${e.value}',
  ];
}

// ------------------------------------------------------------ To review ---

class _ReviewTab extends ConsumerStatefulWidget {
  const _ReviewTab({required this.meta});
  final ReportsMeta meta;

  @override
  ConsumerState<_ReviewTab> createState() => _ReviewTabState();
}

class _ReviewTabState extends ConsumerState<_ReviewTab> {
  List<ActivityReport>? _waiting;
  List<ActivityReport>? _reviewed;
  Object? _error;
  int _seq = 0;
  Timer? _timer;

  final Set<int> _selected = {};
  final Set<int> _busy = {};

  /// The task a return comment is being written for.
  int? _returning;
  final _note = TextEditingController();
  String? _noteError;

  @override
  void initState() {
    super.initState();
    _load();
    // Picks up new submissions even when the count stays the same.
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && PageActivity.read(context)) _load();
    });
  }

  bool _active = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = PageActivity.of(context);
    if (active && !_active) {
      Future.microtask(() {
        if (mounted) _load();
      });
    }
    _active = active;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final service = ref.read(dailyReportsProvider);
    try {
      final r = await Future.wait([
        service.list(const ReportFilter(toReview: true, limit: 300)),
        service.list(
          ReportFilter(
            reviewedByMe: true,
            reviews: const [ReviewState.approved, ReviewState.returned],
            from: widget.meta.today.subtract(const Duration(days: 14)),
            limit: 30,
          ),
        ),
      ]);
      if (!mounted || seq != _seq) return;
      setState(() {
        _waiting = r[0];
        _reviewed = r[1];
        _error = null;
        _selected.retainAll({for (final t in r[0]) ?t.id});
      });
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = e);
    }
  }

  Future<bool> _review(ActivityReport t, {String comment = ''}) async {
    final approve = comment.isEmpty;
    setState(() => _busy.add(t.id!));
    try {
      await ref
          .read(dailyReportsProvider)
          .review(t.id!, approve: approve, comment: comment);
      return true;
    } catch (e) {
      if (mounted) _snack(context, describeReportError(e));
      return false;
    } finally {
      if (mounted) setState(() => _busy.remove(t.id));
    }
  }

  Future<void> _approve(ActivityReport t) async {
    if (await _review(t) && mounted) {
      setState(() => _selected.remove(t.id));
      _snack(context, 'Approved “${t.description}”');
    }
  }

  Future<void> _approveSelected(List<ActivityReport> shown) async {
    final picked = [
      for (final t in shown)
        if (_selected.contains(t.id)) t,
    ];
    var done = 0;
    for (final t in picked) {
      if (!await _review(t)) break;
      done++;
    }
    if (!mounted) return;
    setState(() => _selected.clear());
    _snack(context, 'Approved $done task${done == 1 ? '' : 's'}');
  }

  Future<void> _return(ActivityReport t) async {
    final note = _note.text.trim();
    if (note.isEmpty) {
      setState(() => _noteError = 'Add a comment so they know what to fix.');
      return;
    }
    if (await _review(t, comment: note) && mounted) {
      setState(() {
        _returning = null;
        _note.clear();
        _selected.remove(t.id);
      });
      _snack(context, 'Returned “${t.description}” with your comment');
    }
  }

  Widget _returnBox(ActivityReport t) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('review-comment'),
          controller: _note,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          maxLength: 1000,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) {
            if (_noteError != null) setState(() => _noteError = null);
          },
          decoration: const InputDecoration(
            counterText: '',
            hintText: 'What should change? (required)',
          ),
        ),
        if (_noteError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _noteError!,
              key: const ValueKey('review-error'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: negativeTag(theme).fg,
              ),
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: () => setState(() {
                _returning = null;
                _noteError = null;
                _note.clear();
              }),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('review-confirm'),
              onPressed: _busy.contains(t.id) ? null : () => _return(t),
              child: const Text('Return with comment'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _row(ActivityReport t) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final meta = widget.meta;
    final busy = _busy.contains(t.id);
    return ReportRow(
      tapKey: ValueKey('report-${t.id}'),
      leading: SizedBox(
        width: 24,
        height: 24,
        child: Checkbox(
          key: ValueKey('select-${t.id}'),
          value: _selected.contains(t.id),
          semanticLabel: 'Select ${t.description}',
          onChanged: (on) => setState(
            () => on == true ? _selected.add(t.id!) : _selected.remove(t.id),
          ),
        ),
      ),
      title: t.description,
      urgency: t.urgency,
      meta: [
        sentText(t, meta.today),
        countsText(t, meta.department(t.departmentId)),
        _assignedText(t, meta),
      ],
      notes: [
        if (t.details.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              t.details.trim(),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 13,
                color: c.textSecondary,
              ),
            ),
          ),
      ],
      actions: _returning == t.id
          ? const []
          : [
              OutlinedButton(
                key: ValueKey('return-${t.id}'),
                style: dangerOutline(theme),
                onPressed: busy
                    ? null
                    : () => setState(() {
                        _returning = t.id;
                        _noteError = null;
                        _note.clear();
                      }),
                child: const Text('Return with comment'),
              ),
              FilledButton(
                key: ValueKey('approve-${t.id}'),
                onPressed: busy ? null : () => _approve(t),
                child: const Text('Approve'),
              ),
            ],
      below: _returning == t.id ? _returnBox(t) : null,
      onTap: () => _openTask(context, ref, meta, t),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(reportsChangedProvider, (_, _) => _load());
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      fontSize: 13,
    );
    final meta = widget.meta;
    final waiting = _waiting;
    if (waiting == null) {
      return _error != null
          ? Text(describeReportError(_error!), style: muted)
          : const LinearProgressIndicator();
    }
    // Oldest sent first, grouped by person.
    final shown = [...waiting]
      ..sort(
        (a, b) => (a.submittedAt ?? DateTime(0)).compareTo(
          b.submittedAt ?? DateTime(0),
        ),
      );
    final people = <int?, List<ActivityReport>>{};
    for (final t in shown) {
      people.putIfAbsent(t.userId, () => []).add(t);
    }
    final picked = _selected.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Work waiting for your decision', style: muted),
            ),
            if (shown.isNotEmpty)
              FilledButton(
                key: const ValueKey('approve-selected'),
                onPressed: picked == 0 || _busy.isNotEmpty
                    ? null
                    : () => _approveSelected(shown),
                child: Text('Approve selected ($picked)'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Column(
          key: const ValueKey('review-waiting'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (shown.isEmpty)
              const ReportList(
                empty: ListEmpty('Nothing waiting. You’re all caught up.'),
                children: [],
              ),
            for (final entry in people.entries) ...[
              ReportHeading(
                entry.value.first.userName.isEmpty
                    ? 'Someone'
                    : entry.value.first.userName,
                subtitle: entry.value.first.departmentName.isEmpty
                    ? null
                    : entry.value.first.departmentName,
              ),
              const SizedBox(height: 8),
              ReportList(children: [for (final t in entry.value) _row(t)]),
              const SizedBox(height: 20),
            ],
          ],
        ),
        if ((_reviewed ?? const []).isNotEmpty) ...[
          const SizedBox(height: 8),
          const ReportHeading('Reviewed by you, last 2 weeks'),
          const SizedBox(height: 8),
          ReportList(
            children: [
              for (final t in _reviewed!) _taskRow(context, ref, meta, t),
            ],
          ),
        ],
      ],
    );
  }
}

// ----------------------------------------------------------------- Team ---

enum _Period {
  today('Today'),
  week('This week'),
  month('This month'),
  custom('Dates…');

  const _Period(this.label);
  final String label;
}

enum _TaskFilter {
  open('Open'),
  submitted('Sent'),
  waiting('Waiting'),
  approved('Approved'),
  blocked('Blocked'),
  overdue('Overdue'),
  mine('Assigned by me');

  const _TaskFilter(this.label);
  final String label;
}

class _TeamTab extends ConsumerStatefulWidget {
  const _TeamTab({required this.meta, required this.phone});

  final ReportsMeta meta;
  final bool phone;

  @override
  ConsumerState<_TeamTab> createState() => _TeamTabState();
}

class _TeamTabState extends ConsumerState<_TeamTab> {
  var _period = _Period.today;
  late DateTime _from = widget.meta.today;
  late DateTime _to = widget.meta.today;
  int? _departmentId;
  int? _userId;
  var _filter = _TaskFilter.open;
  TaskUrgency? _urgency;

  ReportSummary? _summary;
  List<ActivityReport>? _entries;
  Object? _error;
  bool _loading = false;
  bool _exporting = false;

  ReportsMeta get meta => widget.meta;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_TeamTab old) {
    super.didUpdateWidget(old);
    if (old.meta.today != widget.meta.today && _period != _Period.custom) {
      final range = _rangeFor(_period, widget.meta.today);
      _from = range.$1;
      _to = range.$2;
      _load();
    }
  }

  static (DateTime, DateTime) _rangeFor(_Period p, DateTime today) =>
      switch (p) {
        _Period.week => (
          today.subtract(Duration(days: today.weekday - 1)),
          today,
        ),
        _Period.month => (DateTime(today.year, today.month), today),
        _ => (today, today),
      };

  Future<void> _setPeriod(_Period p) async {
    final today = meta.today;
    DateTime from;
    var to = today;
    switch (p) {
      case _Period.today || _Period.week || _Period.month:
        (from, to) = _rangeFor(p, today);
      case _Period.custom:
        final range = await showDateRangePicker(
          context: context,
          firstDate: DateTime(today.year - 3),
          lastDate: today,
          initialDateRange: DateTimeRange(start: _from, end: _to),
        );
        if (range == null) return;
        from = range.start;
        to = range.end;
    }
    if (!mounted) return;
    setState(() {
      _period = p;
      _from = from;
      _to = to;
    });
    _load();
  }

  /// Open, blocked, overdue and "assigned by me" are about now; the
  /// others are about what was sent in the period.
  ReportFilter get _listFilter {
    final dated =
        _filter == _TaskFilter.submitted ||
        _filter == _TaskFilter.waiting ||
        _filter == _TaskFilter.approved;
    return ReportFilter(
      from: dated ? _from : null,
      to: dated ? _to : null,
      departmentId: _departmentId,
      userId: _userId,
      urgency: _urgency,
      statuses: _filter == _TaskFilter.blocked
          ? const [ReportStatus.blocked]
          : null,
      reviews: switch (_filter) {
        _TaskFilter.submitted => const [
          ReviewState.submitted,
          ReviewState.approved,
          ReviewState.returned,
        ],
        _TaskFilter.waiting => const [ReviewState.submitted],
        _TaskFilter.approved => const [ReviewState.approved],
        _ => null,
      },
      openOnly: _filter == _TaskFilter.open || _filter == _TaskFilter.mine,
      overdueOnly: _filter == _TaskFilter.overdue,
      assignedByMe: _filter == _TaskFilter.mine,
      limit: 500,
    );
  }

  int _loadSeq = 0;
  int _entriesSeq = 0;

  Future<void> _load() async {
    final seq = ++_loadSeq;
    final entriesSeq = ++_entriesSeq;
    setState(() => _loading = true);
    final service = ref.read(dailyReportsProvider);
    try {
      final results = await Future.wait<Object>([
        service.summary(
          _from,
          _to,
          departmentId: _departmentId,
          userId: _userId,
        ),
        service.list(_listFilter),
      ]);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _summary = results[0] as ReportSummary;
        if (entriesSeq == _entriesSeq) {
          _entries = results[1] as List<ActivityReport>;
        }
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (mounted && seq == _loadSeq) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _reloadEntries() async {
    final seq = ++_entriesSeq;
    try {
      final entries = await ref.read(dailyReportsProvider).list(_listFilter);
      if (mounted && seq == _entriesSeq) setState(() => _entries = entries);
    } catch (e) {
      if (mounted && seq == _entriesSeq) setState(() => _error = e);
    }
  }

  void _show(_TaskFilter f) {
    setState(() => _filter = f);
    _reloadEntries();
  }

  String get _periodLabel {
    final f = DateFormat('d MMM y');
    if (_from == _to) return DateFormat('EEEE, d MMMM y').format(_from);
    return '${f.format(_from)} – ${f.format(_to)}';
  }

  String get _filtersLabel => [
    meta.department(_departmentId)?.name ??
        (meta.scope == ReportScope.department
            ? (meta.myDepartment?.name ?? 'My department')
            : 'All departments'),
    meta.person(_userId)?.fullName ?? 'Everyone',
    'Tasks: ${_filter.label}',
    if (_urgency != null) 'Urgency: ${_urgency!.label}',
  ].join(' · ');

  String get _reportTitle {
    if (_userId != null) return 'Staff Activity Report';
    if (_filter == _TaskFilter.open || _filter == _TaskFilter.overdue) {
      return 'Pending Tasks Report';
    }
    if (_filter == _TaskFilter.blocked) return 'Exception Report';
    return switch (_period) {
      _Period.today => 'Daily Operations Report',
      _Period.week => 'Weekly Performance Report',
      _Period.month => 'Monthly Operations Report',
      _Period.custom => 'Operations Report',
    };
  }

  Future<void> _export(bool pdf) async {
    final summary = _summary;
    if (summary == null || _entries == null || _exporting) return;
    setState(() => _exporting = true);
    try {
      // The screen shows up to 500; the export has every matching task.
      final entries = await ref.read(dailyReportsProvider).listAll(_listFilter);
      if (!mounted) return;
      final report = OperationsReport(
        title: _reportTitle,
        periodLabel: _periodLabel,
        filtersLabel: _filtersLabel,
        generatedBy: meta.myName,
        generatedAt: DateTime.now(),
        summary: summary,
        entries: entries,
        departments: meta.departments,
      );
      final Uint8List bytes;
      if (pdf) {
        final fonts = await Future.wait([
          rootBundle.load('assets/fonts/Inter-400.ttf'),
          rootBundle.load('assets/fonts/Inter-700.ttf'),
        ]);
        bytes = await operationsReportToPdf(
          report,
          regular: fonts[0],
          bold: fonts[1],
        );
      } else {
        bytes = operationsReportToExcel(report);
      }
      if (!mounted) return;
      await deliverFile(
        context,
        dialogTitle: 'Save ${report.title}',
        fileName: '${report.fileStem}.${pdf ? 'pdf' : 'xlsx'}',
        extension: pdf ? 'pdf' : 'xlsx',
        bytes: bytes,
      );
    } catch (e) {
      if (mounted) _snack(context, 'Couldn’t make the report: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _assign() async {
    final saved = await showReportEditor(
      context,
      meta: meta,
      assign: true,
      assignTo: _userId,
    );
    if (saved == null || !mounted) return;
    _snack(context, 'Assigned to ${saved.userName}. They’ve been notified.');
  }

  Future<void> _copyReminder(List<ComplianceRow> notYet) async {
    final names = [for (final c in notYet) c.fullName];
    final list = names.length == 1
        ? names.first
        : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
    final text =
        'Hi $list, a reminder to send today’s work in ${Dt.appName} '
        '(Daily reports › Your day). Thank you!';
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _snack(
      context,
      'Reminder for ${names.length} '
      '${names.length == 1 ? 'person' : 'people'} copied. Paste it in '
      'WhatsApp or email.',
    );
  }

  void _pickPerson(int? id) {
    setState(() {
      _userId = id;
      if (id != null) _filter = _TaskFilter.open;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(reportsChangedProvider, (_, _) => _load());
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      fontSize: 13,
    );
    final summary = _summary;
    final entries = _entries;
    final people = [
      for (final p in meta.people)
        if (_departmentId == null || p.departmentId == _departmentId) p,
    ];

    // The period picker the Reports page uses.
    final periodPills = Align(
      alignment: Alignment.centerLeft,
      child: SegmentedButton<_Period>(
        segments: [
          for (final p in _Period.values)
            ButtonSegment(
              value: p,
              label: Text(p.label, key: ValueKey('period-${p.name}')),
            ),
        ],
        selected: {_period},
        showSelectedIcon: false,
        expandedInsets: widget.phone ? EdgeInsets.zero : null,
        style: widget.phone ? Dt.phoneSegments : null,
        // Tapping Dates… again picks other dates; the others stay chosen.
        emptySelectionAllowed: true,
        onSelectionChanged: (s) {
          if (s.isNotEmpty) {
            _setPeriod(s.first);
          } else if (_period == _Period.custom) {
            _setPeriod(_Period.custom);
          } else {
            setState(() {});
          }
        },
      ),
    );
    final dropdowns = [
      if (meta.scope == ReportScope.all)
        _Dropdown<int?>(
          key: const ValueKey('report-department'),
          fill: widget.phone,
          value: _departmentId,
          items: {
            null: 'All departments',
            for (final d in meta.departments) d.id: d.name,
          },
          onChanged: (v) {
            setState(() {
              _departmentId = v;
              if (_userId != null &&
                  !meta.people.any(
                    (p) => p.id == _userId && p.departmentId == v,
                  )) {
                _userId = null;
              }
            });
            _load();
          },
        ),
      _Dropdown<int?>(
        key: const ValueKey('report-person'),
        fill: widget.phone,
        value: _userId,
        items: {null: 'Everyone', for (final p in people) p.id: p.fullName},
        onChanged: _pickPerson,
      ),
    ];
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (meta.canAssign)
          OutlinedButton.icon(
            key: const ValueKey('assign-task'),
            onPressed: _assign,
            icon: const Icon(Icons.add, size: 16),
            label: const Text('Assign a task'),
          ),
        MenuAnchor(
          menuChildren: [
            MenuItemButton(
              key: const ValueKey('export-pdf'),
              leadingIcon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
              onPressed: () => _export(true),
              child: const Text('PDF'),
            ),
            MenuItemButton(
              key: const ValueKey('export-excel'),
              leadingIcon: const Icon(Icons.table_view_outlined, size: 18),
              onPressed: () => _export(false),
              child: const Text('Excel (.xlsx)'),
            ),
          ],
          builder: (context, controller, _) => OutlinedButton.icon(
            key: const ValueKey('export-report'),
            onPressed: summary == null || _exporting
                ? null
                : () => controller.isOpen
                      ? controller.close()
                      : controller.open(),
            icon: _exporting
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download, size: 16),
            label: const Text('Export'),
          ),
        ),
      ],
    );
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.phone) ...[
          periodPills,
          const SizedBox(height: 10),
          for (final d in dropdowns) ...[d, const SizedBox(height: 8)],
          buttons,
        ] else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: periodPills),
              const SizedBox(width: 12),
              buttons,
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ...dropdowns,
              if (_loading)
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ],
      ],
    );

    if (summary == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          controls,
          const SizedBox(height: 24),
          if (_error != null)
            Text(describeReportError(_error!), style: muted)
          else
            const LinearProgressIndicator(),
        ],
      );
    }

    final s = summary;
    final reported = [
      for (final r in s.compliance)
        if (r.submittedToday) r,
    ];
    final notYet = [
      for (final r in s.compliance)
        if (!r.submittedToday) r,
    ];
    final todayOnly = _from == _to && _to == meta.today;
    // Today: who hasn't sent anything comes first.
    final compliance = todayOnly ? [...notYet, ...reported] : s.compliance;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        controls,
        const SizedBox(height: 8),
        Text(
          '$_periodLabel · ${s.workingDays} working '
          'day${s.workingDays == 1 ? '' : 's'}',
          style: muted,
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Text(describeReportError(_error!), style: muted),
        ],
        const SizedBox(height: 16),
        SummaryRow(
          tiles: [
            SummaryTile(
              s.submitted,
              'Sent',
              key: const ValueKey('stat-total'),
              onTap: () => _show(_TaskFilter.submitted),
            ),
            SummaryTile(
              s.reviewed(ReviewState.approved),
              'Approved',
              color: c.positiveFg,
              onTap: () => _show(_TaskFilter.approved),
            ),
            SummaryTile(s.open, 'Open', onTap: () => _show(_TaskFilter.open)),
            SummaryTile(
              s.count(ReportStatus.blocked),
              'Blocked',
              color: negativeTag(theme).fg,
              onTap: () => _show(_TaskFilter.blocked),
            ),
            SummaryTile(
              s.overdue.length,
              'Overdue',
              key: const ValueKey('stat-overdue'),
              color: negativeTag(theme).fg,
              onTap: () => _show(_TaskFilter.overdue),
            ),
          ],
        ),
        const SizedBox(height: 24),
        ReportHeading(
          'Who has reported',
          subtitle: todayOnly && s.compliance.isNotEmpty
              ? '${reported.length} of ${s.compliance.length} today'
              : null,
          trailing: todayOnly && notYet.isNotEmpty
              ? TextButton(
                  key: const ValueKey('copy-reminder'),
                  onPressed: () => _copyReminder(notYet),
                  child: const Text('Copy reminder'),
                )
              : null,
        ),
        const SizedBox(height: 8),
        ReportList(
          key: const ValueKey('who-reported'),
          empty: const ListEmpty(
            'Nobody is in a department yet. Set each person’s department in '
            'Settings › Users.',
          ),
          children: [
            for (final r in compliance)
              ReportRow(
                tapKey: ValueKey('person-${r.id}'),
                title: r.fullName,
                meta: [r.departmentName, if (r.open > 0) '${r.open} open'],
                actions: [
                  if (todayOnly)
                    r.submittedToday
                        ? StatusTag('Reported (${r.entries})', (
                            bg: c.positiveBg,
                            fg: c.positiveFg,
                          ))
                        : StatusTag('Not yet', (
                            bg: c.warningBg,
                            fg: c.warningFg,
                          ))
                  else
                    StatusTag(
                      '${r.daysSubmitted} of ${s.workingDays} days',
                      r.daysSubmitted >= s.workingDays && s.workingDays > 0
                          ? (bg: c.positiveBg, fg: c.positiveFg)
                          : (bg: c.neutralBg, fg: c.neutralFg),
                    ),
                ],
                onTap: () => _pickPerson(r.id),
              ),
          ],
        ),
        const SizedBox(height: 24),
        const ReportHeading('Department totals'),
        const SizedBox(height: 8),
        ReportList(
          empty: const ListEmpty('No departments.'),
          children: [
            for (final d in s.departments)
              ReportRow(
                tapKey: ValueKey('department-total-${d.id}'),
                title: d.name,
                meta: [
                  '${d.activities} sent',
                  '${d.completed} approved',
                  if (d.awaiting > 0) '${d.awaiting} waiting',
                  '${d.open} open',
                  if (d.blocked > 0) '${d.blocked} blocked',
                ],
                notes: [
                  if (d.outputs.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        [
                          for (final e in d.outputs.entries)
                            '${meta.department(d.id)?.outputLabel(e.key) ?? e.key}: ${e.value}',
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
                onTap: meta.scope == ReportScope.all
                    ? () {
                        setState(() {
                          _departmentId = d.id;
                          _userId = null;
                        });
                        _load();
                      }
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 24),
        ReportHeading(
          'Tasks',
          subtitle: switch (_filter) {
            _TaskFilter.open =>
              'Everything on people’s lists now, most urgent first.',
            _TaskFilter.mine => 'Tasks you assigned that aren’t done yet.',
            _TaskFilter.overdue ||
            _TaskFilter.blocked => 'From any date, not only this period.',
            _ => 'Sent in this period.',
          },
          trailing: PopupMenuButton<TaskUrgency?>(
            key: const ValueKey('team-urgency'),
            tooltip: 'Urgency',
            onSelected: (u) {
              setState(() => _urgency = u);
              _reloadEntries();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                height: Dt.menuRow,
                value: null,
                child: Text('Any urgency'),
              ),
              for (final u in TaskUrgency.values)
                PopupMenuItem(
                  height: Dt.menuRow,
                  value: u,
                  child: _urgencyChoice(u),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _urgency == null ? 'Any urgency' : _urgency!.label,
                    style: muted,
                  ),
                  Icon(Icons.arrow_drop_down, size: 18, color: c.textMuted),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        FilterPills<_TaskFilter>(
          keyPrefix: 'entries',
          options: [
            for (final f in _TaskFilter.values)
              if (f != _TaskFilter.mine || meta.canAssign) (f, f.label),
          ],
          selected: _filter,
          onChanged: _show,
        ),
        const SizedBox(height: 12),
        if (entries == null)
          const LinearProgressIndicator()
        else
          ReportList(
            key: const ValueKey('team-tasks'),
            empty: const ListEmpty('No tasks match.'),
            children: [
              for (final t
                  in _filter == _TaskFilter.open || _filter == _TaskFilter.mine
                      ? _openOrder(entries, meta.today)
                      : entries)
                _taskRow(context, ref, meta, t),
            ],
          ),
      ],
    );
  }
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.fill = false,
  });

  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;
  final bool fill;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: fill
        ? const BoxConstraints(minWidth: double.infinity)
        : const BoxConstraints(maxWidth: 260, minWidth: 200),
    child: DropdownButtonFormField<T>(
      key: ValueKey(value),
      initialValue: items.containsKey(value) ? value : items.keys.first,
      isExpanded: true,
      isDense: true,
      decoration: const InputDecoration(isDense: true),
      items: [
        for (final e in items.entries)
          DropdownMenuItem<T>(
            value: e.key,
            child: Text(e.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (v) => onChanged(v as T),
    ),
  );
}
