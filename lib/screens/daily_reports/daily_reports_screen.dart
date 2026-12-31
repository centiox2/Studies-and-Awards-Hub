import '../../widgets/app_dialog.dart';
import '../../widgets/parts/logo_loading.dart';
import '../../widgets/parts/messages.dart';
import '../../widgets/section_tabs.dart';
import '../../widgets/phone_bits.dart';
import '../../widgets/mentions.dart';
import '../../widgets/motion.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_report_export.dart';
import '../../services/daily_reports_service.dart';
import '../../services/edit_queue.dart';
import '../../services/export_actions.dart';
import '../../services/print_fonts.dart';
import '../../state/menu_pages.dart';
import '../../state/app_state.dart';
import '../../state/app_visibility.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/kept_pages.dart';
import 'bulk_bar.dart';
import 'report_editor.dart';
import 'report_style.dart';
import 'report_ui.dart';
import 'insights.dart';
import 'month_view.dart';
import 'team_people.dart';
import 'week_view.dart';
import 'side_panel.dart';
import 'task_board.dart';
import 'task_copy.dart';
import 'task_detail.dart';
import 'week_summary.dart';
import 'wrap_up.dart';
import '../../widgets/app_select.dart';
import '../../services/spell_check.dart';
import '../open_link.dart';
import '../visa_board/visa_board.dart' show VisaBoardButton, showVisaBoard;
import '../../l10n/words.dart';

/// Daily reports, as tasks on boards.
///
/// - My board: add work; your tasks in To do, In review and Approved.
///   Drag a card onto In review to send it (or Wrap up my day), back to
///   take it back.
/// - Team board (heads, managers, admins, the director, and anyone who
///   assigned work): the team's work in To do, Blocked, Needs review and
///   Approved. Approve or return work right on its card. Below, for those
///   who oversee departments: who has reported, the figures, department
///   totals and the exports.
class DailyReportsScreen extends ConsumerStatefulWidget {
  const DailyReportsScreen({super.key});

  @override
  ConsumerState<DailyReportsScreen> createState() => _DailyReportsScreenState();
}

/// From this content width the side panel sits beside your board (two
/// thirds and one third, as on the Overview); narrower, there's no panel.
const double _panelFrom = 1200;

class _DailyReportsScreenState extends ConsumerState<DailyReportsScreen> {
  SectionTab? _tab;

  /// The page's scroll: back to the top on another tab.
  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'task search');

  /// Bumped by N (and an old 4 pm reminder): My board opens a new task.
  final _newTask = ValueNotifier<int>(0);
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
      // Kept open in the background, or the window minimised: nothing to
      // keep fresh (the shell's badge check is enough).
      if (mounted &&
          PageActivity.read(context) &&
          ref.read(appVisibleProvider)) {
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
    _scroll.dispose();
    _search.dispose();
    _searchFocus.dispose();
    _newTask.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  /// N (or an old 4 pm reminder): My board, with a new task to fill in.
  /// /: search.
  void _onFocusRequest(ReportFocus? f) {
    if (f == ReportFocus.quickLine) {
      _tab = SectionTab.mine;
      _query = '';
      _search.clear();
      _searchOpen = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _newTask.value++;
        ref.read(reportFocusProvider.notifier).done();
      });
    } else if (f == ReportFocus.search) {
      _searchOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _searchFocus.requestFocus();
        ref.read(reportFocusProvider.notifier).done();
      });
    } else if (f == ReportFocus.mine) {
      _tab = SectionTab.mine;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(reportFocusProvider.notifier).done();
      });
    } else if (f == ReportFocus.team || f == ReportFocus.reporting) {
      final meta = ref.read(reportViewProvider)?.meta;
      // (Someone who reviews has Team, without the whole office's figures.)
      if (meta != null &&
          (meta.seesOthers || f == ReportFocus.team && meta.reviews)) {
        _tab = f == ReportFocus.team ? SectionTab.team : SectionTab.insights;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(reportFocusProvider.notifier).done();
      });
    } else if (f == ReportFocus.assign) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        ref.read(reportFocusProvider.notifier).done();
        final meta = ref.read(reportStartProvider)?.meta;
        if (meta == null || !meta.canAssign) return;
        await showReportEditor(context, meta: meta, assign: true);
      });
    }
  }

  /// Team opens on its tasks (it may have been left on People).
  void _showTasks() =>
      ref.read(teamLayoutProvider.notifier).set(TeamLayout.tasks);

  static SectionTab _firstTab(ReportsMeta meta) =>
      meta.seesOthers && meta.myDepartmentId == null
      ? SectionTab.team
      : SectionTab.mine;

  void _onSearch(String text) {
    _searchDebounce?.cancel();
    // A task's link pasted in: that task opens.
    if (openTypedLink(context, ref, _search)) {
      setState(() => _query = '');
      return;
    }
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
    final start = ref.watch(reportViewProvider);
    final badge = ref.watch(reportBadgeProvider) ?? start?.badge;
    if (start == null) {
      final error = ref.read(reportStartProvider.notifier).error;
      if (error != null) {
        return WithSectionTabs(
          tab: SectionTab.mine,
          child: EmptyState(
            icon: Icons.cloud_off_outlined,
            title: 'Tasks aren’t available right now',
            message: describeReportError(error),
            actionLabel: 'Try again',
            onAction: () => ref.read(reportStartProvider.notifier).refresh(),
          ),
        );
      }
      return const WithSectionTabs(tab: SectionTab.mine, child: _Skeleton());
    }
    final meta = start.meta;

    return LayoutBuilder(
      builder: (context, viewport) {
        final phone = viewport.maxWidth < 600;
        final waiting = badge?.toReview ?? 0;
        var tab = _tab ?? _firstTab(meta);
        // (Shown by SectionTabs, by the same rules.)
        if (tab == SectionTab.team && !meta.reviews && !meta.seesOthers ||
            tab == SectionTab.insights && !meta.seesOthers) {
          tab = SectionTab.mine;
        }
        final pad = clarityHPad(context);
        final frame = (viewport.maxWidth - pad * 2).clamp(
          0.0,
          Dt.contentMaxWidth,
        );
        // Beside your own board when there's room; the team board needs
        // the width for its four columns.
        // The week needs the whole width for its days.
        final withPanel =
            !phone &&
            frame >= _panelFrom &&
            tab == SectionTab.mine &&
            ref.watch(myWeekLayoutProvider) == MyWeekLayout.board;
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
        final theme = Theme.of(context);
        final layout = ref.watch(myWeekLayoutProvider);
        void newTask() {
          setState(() {
            _tab = SectionTab.mine;
            _query = '';
            _search.clear();
            _searchOpen = false;
          });
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _newTask.value++;
          });
        }

        Future<void> assignTask() async {
          final saved = await showReportEditor(
            context,
            meta: meta,
            assign: true,
            // On Team: for the person being looked at, if one is picked.
            assignTo: tab == SectionTab.team
                ? ref.read(_teamFiltersProvider).userId
                : null,
          );
          if (saved == null || !context.mounted) return;
          _snack(
            context,
            'Assigned to ${saved.userName}. They’ve been notified.',
          );
        }

        // Assign a task, for everyone: beside New task on My week, and the
        // main button on Team (where work is given out).
        final narrow = frame < MediaQuery.textScalerOf(context).scale(600);
        final assignButton = tab == SectionTab.team
            ? FilledButton.icon(
                key: const ValueKey('assign-task-top'),
                style: amberButton(theme),
                onPressed: assignTask,
                icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                label: const TrText('Assign a task'),
              )
            : OutlinedButton.icon(
                key: const ValueKey('assign-task-top'),
                onPressed: assignTask,
                icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                // A narrow tablet: short, so the tools stay on one line.
                label: Text(narrow ? 'Assign' : 'Assign a task'),
              );

        // Without the room for both, the tools get a line of their own under
        // the tabs (the view switch on the left, the actions on the right).
        final toolsBelow =
            !phone && frame < MediaQuery.textScalerOf(context).scale(1120);
        final views = [
          if (tab == SectionTab.mine && !phone && _query.isEmpty)
            SoftSegments<MyWeekLayout>(
              key: const ValueKey('layout-switch'),
              options: const [
                (MyWeekLayout.week, 'Week', ValueKey('layout-week')),
                (MyWeekLayout.board, 'Board', ValueKey('layout-board')),
                (MyWeekLayout.month, 'Month', ValueKey('layout-month')),
              ],
              selected: layout,
              onChanged: (v) => ref.read(myWeekLayoutProvider.notifier).set(v),
            ),
          // Team's People/Tasks sits where My week's Week/Board does, so
          // switching tabs keeps the header the same shape.
          if (tab == SectionTab.team && !phone && _query.isEmpty)
            const _TeamSwitch(),
        ];
        final actions = [
          // Every open visa task and its documents.
          if (tab == SectionTab.team) VisaBoardButton(meta: meta),
          if (!showSearch)
            IconButton(
              key: const ValueKey('search-open'),
              tooltip: 'Search tasks (/)',
              onPressed: _openSearch,
              icon: const Icon(Icons.search, size: 20),
            ),
          // (An upright tablet: by pulling the page down, so the tools stay
          // on one line.)
          if (!phone && !(context.sizes.isTouch && narrow))
            IconButton(
              key: const ValueKey('reports-refresh'),
              tooltip: 'Refresh',
              onPressed: () => ref.read(reportStartProvider.notifier).reload(),
              icon: const Icon(Icons.refresh, size: 20),
            ),
          if (!phone && meta.canAssign) assignButton,
          if (!phone && tab != SectionTab.team)
            Tooltip(
              message: 'New task (N)',
              child: FilledButton(
                key: const ValueKey('add-activity'),
                style: amberButton(theme),
                onPressed: newTask,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.add, size: 18),
                    const SizedBox(width: 6),
                    const TrText('New task'),
                    // No keys on a tablet, and the room is for the tools.
                    if (!context.sizes.isTouch) ...const [
                      SizedBox(width: 8),
                      KeyHint('N'),
                    ],
                  ],
                ),
              ),
            ),
        ];
        // Phones: behind the ⋯ of the page's one line.
        final phoneTools = <PhoneMenuItem>[
          (
            key: const ValueKey('search-open'),
            icon: Icons.search,
            label: 'Search tasks',
            onTap: _openSearch,
          ),
          if (tab == SectionTab.team)
            (
              key: const ValueKey('visa-board-open'),
              icon: Icons.badge_outlined,
              label: 'Visa checklists',
              onTap: () => showVisaBoard(context, meta: meta),
            ),
        ];
        final tools = Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: [...views, ...actions],
        );
        final toolbar = Row(
          key: const ValueKey('reports-toolbar'),
          children: [
            ...views,
            const SizedBox(width: 12),
            // Large text on a tablet: the actions go on two lines rather
            // than past the edge.
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 6,
                children: actions,
              ),
            ),
          ],
        );
        final fab = !phone || _query.isNotEmpty
            ? null
            : tab == SectionTab.mine
            ? PhoneFab(
                key: const ValueKey('add-activity'),
                tooltip: 'New task',
                onPressed: newTask,
              )
            : tab == SectionTab.team && meta.canAssign
            ? PhoneFab(
                key: const ValueKey('assign-task-top'),
                tooltip: 'Assign a task',
                icon: Icons.person_add_alt_1_outlined,
                onPressed: assignTask,
              )
            : null;
        // The tabs, the tools and the search stay; the work scrolls.
        final scroller = WithPhoneFab(
          fab: fab,
          page: RefreshIndicator(
            onRefresh: () => ref.read(reportStartProvider.notifier).reload(),
            child: SingleChildScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              // Phones: room under the last task for the round button.
              padding: EdgeInsets.fromLTRB(
                pad,
                phone ? 4 : 20,
                pad,
                fab == null ? 48 : 96,
              ),
              // Full width under the page title, as on the app's other pages.
              child: _Frame(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _WithPanel(
                      panel: !withPanel
                          ? null
                          : ReportSidePanel(
                              start: start,
                              toReview: waiting,
                              onOpen: (t) => _openTask(context, ref, meta, t),
                              onReview: () => setState(() {
                                _showTasks();
                                _tab = SectionTab.team;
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
                              SectionTab.mine => _MyBoard(
                                start: start,
                                phone: phone,
                                newTask: _newTask,
                                phoneTools: phoneTools,
                              ),
                              SectionTab.team => _TeamPage(
                                meta: meta,
                                phone: phone,
                                toReview: waiting,
                                phoneTools: phoneTools,
                              ),
                              _ => Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  ReportInsights(meta: meta),
                                  const SizedBox(height: 28),
                                  TrText(
                                    'Figures and exports',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 12),
                                  _TeamBoard(
                                    meta: meta,
                                    phone: phone,
                                    reporting: true,
                                    onShowBoard: () {
                                      _showTasks();
                                      setState(() => _tab = SectionTab.team);
                                    },
                                  ),
                                ],
                              ),
                            },
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        Widget line(double gap, Widget child) => Padding(
          padding: EdgeInsets.fromLTRB(pad, gap, pad, 0),
          child: _Frame(child: child),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionTabs(
              tab: tab,
              // (On a phone they're beside the switch of the part itself.)
              trailing: toolsBelow || phone ? null : tools,
              onPart: (v) {
                setState(() => _tab = v);
                if (_scroll.hasClients) _scroll.jumpTo(0);
              },
            ),
            if (toolsBelow) line(14, toolbar),
            if (showSearch) line(12, searchField),
            Expanded(child: scroller),
          ],
        );
      },
    );
  }
}

/// Team: who has reported (People) or the team's tasks (Tasks).
class _TeamPage extends ConsumerWidget {
  const _TeamPage({
    required this.meta,
    required this.phone,
    required this.toReview,
    this.phoneTools = const [],
  });

  final ReportsMeta meta;
  final bool phone;
  final int toReview;

  /// Phones: the page's small buttons (search), beside the switch.
  final List<PhoneMenuItem> phoneTools;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(teamLayoutProvider);
    void show(TeamLayout v) => ref.read(teamLayoutProvider.notifier).set(v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Wider screens have it in the page header, beside search; on the
        // board's lists a phone has it in one line with their filters.
        if (phone && layout == TeamLayout.people) ...[
          _PhoneTeamChoice(
            meta: meta,
            toReview: toReview,
            trailing: [
              PhoneMoreMenu(
                key: const ValueKey('team-more'),
                items: phoneTools,
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        switch (layout) {
          TeamLayout.people => TeamPeople(
            meta: meta,
            toReview: toReview,
            onReview: () => show(TeamLayout.tasks),
          ),
          TeamLayout.tasks => _TeamBoard(
            meta: meta,
            phone: phone,
            toReview: toReview,
            phoneTools: phoneTools,
            onShowBoard: () {},
          ),
        },
      ],
    );
  }
}

/// Phones: which of the team's lists is open (null: not chosen yet; what
/// waits for a decision, when there is any).
final _phoneListProvider = NotifierProvider<_PhoneList, BoardColumn?>(
  _PhoneList.new,
);

class _PhoneList extends Notifier<BoardColumn?> {
  @override
  BoardColumn? build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return null;
  }

  void set(BoardColumn v) => state = v;
}

/// Phones: Team's one line, "To review 2" with the lists and the people in
/// its menu, and what goes with them at the end.
class _PhoneTeamChoice extends ConsumerWidget {
  const _PhoneTeamChoice({
    required this.meta,
    required this.toReview,
    this.list = BoardColumn.review,
    this.trailing = const [],
  });

  final ReportsMeta meta;
  final int toReview;

  /// The list that's open.
  final BoardColumn list;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people = ref.watch(teamLayoutProvider) == TeamLayout.people;
    return PhoneChoice<BoardColumn?>(
      key: const ValueKey('team-switch'),
      options: [
        (
          BoardColumn.review,
          'To review',
          const ValueKey('team-tasks-tab'),
          toReview,
        ),
        (BoardColumn.toDo, 'To do', const ValueKey('team-list-toDo'), null),
        (
          BoardColumn.approved,
          'Approved',
          const ValueKey('team-list-approved'),
          null,
        ),
        (null, 'People', const ValueKey('team-people-tab'), null),
      ],
      selected: people ? null : list,
      onChanged: (v) {
        ref
            .read(teamLayoutProvider.notifier)
            .set(v == null ? TeamLayout.people : TeamLayout.tasks);
        if (v != null) ref.read(_phoneListProvider.notifier).set(v);
      },
      trailing: trailing,
    );
  }
}

/// Team's People or Tasks.
class _TeamSwitch extends ConsumerWidget {
  const _TeamSwitch();

  @override
  Widget build(BuildContext context, WidgetRef ref) => SoftSegments<TeamLayout>(
    key: const ValueKey('team-switch'),
    options: const [
      (TeamLayout.people, 'People', ValueKey('team-people-tab')),
      (TeamLayout.tasks, 'Tasks', ValueKey('team-tasks-tab')),
    ],
    selected: ref.watch(teamLayoutProvider),
    onChanged: ref.read(teamLayoutProvider.notifier).set,
  );
}

/// The page, with the side panel on its right when there's room.
class _WithPanel extends StatelessWidget {
  const _WithPanel({required this.child, required this.panel});

  final Widget child;
  final Widget? panel;

  @override
  Widget build(BuildContext context) {
    if (panel == null) return child;
    // A narrow column of its own (about a fifth of the page), so the
    // board keeps the room.
    return LayoutBuilder(
      builder: (context, box) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: child),
          const SizedBox(width: Dt.gap),
          SizedBox(
            width: (box.maxWidth * .22).clamp(280.0, 340.0),
            child: panel!,
          ),
        ],
      ),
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
    builder: (context) => ReportTheme(
      child: AppDialog(
        title: const TrText('Not sent'),
        content: Text(
          '“${t.description}” couldn’t be saved online: $why\n\n'
          'It stays on this device and is tried again with the others. '
          'Discard it if it isn’t needed any more.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const TrText('Keep'),
          ),
          FilledButton(
            key: const ValueKey('discard-queued'),
            onPressed: () => Navigator.pop(context, true),
            child: const TrText('Discard'),
          ),
        ],
      ),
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
      if (reasonLine(t).isNotEmpty) reasonLine(t),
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
    if (results == null) return const Skeleton(lines: 4);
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
          apart: true,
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

// ------------------------------------------------------------- My board ---

class _MyBoard extends ConsumerStatefulWidget {
  const _MyBoard({
    required this.start,
    required this.phone,
    required this.newTask,
    this.phoneTools = const [],
  });

  final ReportsStart start;
  final bool phone;

  /// Each time it changes, a new task to fill in (the N key).
  final ValueListenable<int> newTask;

  /// Phones: the page's small buttons (search), beside the switch.
  final List<PhoneMenuItem> phoneTools;

  @override
  ConsumerState<_MyBoard> createState() => _MyBoardState();
}

class _MyBoardState extends ConsumerState<_MyBoard> {
  ReportsMeta get meta => widget.start.meta;

  /// Choosing cards: the ids chosen (null: not choosing).
  Set<int>? _chosen;

  /// A change to every chosen card is being saved.
  bool _bulkBusy = false;

  @override
  void initState() {
    super.initState();
    widget.newTask.addListener(_onNewTask);
  }

  @override
  void didUpdateWidget(_MyBoard old) {
    super.didUpdateWidget(old);
    if (old.newTask != widget.newTask) {
      old.newTask.removeListener(_onNewTask);
      widget.newTask.addListener(_onNewTask);
    }
  }

  @override
  void dispose() {
    widget.newTask.removeListener(_onNewTask);
    super.dispose();
  }

  void _onNewTask() {
    if (mounted) _more('');
  }

  Future<void> _more(String typed, {DateTime? due}) async {
    final actions = TaskActions(context, ref);
    final saved = await showReportEditor(
      context,
      meta: meta,
      title: typed.isEmpty ? null : typed,
      due: due,
    );
    if (saved != null && mounted) {
      final o = (task: saved, queued: saved.pending);
      saved.isSubmitted
          ? actions.submitted(o, created: true)
          : actions.added(o);
    }
  }

  Future<void> _setStatus(ActivityReport t, ReportStatus s) async {
    if (s.needsReason) {
      final why = await _askWhyBlocked(context, t, s);
      if (why == null || !mounted) return;
      await TaskActions(context, ref).setStatus(t.copyWith(blocker: why), s);
      return;
    }
    await TaskActions(context, ref).setStatus(t, s);
  }

  Future<void> _done(ActivityReport t) =>
      finishTask(context, ref, meta: meta, task: t);

  /// Dropped on another column: onto In review sends it; back onto To do
  /// takes it back.
  Future<void> _move(ActivityReport t, BoardColumn to) async {
    if (to == BoardColumn.review) return _done(t);
    if (t.isSubmitted && to == BoardColumn.toDo) return _takeBack(t);
  }

  /// The columns: To do (returned work first, then blocked and overdue);
  /// work sent for review; what was approved in the last 7 days.
  Map<BoardColumn, List<ActivityReport>> _columns() {
    final today = meta.today;
    final tasks = widget.start.tasks;
    List<ActivityReport> inColumn(BoardColumn col) {
      final here = tasks.where(
        (t) => boardColumnOf(t) == col && !t.isSnoozedOn(today),
      );
      return [
        ..._byUrgency(here.where((t) => t.review == ReviewState.returned)),
        ..._openOrder(
          here.where((t) => t.review != ReviewState.returned),
          today,
        ),
      ];
    }

    final weekAgo = today.subtract(const Duration(days: 6));
    final sent = widget.start.submissions;
    bool recent(ActivityReport s) {
      final d = _localDay(s.reviewedAt) ?? _localDay(s.submittedAt) ?? s.date;
      return d != null && !d.isBefore(weekAgo);
    }

    return {
      BoardColumn.toDo: inColumn(BoardColumn.toDo),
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

  /// Whether [t] can be dragged to another day.
  bool _canReschedule(ActivityReport t) =>
      t.isOpen && t.isSaved && !t.pending && TaskRights.of(t, meta).changeDue;

  /// Dropped on another day of the week: due that day (or not scheduled).
  Future<void> _reschedule(ActivityReport t, DateTime? day) async {
    if (!_canReschedule(t)) {
      _snack(
        context,
        t.isAssigned
            ? 'Only ${t.assignedByName} can change when it’s due. Open it to '
                  'ask for more time.'
            : 'This task can’t be moved now.',
      );
      return;
    }
    try {
      await ref
          .read(reportOutboxProvider.notifier)
          .save(
            t.copyWith(
              dueDate: day,
              dueMinute: day == null ? null : t.dueMinute,
            ),
          );
      if (mounted) {
        _snack(
          context,
          day == null
              ? 'Not scheduled'
              : 'Due ${DateFormat('EEE d MMM').format(day)}',
        );
      }
    } catch (e) {
      if (mounted) _snack(context, describeReportError(e));
    }
  }

  Future<void> _takeBack(ActivityReport t) async {
    try {
      await ref.read(dailyReportsProvider).withdraw(t.id!);
      if (mounted) _snack(context, 'Back on your list');
    } catch (e) {
      if (mounted) _snack(context, describeReportError(e));
    }
  }

  Future<void> _pin(ActivityReport t, bool on) => _pinTask(context, ref, t, on);

  /// Your open tasks snoozed for now.
  List<ActivityReport> get _snoozed => [
    for (final t in widget.start.tasks)
      if (boardColumnOf(t) == BoardColumn.toDo && t.isSnoozedOn(meta.today)) t,
  ]..sort((a, b) => a.snoozedUntil!.compareTo(b.snoozedUntil!));

  Future<void> _snooze(ActivityReport t, DateTime? until) async {
    final queue = ref.read(editQueueProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final sent = await queue.snooze(t, until);
      if (!mounted) return;
      final what = until == null
          ? 'Back on your board'
          : 'Snoozed until ${snoozeDayText(until, meta.today)}';
      reportSnack(
        messenger,
        sent == null ? '$what. $_sendLater' : what,
        onUndo: () async {
          try {
            await queue.snooze(t, until == null ? t.snoozedUntil : null);
          } catch (e) {
            reportSnack(messenger, describeReportError(e));
          }
        },
      );
    } catch (e) {
      if (mounted) _snack(context, describeReportError(e));
    }
  }

  Future<void> _reorder(BoardColumn col, List<ActivityReport> order) async {
    try {
      await ref.read(dailyReportsProvider).reorder([
        for (final t in order)
          if (t.isSaved) t.id!,
      ]);
    } catch (e) {
      if (mounted) _snack(context, describeReportError(e));
    }
  }

  void _toggle(ActivityReport t) {
    final id = t.id;
    if (id == null || t.pending) return;
    setState(() {
      final chosen = _chosen ??= {};
      chosen.contains(id) ? chosen.remove(id) : chosen.add(id);
    });
  }

  /// The chosen tasks, as they are now.
  List<ActivityReport> get _chosenTasks => [
    // By id: what was sent is listed apart from what's still open.
    ...{
      for (final t in [...widget.start.submissions, ...widget.start.tasks])
        if (_chosen?.contains(t.id) ?? false) t.id: t,
    }.values,
  ];

  /// Runs [each] on every chosen task, then says how it went.
  Future<void> _bulk(
    String done,
    Future<void> Function(ActivityReport t) each, {
    Iterable<ActivityReport>? only,
  }) async {
    final tasks = (only ?? _chosenTasks).toList();
    if (tasks.isEmpty) return;
    setState(() => _bulkBusy = true);
    var n = 0;
    Object? failed;
    for (final t in tasks) {
      try {
        await each(t);
        n++;
      } catch (e) {
        failed = e;
      }
    }
    if (!mounted) return;
    setState(() {
      _bulkBusy = false;
      _chosen = null;
    });
    _snack(
      context,
      failed == null
          ? '$done $n task${n == 1 ? '' : 's'}'
          : '$done $n of ${tasks.length}. ${describeReportError(failed)}',
    );
  }

  List<BulkAction> _bulkActions() {
    final chosen = _chosenTasks;
    final service = ref.read(dailyReportsProvider);
    final queue = ref.read(editQueueProvider.notifier);
    final outbox = ref.read(reportOutboxProvider.notifier);
    final open = [
      for (final t in chosen)
        if (boardColumnOf(t) == BoardColumn.toDo) t,
    ];
    final sendable = [
      for (final t in open)
        if (!t.status.needsReason) t,
    ];
    final deletable = [
      for (final t in chosen)
        if (canDeleteTask(
          meta,
          t,
          admin: ref.read(isAdminProvider),
          blocked: ref.read(blockedActionsProvider),
        ))
          t,
    ];
    final allPinned =
        chosen.isNotEmpty && chosen.every((t) => t.isPinnedBy(meta.myId));
    return [
      BulkAction(
        id: 'send',
        icon: Icons.send_outlined,
        label: 'Send for review',
        hint: 'Only open work that isn’t blocked or waiting can be sent.',
        onPressed: sendable.isEmpty
            ? null
            : () async {
                final actions = TaskActions(context, ref);
                final all = await showWrapUp(
                  context,
                  meta: meta,
                  tasks: sendable,
                );
                if (all == null || !mounted) return;
                setState(() => _chosen = null);
                _sentSnack(actions, all);
              },
      ),
      BulkAction(
        id: 'status',
        icon: Icons.timelapse,
        label: 'Status',
        menu: open.isEmpty
            ? const []
            : [
                for (final s in const [
                  ReportStatus.toDo,
                  ReportStatus.inProgress,
                ])
                  (
                    s.label,
                    () => _bulk(
                      'Set to ${s.label}:',
                      (t) => outbox.save(t.withStatus(s)),
                      only: open,
                    ),
                  ),
              ],
      ),
      BulkAction(
        id: 'pin',
        icon: allPinned ? Icons.push_pin_outlined : Icons.push_pin,
        label: allPinned ? 'Unpin' : 'Pin',
        onPressed: chosen.isEmpty
            ? null
            : () => _bulk(
                allPinned ? 'Unpinned' : 'Pinned',
                (t) => queue.pin(t, on: !allPinned),
              ),
      ),
      BulkAction(
        id: 'snooze',
        icon: Icons.snooze,
        label: 'Snooze',
        menu: open.isEmpty
            ? const []
            : [
                for (final (label, day) in snoozeChoices(meta.today))
                  (
                    label,
                    () => _bulk(
                      'Snoozed',
                      (t) => queue.snooze(t, day),
                      only: open,
                    ),
                  ),
              ],
      ),
      BulkAction(
        id: 'delete',
        icon: Icons.delete_outline,
        label: 'Delete',
        danger: true,
        hint: 'None of these can be deleted by you.',
        onPressed: deletable.isEmpty
            ? null
            : () async {
                if (!await _confirmBulkDelete(context, deletable.length)) {
                  return;
                }
                await _bulk(
                  'Deleted',
                  (t) => service.delete(t.id!),
                  only: deletable,
                );
              },
      ),
    ];
  }

  void _chooseAll() => setState(
    () => _chosen = {
      for (final col in _columns().values)
        for (final t in col)
          if (t.isSaved && !t.pending) t.id!,
    },
  );

  Future<void> _delete(ActivityReport t) => _deleteTask(context, ref, t);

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
    if (all == null || !mounted) return;
    _sentSnack(actions, all);
  }

  /// "Sent N tasks for review", with Undo.
  void _sentSnack(TaskActions actions, List<SaveOutcome> all) {
    if (all.isEmpty) return;
    final queued = all.where((o) => o.queued).length;
    actions.snack(
      'Sent ${all.length} task${all.length == 1 ? '' : 's'} for review'
      '${queued == 0 ? '' : ' ($queued not sent yet)'}',
      onUndo: () => actions.undoAll(all),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final columns = _columns();
    final wrappable = [
      for (final t in columns[BoardColumn.toDo]!)
        if (!t.pending && !t.status.needsReason) t,
    ];
    // A slim bar over the board: a word on who's expected to report, then
    // Wrap up my day and New task at the far end.
    final layout = ref.watch(myWeekLayoutProvider);
    // Week and Month are calendars: no selecting or wrapping up there.
    final byWeek = layout != MyWeekLayout.board;
    final buttons = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        if (!byWeek && ref.watch(mayDoProvider(ActionRight.bulkTasks)))
          Tooltip(
            message: 'Choose several tasks',
            child: OutlinedButton.icon(
              key: const ValueKey('board-select-mode'),
              onPressed: () => setState(() => _chosen = {}),
              icon: const Icon(Icons.checklist_rtl, size: 18),
              label: const TrText('Select'),
            ),
          ),
        if (wrappable.isNotEmpty && !byWeek)
          OutlinedButton.icon(
            key: const ValueKey('wrap-up'),
            onPressed: () => _wrapUp(wrappable),
            icon: const Icon(Icons.done_all, size: 18),
            label: Text(widget.phone ? 'Wrap up' : 'Wrap up my day'),
          ),
      ],
    );
    final note = meta.myDepartmentId == null
        ? TrText(
            'You aren’t in a department, so you aren’t expected to report '
            'daily, but you can still keep your own tasks here.',
            style: muted,
          )
        : null;
    // Phones: what to see on the left, the other actions behind ⋯ (New task
    // is the button in the corner).
    final phoneBar = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (note != null) ...[note, const SizedBox(height: 8)],
        PhoneChoice<MyWeekLayout>(
          key: const ValueKey('layout-switch'),
          options: const [
            (MyWeekLayout.week, 'Week', ValueKey('layout-week'), null),
            (MyWeekLayout.board, 'Everything', ValueKey('layout-board'), null),
            (MyWeekLayout.month, 'Month', ValueKey('layout-month'), null),
          ],
          selected: layout,
          onChanged: ref.read(myWeekLayoutProvider.notifier).set,
          trailing: [
            PhoneMoreMenu(
              key: const ValueKey('board-more'),
              tooltip: 'More task actions',
              items: [
                ...widget.phoneTools,
                if (meta.canAssign)
                  (
                    key: const ValueKey('assign-task-mine'),
                    icon: Icons.person_add_alt_1_outlined,
                    label: 'Assign a task',
                    onTap: () =>
                        showReportEditor(context, meta: meta, assign: true),
                  ),
                if (!byWeek)
                  (
                    key: const ValueKey('board-select-mode'),
                    icon: Icons.checklist_rtl,
                    label: 'Select several',
                    onTap: () => setState(() => _chosen = {}),
                  ),
                if (wrappable.isNotEmpty && !byWeek)
                  (
                    key: const ValueKey('wrap-up'),
                    icon: Icons.done_all,
                    label: 'Wrap up my day',
                    onTap: () => _wrapUp(wrappable),
                  ),
              ],
            ),
          ],
        ),
      ],
    );
    // Narrow (or large text): the note above, the buttons under it.
    final bar = widget.phone
        ? KeyedSubtree(key: const ValueKey('my-board-bar'), child: phoneBar)
        : LayoutBuilder(
            key: const ValueKey('my-board-bar'),
            builder: (context, box) => box.maxWidth < 640
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (note != null) ...[note, const SizedBox(height: 8)],
                      Align(alignment: Alignment.centerRight, child: buttons),
                    ],
                  )
                : note == null
                ? Align(alignment: Alignment.centerRight, child: buttons)
                : Row(
                    children: [
                      Expanded(child: note),
                      const SizedBox(width: 12),
                      buttons,
                    ],
                  ),
          );

    final chosen = _chosen;
    final report = meta.myDepartmentId == null
        ? null
        : TodayReportBar(
            meta: meta,
            tasks: widget.start.tasks,
            sent: widget.start.submissions,
            onSend: wrappable.isEmpty ? null : () => _wrapUp(wrappable),
          );
    return Column(
      key: const ValueKey('my-today'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (chosen != null || !byWeek || widget.phone || note != null)
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            child: chosen == null
                ? bar
                : BulkBar(
                    count: chosen.length,
                    busy: _bulkBusy,
                    actions: _bulkActions(),
                    onAll: _chooseAll,
                    onDone: () => setState(() => _chosen = null),
                  ),
          ),
        if (chosen != null || !byWeek || widget.phone || note != null)
          const SizedBox(height: 16),
        if (layout == MyWeekLayout.month) ...[
          MonthView(
            key: const ValueKey('month-layout'),
            meta: meta,
            tasks: widget.start.tasks,
            sent: widget.start.submissions,
            agenda: widget.phone,
            onOpen: (t) => _openTask(context, ref, meta, t),
            onAdd: (day) => _more('', due: day),
          ),
          if (report != null) ...[const SizedBox(height: 16), report],
        ] else if (byWeek) ...[
          if (widget.phone)
            PhoneWeek(
              meta: meta,
              tasks: widget.start.tasks,
              sent: widget.start.submissions,
              onOpen: (t) => _openTask(context, ref, meta, t),
              report: report,
            )
          else ...[
            WeekView(
              meta: meta,
              tasks: widget.start.tasks,
              sent: widget.start.submissions,
              onOpen: (t) => _openTask(context, ref, meta, t),
              onAdd: (day) => _more('', due: day),
              onMove: _reschedule,
              canMove: _canReschedule,
            ),
            if (report != null) ...[const SizedBox(height: 16), report],
          ],
        ] else
          TaskBoard(
            key: const ValueKey('task-board'),
            columns: columns,
            meta: meta,
            snoozed: _snoozed,
            onSnooze: _snooze,
            onReorder: _reorder,
            selected: chosen,
            onSelect: _toggle,
            onOpen: (t) => _openTask(context, ref, meta, t),
            onMove: _move,
            onAdd: () => _more(''),
            onTakeBack: _takeBack,
            onStatus: _setStatus,
            onDone: _done,
            onPin: _pin,
            onDuplicate: (t) => _duplicateTask(context, ref, meta, t),
            canDelete: (t) => canDeleteTask(
              meta,
              t,
              admin: ref.read(isAdminProvider),
              blocked: ref.read(blockedActionsProvider),
            ),
            onDelete: _delete,
          ),
      ],
    );
  }
}

/// Asks before deleting [n] tasks at once.
Future<bool> _confirmBulkDelete(BuildContext context, int n) async =>
    await showAppDialog<bool>(
      context: context,
      builder: (context) => ReportTheme(
        child: AppDialog(
          title: Text('Delete $n task${n == 1 ? '' : 's'}?'),
          content: const TrText(
            'They’re deleted for everyone. This can’t be undone.',
          ),
          actions: [
            DismissButton(
              'Cancel',
              onPressed: () => Navigator.of(context).pop(false),
            ),
            FilledButton(
              key: const ValueKey('bulk-delete-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: Clarity.of(Theme.of(context)).negativeFg,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: const TrText('Delete'),
            ),
          ],
        ),
      ),
    ) ==
    true;

/// Said when an edit waits on this device for the connection.
const _sendLater = 'It’s sent when you’re back online.';

/// Pins [t] to the top of this person's board, or unpins it.
Future<void> _pinTask(
  BuildContext context,
  WidgetRef ref,
  ActivityReport t,
  bool on,
) async {
  try {
    final sent = await ref.read(editQueueProvider.notifier).pin(t, on: on);
    final what = on ? 'Pinned to the top' : 'Unpinned';
    if (context.mounted) {
      _snack(context, sent == null ? '$what. $_sendLater' : what);
    }
  } catch (e) {
    if (context.mounted) _snack(context, describeReportError(e));
  }
}

/// Opens New task as a copy of [t], and says it was added.
Future<void> _duplicateTask(
  BuildContext context,
  WidgetRef ref,
  ReportsMeta meta,
  ActivityReport t,
) async {
  final actions = TaskActions(context, ref);
  final saved = await duplicateTask(context, meta: meta, task: t);
  if (saved == null) return;
  final o = (task: saved, queued: saved.pending);
  saved.isSubmitted ? actions.submitted(o, created: true) : actions.added(o);
}

/// Asks first, then deletes [t] (with Undo while the note shows).
Future<void> _deleteTask(
  BuildContext context,
  WidgetRef ref,
  ActivityReport t,
) async {
  final sure = await showAppDialog<bool>(
    context: context,
    builder: (context) => ReportTheme(
      child: AppDialog(
        title: const TrText('Delete this task?'),
        content: Text('“${t.description}” is deleted for everyone.'),
        actions: [
          DismissButton(
            'Cancel',
            onPressed: () => Navigator.of(context).pop(false),
          ),
          FilledButton(
            key: const ValueKey('board-delete-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: Clarity.of(Theme.of(context)).negativeFg,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const TrText('Delete'),
          ),
        ],
      ),
    ),
  );
  if (sure != true || !context.mounted) return;
  TaskActions(context, ref).delete(t);
}

/// A time from the server (UTC) as the local day it fell on.
DateTime? _localDay(DateTime? d) {
  if (d == null) return null;
  final l = d.toLocal();
  return DateTime(l.year, l.month, l.day);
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

/// Asks why [t] is blocked, or who it's waiting on ([s]); null when
/// cancelled.
Future<String?> _askWhyBlocked(
  BuildContext context,
  ActivityReport t, [
  ReportStatus s = ReportStatus.blocked,
]) => showAppDialog<String>(
  context: context,
  builder: (_) => ReportTheme(
    child: _BlockedDialog(task: t, status: s),
  ),
);

class _BlockedDialog extends StatefulWidget {
  const _BlockedDialog({required this.task, required this.status});
  final ActivityReport task;
  final ReportStatus status;

  @override
  State<_BlockedDialog> createState() => _BlockedDialogState();
}

class _BlockedDialogState extends State<_BlockedDialog> {
  late final _why = TextEditingController(
    text: widget.task.status == widget.status ? widget.task.blocker : '',
  );
  String? _error;
  bool get _waiting => widget.status == ReportStatus.waiting;

  @override
  void dispose() {
    _why.dispose();
    super.dispose();
  }

  void _save() {
    final why = _why.text.trim();
    if (why.isEmpty) {
      setState(
        () => _error = _waiting
            ? 'Say who or what it’s waiting on.'
            : 'Say what is blocking it, so someone can help.',
      );
      return;
    }
    Navigator.pop(context, why);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppDialog(
      title: Text(_waiting ? 'Waiting on who?' : 'Why is it blocked?'),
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
              spellCheckConfiguration: AppSpellCheck.configuration,
              contextMenuBuilder: spellCheckMenu,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                hintText: _waiting
                    ? 'A person, a reply, a document…'
                    : 'The problem, and the help you need',
                counterText: '',
                errorText: _error,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _waiting
                  ? 'No due-time alert while it waits. Your manager sees this.'
                  : 'Your manager sees this.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: Dt.textMuted(theme),
              ),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('block-save'),
          onPressed: _save,
          child: const TrText('Save'),
        ),
      ],
    );
  }
}

// ----------------------------------------------------------- Team board ---

enum _Period {
  today('Today'),
  week('This week'),
  month('This month'),
  custom('Dates…');

  const _Period(this.label);
  final String label;
}

/// The Team board's filters, kept while the app is open so going to My
/// board and back doesn't lose them. Each person signed in starts afresh.
class _TeamFilters {
  int? departmentId;
  int? userId;
  TaskUrgency? urgency;
  bool overdue = false;
  bool assignedByMe = false;

  /// Only blocked work (on the board; the figures below are unchanged).
  bool blocked = false;

  /// The board and reporting as last loaded: shown at once when the Team
  /// board opens again (then brought up to date quietly), instead of
  /// loading from nothing each time.
  Map<BoardColumn, List<ActivityReport>>? columns;
  Set<int> reviewable = {};
  ReportSummary? summary;
  _Period? period;
  DateTime? from;
  DateTime? to;

  /// Another filter: what was kept is for the old one.
  void forget() {
    columns = null;
    summary = null;
  }

  bool get any =>
      departmentId != null ||
      userId != null ||
      urgency != null ||
      overdue ||
      assignedByMe ||
      blocked;

  /// How many are on.
  int get count => [
    departmentId != null,
    userId != null,
    urgency != null,
    overdue,
    assignedByMe,
    blocked,
  ].where((on) => on).length;

  void clear() {
    departmentId = null;
    userId = null;
    urgency = null;
    overdue = false;
    assignedByMe = false;
    blocked = false;
    forget();
  }
}

final _teamFiltersProvider = Provider<_TeamFilters>((ref) {
  ref.watch(currentUserProvider.select((u) => u?.id));
  return _TeamFilters();
});

/// The team's work as a board, for the people who review it: open work,
/// what's blocked, what's waiting for review (approve or return it right
/// on the card) and what was approved this week. Filters narrow it to a
/// department, a person, an urgency, overdue work or work you assigned.
/// Below, for those who oversee departments: who has reported, the
/// figures and department totals for a period, and the exports.
class _TeamBoard extends ConsumerStatefulWidget {
  const _TeamBoard({
    required this.meta,
    required this.phone,
    this.reporting = false,
    this.toReview = 0,
    this.phoneTools = const [],
    this.onShowBoard,
  });

  final ReportsMeta meta;
  final bool phone;

  /// How many wait for this person's review.
  final int toReview;

  /// Phones: the page's other actions, for ⋯.
  final List<PhoneMenuItem> phoneTools;

  /// The Reporting tab: who has reported, the figures and the exports,
  /// instead of the board.
  final bool reporting;

  /// From Reporting: back to the board (a name or department was picked).
  final VoidCallback? onShowBoard;

  @override
  ConsumerState<_TeamBoard> createState() => _TeamBoardState();
}

class _TeamBoardState extends ConsumerState<_TeamBoard> {
  late final _TeamFilters _f = ref.read(_teamFiltersProvider);
  int? get _departmentId => _f.departmentId;
  set _departmentId(int? v) => _f.departmentId = v;
  int? get _userId => _f.userId;
  set _userId(int? v) => _f.userId = v;
  TaskUrgency? get _urgency => _f.urgency;
  set _urgency(TaskUrgency? v) => _f.urgency = v;
  bool get _overdue => _f.overdue;
  set _overdue(bool v) => _f.overdue = v;
  bool get _assignedByMe => _f.assignedByMe;
  set _assignedByMe(bool v) => _f.assignedByMe = v;
  bool get _blocked => _f.blocked;
  set _blocked(bool v) => _f.blocked = v;

  /// The filters, scrolled back into view when a name below picks one.
  final _top = GlobalKey(debugLabel: 'team board top');

  /// What's on the board, and the work this person may review.
  Map<BoardColumn, List<ActivityReport>>? _columns;
  Set<int> _reviewable = {};

  /// Choosing cards: the ids chosen (null: not choosing).
  Set<int>? _chosen;
  bool _bulkBusy = false;

  List<ActivityReport> get _chosenTasks => [
    for (final col in (_columns ?? const {}).values)
      for (final t in col)
        if (_chosen?.contains(t.id) ?? false) t,
  ];

  void _toggle(ActivityReport t) {
    final id = t.id;
    if (id == null || t.pending) return;
    setState(() {
      final chosen = _chosen ??= {};
      chosen.contains(id) ? chosen.remove(id) : chosen.add(id);
    });
  }

  /// Runs [each] on [tasks], then says how it went and reloads.
  Future<void> _bulk(
    String done,
    List<ActivityReport> tasks,
    Future<void> Function(ActivityReport t) each,
  ) async {
    if (tasks.isEmpty) return;
    setState(() => _bulkBusy = true);
    var n = 0;
    Object? failed;
    for (final t in tasks) {
      try {
        await each(t);
        n++;
      } catch (e) {
        failed = e;
      }
    }
    if (!mounted) return;
    setState(() {
      _bulkBusy = false;
      _chosen = null;
    });
    _snack(
      context,
      failed == null
          ? '$done $n task${n == 1 ? '' : 's'}'
          : '$done $n of ${tasks.length}. ${describeReportError(failed)}',
    );
    _load();
  }

  /// Opens task #[id] (from the week summary).
  Future<void> _openById(int id) async {
    try {
      final found = await ref
          .read(dailyReportsProvider)
          .list(ReportFilter(search: '#$id', limit: 1));
      if (!mounted) return;
      final t = found.where((t) => t.id == id).firstOrNull;
      if (t == null) {
        _snack(context, 'That task no longer exists.');
        return;
      }
      await _openTask(context, ref, meta, t);
    } catch (e) {
      if (mounted) _snack(context, describeReportError(e));
    }
  }

  List<BulkAction> _bulkActions() {
    final chosen = _chosenTasks;
    final service = ref.read(dailyReportsProvider);
    final queue = ref.read(editQueueProvider.notifier);
    final outbox = ref.read(reportOutboxProvider.notifier);
    final admin = ref.read(isAdminProvider);
    final reviewable = [
      for (final t in chosen)
        if (t.isSubmitted && !t.pending && _canReview(t)) t,
    ];
    // Moved to someone else: open work its giver, a head over it or an
    // admin may change (the online database checks each).
    final movable = [
      for (final t in chosen)
        if (boardColumnOf(t, team: true) == BoardColumn.toDo &&
            (t.assignedBy == meta.myId || admin || _canReview(t)))
          t,
    ];
    final deletable = [
      for (final t in chosen)
        if (canDeleteTask(
          meta,
          t,
          admin: admin,
          blocked: ref.read(blockedActionsProvider),
        ))
          t,
    ];
    final allPinned =
        chosen.isNotEmpty && chosen.every((t) => t.isPinnedBy(meta.myId));
    return [
      BulkAction(
        id: 'approve',
        icon: Icons.check,
        label: 'Approve',
        hint: 'None of these is waiting for your review.',
        onPressed: reviewable.isEmpty
            ? null
            : () async {
                await _approveAll(reviewable);
                if (mounted) setState(() => _chosen = null);
              },
      ),
      BulkAction(
        id: 'reassign',
        icon: Icons.person_add_alt,
        label: 'Reassign',
        hint: 'Only open work you gave, oversee or (as an admin) any.',
        onPressed: movable.isEmpty
            ? null
            : () async {
                final to = await pickPerson(
                  context,
                  meta: meta,
                  away: true,
                  title:
                      'Give ${movable.length} task${movable.length == 1 ? '' : 's'} to…',
                  people: [
                    for (final p in meta.people)
                      if (p.active) p,
                  ]..sort((a, b) => a.fullName.compareTo(b.fullName)),
                );
                if (to == null || !mounted) return;
                await _bulk('Gave ${to.fullName}', [
                  for (final t in movable)
                    if (t.userId != to.id) t,
                ], (t) => outbox.save(t.copyWith(userId: to.id)));
              },
      ),
      BulkAction(
        id: 'pin',
        icon: allPinned ? Icons.push_pin_outlined : Icons.push_pin,
        label: allPinned ? 'Unpin' : 'Pin',
        onPressed: chosen.isEmpty
            ? null
            : () => _bulk(
                allPinned ? 'Unpinned' : 'Pinned',
                chosen,
                (t) => queue.pin(t, on: !allPinned),
              ),
      ),
      BulkAction(
        id: 'delete',
        icon: Icons.delete_outline,
        label: 'Delete',
        danger: true,
        hint: 'None of these can be deleted by you.',
        onPressed: deletable.isEmpty
            ? null
            : () async {
                if (!await _confirmBulkDelete(context, deletable.length)) {
                  return;
                }
                await _bulk('Deleted', deletable, (t) => service.delete(t.id!));
              },
      ),
    ];
  }

  Object? _error;
  bool _loading = false;
  final Set<int> _busy = {};
  final Set<int> _reminding = {};
  int _seq = 0;
  Timer? _timer;

  // The reporting below the board.
  var _period = _Period.today;
  late DateTime _from = widget.meta.today;
  late DateTime _to = widget.meta.today;
  ReportSummary? _summary;
  bool _exporting = false;
  int _summarySeq = 0;

  /// The period and people [_summary] is of, and why it couldn't be read.
  (DateTime, DateTime, int?, int?)? _summaryOf;
  Object? _summaryError;

  ReportsMeta get meta => widget.meta;

  @override
  void initState() {
    super.initState();
    // What was on the board last time, while it's brought up to date.
    _columns = _f.columns;
    _reviewable = _f.reviewable;
    if (_f.period != null && _f.from != null && _f.to != null) {
      _period = _f.period!;
      // Today, this week and this month as they are now, not as they were
      // when this was last open (yesterday, say).
      final (from, to) = _period == _Period.custom
          ? (_f.from!, _f.to!)
          : _rangeFor(_period, meta.today);
      _from = from;
      _to = to;
      if (_from == _f.from && _to == _f.to) {
        _summary = _f.summary;
        _summaryOf = (_from, _to, _departmentId, _userId);
      }
    }
    _load();
    // Picks up new work sent for review even when the count stays the same.
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted &&
          !widget.reporting &&
          PageActivity.read(context) &&
          ref.read(appVisibleProvider)) {
        _loadBoard();
      }
    });
    // The window shown again after being minimised: catch up at once.
    ref.listenManual(appVisibleProvider, (before, visible) {
      if (visible && before == false && mounted && PageActivity.read(context)) {
        _load();
      }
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
  void didUpdateWidget(_TeamBoard old) {
    super.didUpdateWidget(old);
    if (old.meta.today != widget.meta.today) {
      if (_period != _Period.custom) {
        final range = _rangeFor(_period, widget.meta.today);
        _from = range.$1;
        _to = range.$2;
      }
      _load();
    }
  }

  @override
  void dispose() {
    _filtered.dispose();
    _timer?.cancel();
    super.dispose();
  }

  /// What this page shows, read again: the board, or the figures.
  void _load() {
    if (!widget.reporting) {
      _loadBoard();
    } else if (meta.seesOthers) {
      _loadSummary();
    }
  }

  ReportFilter _filter({
    bool openOnly = false,
    List<ReviewState>? reviews,
    DateTime? from,
  }) => ReportFilter(
    departmentId: _departmentId,
    userId: _userId,
    urgency: _urgency,
    overdueOnly: _overdue,
    assignedByMe: _assignedByMe,
    // Someone who only sees their own work: just what they gave others
    // or review.
    oversee: meta.scope == ReportScope.own,
    openOnly: openOnly,
    reviews: reviews,
    from: from,
    limit: 500,
  );

  Future<void> _loadBoard() async {
    final seq = ++_seq;
    setState(() => _loading = true);
    final service = ref.read(dailyReportsProvider);
    try {
      final r = await Future.wait([
        service.list(_filter(openOnly: true)),
        service.list(_filter(reviews: const [ReviewState.submitted])),
        service.list(
          _filter(
            reviews: const [ReviewState.approved],
            from: meta.today.subtract(const Duration(days: 6)),
          ),
        ),
        if (meta.reviews)
          service.list(const ReportFilter(toReview: true, limit: 500)),
      ]);
      if (!mounted || seq != _seq) return;
      setState(() {
        _columns = _arrange([...r[0], ...r[1], ...r[2]]);
        // Approving was taken away: nothing to review here.
        _reviewable =
            meta.reviews && !ref.read(blockedActionsProvider).contains('review')
            ? {for (final t in r[3]) ?t.id}
            : {};
        _error = null;
        _loading = false;
      });
      _f
        ..columns = _columns
        ..reviewable = _reviewable;
    } catch (e) {
      if (mounted && seq == _seq) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  /// Each task in its column: under To do, returned work first,
  /// then blocked and overdue, then by urgency; work waiting for review
  /// oldest first; approved newest first. The Blocked filter keeps only
  /// blocked work.
  Map<BoardColumn, List<ActivityReport>> _arrange(List<ActivityReport> all) {
    final byId = <int, ActivityReport>{
      for (final t in all)
        if (t.id != null && (!_blocked || t.status == ReportStatus.blocked))
          t.id!: t,
    };
    final cols = {for (final c in TaskBoard.teamBoard) c: <ActivityReport>[]};
    for (final t in byId.values) {
      cols[boardColumnOf(t, team: true)]!.add(t);
    }
    final today = meta.today;
    DateTime when(ActivityReport t) =>
        t.submittedAt ?? t.date ?? DateTime(1970);
    List<ActivityReport> open(BoardColumn col) => [
      ..._byUrgency(cols[col]!.where((t) => t.review == ReviewState.returned)),
      ..._openOrder(
        cols[col]!.where((t) => t.review != ReviewState.returned),
        today,
      ),
    ];
    return {
      BoardColumn.toDo: open(BoardColumn.toDo),
      BoardColumn.review: [...cols[BoardColumn.review]!]
        ..sort((a, b) => when(a).compareTo(when(b))),
      BoardColumn.approved: [...cols[BoardColumn.approved]!]
        ..sort(
          (a, b) =>
              (b.reviewedAt ?? when(b)).compareTo(a.reviewedAt ?? when(a)),
        ),
    };
  }

  Future<void> _loadSummary() async {
    final seq = ++_summarySeq;
    final of = (_from, _to, _departmentId, _userId);
    try {
      final s = await ref
          .read(dailyReportsProvider)
          .summary(_from, _to, departmentId: _departmentId, userId: _userId);
      if (mounted && seq == _summarySeq) {
        setState(() {
          _summary = s;
          _summaryOf = of;
          _summaryError = null;
        });
        _f
          ..summary = s
          ..period = _period
          ..from = _from
          ..to = _to;
      }
    } catch (e) {
      if (mounted && seq == _summarySeq) {
        setState(() {
          _summaryError = e;
          // Never another period's figures under this one's name.
          if (_summaryOf != of) _summary = null;
        });
      }
    }
  }

  // ------------------------------------------------------------ review --

  Future<bool> _review(ActivityReport t, {String comment = ''}) async {
    // Already being approved or returned (a double click, a drop while
    // the button's at work): not sent twice.
    if (_busy.contains(t.id)) return false;
    setState(() => _busy.add(t.id!));
    try {
      await ref
          .read(dailyReportsProvider)
          .review(t.id!, approve: comment.isEmpty, comment: comment);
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
      _snack(context, 'Approved “${t.description}”');
      _load();
    }
  }

  Future<void> _return(ActivityReport t) async {
    final note = await showAppDialog<String>(
      context: context,
      builder: (_) => ReportTheme(
        child: _ReturnDialog(task: t, people: widget.meta.mentionable),
      ),
    );
    if (note == null || !mounted) return;
    if (await _review(t, comment: note) && mounted) {
      _snack(context, 'Returned “${t.description}” with your comment');
      _load();
    }
  }

  Future<void> _approveAll(List<ActivityReport> tasks) async {
    final yes = await showAppDialog<bool>(
      context: context,
      builder: (context) => ReportTheme(
        child: AppDialog(
          title: Text(
            'Approve ${tasks.length} task${tasks.length == 1 ? '' : 's'}?',
          ),
          content: Text(
            tasks.length == 1
                ? 'The task waiting for your review on this board is '
                      'approved, and its owner is told.'
                : 'All ${tasks.length} tasks waiting for your review on this '
                      'board are approved, and each person is told.',
          ),
          actions: [
            DismissButton(
              'Cancel',
              onPressed: () => Navigator.pop(context, false),
            ),
            FilledButton(
              key: const ValueKey('approve-all-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: const TrText('Approve all'),
            ),
          ],
        ),
      ),
    );
    if (yes != true || !mounted) return;
    var done = 0;
    for (final t in tasks) {
      if (!await _review(t)) break;
      done++;
    }
    if (!mounted) return;
    // Stopped part-way (the reason was said): how far it got.
    _snack(
      context,
      done == tasks.length
          ? 'Approved $done task${done == 1 ? '' : 's'}'
          : 'Approved $done of ${tasks.length} tasks',
    );
    _load();
  }

  /// Dropped on Approved: approve it. Back on To do: return it.
  void _move(ActivityReport t, BoardColumn to) {
    if (to == BoardColumn.approved) _approve(t);
    if (to == BoardColumn.toDo) _return(t);
  }

  bool _canReview(ActivityReport t) => _reviewable.contains(t.id);

  void _pickPerson(int? id) {
    setState(() => _userId = id);
    _load();
  }

  /// From the lists below: their work, scrolled back up to the board.
  void _showOnBoard({int? person, int? department}) {
    if (department != null) {
      _pickDepartment(department);
    } else {
      _pickPerson(person);
    }
    widget.onShowBoard?.call();
    // The board (and its filters) at the top, once it's shown.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final top = _top.currentContext;
      if (!mounted || top == null) return;
      Scrollable.ensureVisible(
        top,
        duration: Motion.of(context, const Duration(milliseconds: 300)),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _clearFilters() {
    setState(_f.clear);
    _load();
  }

  void _pickDepartment(int? id) {
    setState(() {
      _departmentId = id;
      if (_userId != null &&
          !meta.people.any((p) => p.id == _userId && p.departmentId == id)) {
        _userId = null;
      }
    });
    _load();
  }

  // --------------------------------------------------------- reporting --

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
    _loadSummary();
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
    if (_urgency != null) 'Urgency: ${_urgency!.label}',
    if (_assignedByMe) 'Assigned by me',
  ].join(' · ');

  String get _reportTitle {
    if (_userId != null) return 'Staff Activity Report';
    return switch (_period) {
      _Period.today => 'Daily Operations Report',
      _Period.week => 'Weekly Performance Report',
      _Period.month => 'Monthly Operations Report',
      _Period.custom => 'Operations Report',
    };
  }

  /// One person's week (Monday to today) as a printable PDF, whatever the
  /// board is filtered to.
  Future<void> _weeklyFor(ReportPerson person) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final to = meta.today;
      final from = to.subtract(Duration(days: to.weekday - 1));
      final service = ref.read(dailyReportsProvider);
      final results = await Future.wait([
        service.summary(from, to, userId: person.id),
        service.listAll(
          ReportFilter(
            from: from,
            to: to,
            userId: person.id,
            reviews: const [
              ReviewState.submitted,
              ReviewState.approved,
              ReviewState.returned,
            ],
          ),
        ),
      ]);
      final f = DateFormat('d MMM y');
      final report = OperationsReport(
        title: 'Weekly report · ${person.fullName}',
        periodLabel: '${f.format(from)} – ${f.format(to)}',
        filtersLabel: [
          meta.department(person.departmentId)?.name ?? 'No department',
          person.fullName,
        ].join(' · '),
        generatedBy: meta.myName,
        generatedAt: DateTime.now(),
        summary: results[0] as ReportSummary,
        entries: results[1] as List<ActivityReport>,
        departments: meta.departments,
      );
      final bytes = await operationsReportToPdf(
        report,
        fonts: await PrintFonts.load(),
      );
      if (!mounted) return;
      await deliverFile(
        context,
        dialogTitle: 'Save ${report.title}',
        fileName: '${report.fileStem}.pdf',
        extension: 'pdf',
        bytes: bytes,
      );
    } catch (e) {
      if (mounted) _snack(context, 'Couldn’t make the report: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// The work sent in the period, with the figures, as a PDF or Excel.
  Future<void> _export(bool pdf) async {
    if (_summary == null || _exporting) return;
    setState(() => _exporting = true);
    try {
      final service = ref.read(dailyReportsProvider);
      final (title, period, filters) = (
        _reportTitle,
        _periodLabel,
        _filtersLabel,
      );
      // The figures are asked for with the entries: those on the page may
      // still be the last period's, or a while old.
      final results = await Future.wait([
        service.summary(
          _from,
          _to,
          departmentId: _departmentId,
          userId: _userId,
        ),
        service.listAll(
          ReportFilter(
            from: _from,
            to: _to,
            departmentId: _departmentId,
            userId: _userId,
            urgency: _urgency,
            // (Overdue and Blocked pick open work, so not what's sent.)
            assignedByMe: _assignedByMe,
            reviews: const [
              ReviewState.submitted,
              ReviewState.approved,
              ReviewState.returned,
            ],
          ),
        ),
      ]);
      if (!mounted) return;
      final report = OperationsReport(
        title: title,
        periodLabel: period,
        filtersLabel: filters,
        generatedBy: meta.myName,
        generatedAt: DateTime.now(),
        summary: results[0] as ReportSummary,
        entries: results[1] as List<ActivityReport>,
        departments: meta.departments,
      );
      final Uint8List bytes;
      if (pdf) {
        bytes = await operationsReportToPdf(
          report,
          fonts: await PrintFonts.load(),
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

  /// People who haven't reported today, whom this person can remind now
  /// (not themselves, nor anyone already reminded today).
  List<ComplianceRow> _remindable(List<ComplianceRow> rows) => [
    for (final r in rows)
      if (r.missingToday && !r.remindedToday && r.id != meta.myId) r,
  ];

  /// Sends [people] a reminder to send today's report (a notification on
  /// their phone and computer).
  Future<void> _remind(List<ComplianceRow> people) async {
    if (people.isEmpty || _reminding.isNotEmpty) return;
    setState(() => _reminding.addAll([for (final p in people) p.id]));
    try {
      final n = await ref.read(dailyReportsProvider).remind([
        for (final p in people) p.id,
      ]);
      if (!mounted) return;
      _snack(
        context,
        n == 0
            ? 'Nobody to remind: they’ve reported, are off or were reminded '
                  'already.'
            : people.length == 1 && n == 1
            ? 'Reminded ${people.single.fullName}'
            : 'Reminded $n ${n == 1 ? 'person' : 'people'}',
      );
      _load();
    } catch (e) {
      if (mounted) _snack(context, describeReportError(e));
    } finally {
      if (mounted) setState(_reminding.clear);
    }
  }

  /// "Remind Grace" / "Remind 3 people".
  Widget _remindButton(List<ComplianceRow> people, {required Key key}) {
    final label = people.length == 1
        ? 'Remind ${people.single.fullName.split(' ').first}'
        : 'Remind ${people.length} people';
    return TextButton.icon(
      key: key,
      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
      onPressed: _reminding.isNotEmpty ? null : () => _remind(people),
      icon: const Icon(Icons.notifications_active_outlined, size: 16),
      label: Text(label),
    );
  }

  // ------------------------------------------------------------- build --

  /// Which department and person: the board and Reporting both follow
  /// them.
  List<Widget> _scopeFilters() {
    final people = [
      for (final p in meta.people)
        if (_departmentId == null || p.departmentId == _departmentId) p,
    ];
    return [
      if (meta.scope == ReportScope.all)
        _Dropdown<int?>(
          key: const ValueKey('report-department'),
          fill: widget.phone,
          value: _departmentId,
          items: {
            null: 'All departments',
            for (final d in meta.departments) d.id: d.name,
          },
          onChanged: _pickDepartment,
        ),
      if (meta.people.isNotEmpty)
        _Dropdown<int?>(
          key: const ValueKey('report-person'),
          fill: widget.phone,
          value: _userId,
          items: {null: 'Everyone', for (final p in people) p.id: p.fullName},
          onChanged: _pickPerson,
        ),
    ];
  }

  /// Phones: the sheet with the filters follows what's picked in it.
  final _filtered = ValueNotifier(0);

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _filtered.value++;
  }

  /// Phones: which list, its filters and the rest behind ⋯, in one line.
  Widget _phoneLine(BoardColumn list, List<ActivityReport> waiting) {
    final roomy = MediaQuery.textScalerOf(context).scale(14) <= 16;
    final approveAll = list == BoardColumn.review && waiting.length > 1
        ? () => _approveAll(waiting)
        : null;
    return _PhoneTeamChoice(
      meta: meta,
      toReview: widget.toReview,
      list: list,
      trailing: [
        if (approveAll != null && roomy)
          TextButton(
            key: const ValueKey('approve-all'),
            onPressed: _busy.isNotEmpty ? null : approveAll,
            child: const TrText('Approve all'),
          ),
        PhoneFilterButton(
          key: const ValueKey('team-filters'),
          active: _f.count,
          onPressed: _openFilters,
        ),
        PhoneMoreMenu(
          key: const ValueKey('team-more'),
          items: [
            if (approveAll != null && !roomy)
              (
                key: const ValueKey('approve-all'),
                icon: Icons.done_all,
                label: 'Approve all',
                onTap: approveAll,
              ),
            ...widget.phoneTools,
            if (_columns != null &&
                _chosen == null &&
                ref.watch(mayDoProvider(ActionRight.bulkTasks)))
              (
                key: const ValueKey('team-select-mode'),
                icon: Icons.checklist_rtl,
                label: 'Select several',
                onTap: () => setState(() => _chosen = {}),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _openFilters() => showPhoneFilters(
    context,
    changes: _filtered,
    onClear: () => _f.any ? _clearFilters : null,
    done: () {
      if (_columns == null || _loading) return 'Show tasks';
      final list = _phoneList;
      final n = _columns![list]?.length ?? 0;
      return 'Show $n task${n == 1 ? '' : 's'}';
    },
    build: (_) => [
      if (meta.scope == ReportScope.all)
        PhoneFilterRow<int?>(
          key: const ValueKey('report-department'),
          label: 'Department',
          value: _departmentId,
          items: {
            null: 'All departments',
            for (final d in meta.departments) d.id: d.name,
          },
          onChanged: _pickDepartment,
        ),
      if (meta.people.isNotEmpty)
        PhoneFilterRow<int?>(
          key: const ValueKey('report-person'),
          label: 'Person',
          value: _userId,
          items: {
            null: 'Everyone',
            for (final p in meta.people)
              if (_departmentId == null || p.departmentId == _departmentId)
                p.id: p.fullName,
          },
          onChanged: _pickPerson,
        ),
      PhoneFilterRow<TaskUrgency?>(
        key: const ValueKey('team-urgency'),
        label: 'Urgency',
        value: _urgency,
        items: {
          null: 'Any urgency',
          for (final u in TaskUrgency.values) u: u.label,
        },
        keyFor: (u) => ValueKey('team-urgency-${u?.code ?? 'any'}'),
        onChanged: (u) {
          setState(() => _urgency = u);
          _loadBoard();
        },
      ),
      PhoneFilterSwitch(
        key: const ValueKey('filter-overdue'),
        label: 'Overdue only',
        value: _overdue,
        onChanged: (on) {
          setState(() => _overdue = on);
          _loadBoard();
        },
      ),
      PhoneFilterSwitch(
        key: const ValueKey('filter-blocked'),
        label: 'Blocked only',
        value: _blocked,
        onChanged: (on) {
          setState(() => _blocked = on);
          _loadBoard();
        },
      ),
      if (meta.canAssign)
        PhoneFilterSwitch(
          key: const ValueKey('filter-assigned-by-me'),
          label: 'Assigned by me',
          value: _assignedByMe,
          onChanged: (on) {
            setState(() => _assignedByMe = on);
            _loadBoard();
          },
        ),
    ],
  );

  /// Phones: the open list. What waits for this person first, else what's
  /// still to do.
  BoardColumn get _phoneList =>
      ref.read(_phoneListProvider) ??
      ((_columns?[BoardColumn.review] ?? const []).isEmpty
          ? BoardColumn.toDo
          : BoardColumn.review);

  Widget _toolbar(Clarity c) {
    final filters = <Widget>[
      ..._scopeFilters(),
      // Picked by index: a menu item whose value is null counts as no
      // choice at all, so "Any urgency" (-1) wouldn't apply.
      PopupMenuButton<int>(
        key: const ValueKey('team-urgency'),
        tooltip: 'Urgency',
        onSelected: (i) {
          final u = i < 0 ? null : TaskUrgency.values[i];
          if (u == _urgency) return;
          setState(() => _urgency = u);
          _loadBoard();
        },
        itemBuilder: (_) => [
          const PopupMenuItem(
            key: ValueKey('team-urgency-any'),
            height: Dt.menuRow,
            value: -1,
            child: TrText('Any urgency'),
          ),
          for (final (i, u) in TaskUrgency.values.indexed)
            PopupMenuItem(
              key: ValueKey('team-urgency-${u.code}'),
              height: Dt.menuRow,
              value: i,
              child: _urgencyChoice(u),
            ),
        ],
        // A pill like the filters beside it (filled when one is picked).
        child: IgnorePointer(
          child: Chip(
            backgroundColor: _urgency == null ? null : c.selectedBg,
            label: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_urgency == null ? 'Any urgency' : _urgency!.label),
                const SizedBox(width: 2),
                Icon(Icons.arrow_drop_down, size: 18, color: c.textMuted),
              ],
            ),
          ),
        ),
      ),
      FilterChip(
        key: const ValueKey('filter-overdue'),
        label: const TrText('Overdue'),
        selected: _overdue,
        onSelected: (on) {
          setState(() => _overdue = on);
          _loadBoard();
        },
      ),
      FilterChip(
        key: const ValueKey('filter-blocked'),
        label: const TrText('Blocked'),
        selected: _blocked,
        onSelected: (on) {
          setState(() => _blocked = on);
          _loadBoard();
        },
      ),
      if (meta.canAssign)
        FilterChip(
          key: const ValueKey('filter-assigned-by-me'),
          label: const TrText('Assigned by me'),
          selected: _assignedByMe,
          onSelected: (on) {
            setState(() => _assignedByMe = on);
            _loadBoard();
          },
        ),
      if (_f.any)
        TextButton(
          key: const ValueKey('filters-clear'),
          onPressed: _clearFilters,
          child: const TrText('Clear filters'),
        ),
      if (_loading) const LogoLoading(),
    ];
    // The same button as on My week's board.
    final select =
        _columns != null &&
            _chosen == null &&
            ref.watch(mayDoProvider(ActionRight.bulkTasks))
        ? Tooltip(
            message: 'Choose several tasks',
            child: OutlinedButton.icon(
              key: const ValueKey('team-select-mode'),
              onPressed: () => setState(() => _chosen = {}),
              icon: const Icon(Icons.checklist_rtl, size: 18),
              label: const TrText('Select'),
            ),
          )
        : null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: filters,
          ),
        ),
        if (select != null) ...[const SizedBox(width: 12), select],
      ],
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
    final columns = _columns;
    final waitingForMe = [
      for (final t in columns?[BoardColumn.review] ?? const <ActivityReport>[])
        if (_canReview(t) && !t.pending) t,
    ];

    if (widget.reporting) {
      return Column(
        key: const ValueKey('team-reporting-page'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WeekSummaryPanel(meta: meta, onOpenTask: _openById),
          const SizedBox(height: 20),
          _reporting(theme, c, muted),
        ],
      );
    }
    ref.watch(_phoneListProvider);
    final phoneList = widget.phone ? _phoneList : null;
    return Column(
      key: const ValueKey('team-board-page'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KeyedSubtree(
          key: _top,
          child: phoneList == null
              ? _toolbar(c)
              : _phoneLine(phoneList, waitingForMe),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          if (columns == null)
            LoadFailed(
              describeReportError(_error!),
              key: const ValueKey('team-board-error'),
              onRetry: _loadBoard,
            )
          else
            Text(describeReportError(_error!), style: muted),
        ],
        const SizedBox(height: 12),
        if (columns != null)
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            child: _chosen == null
                ? const SizedBox.shrink()
                : BulkBar(
                    count: _chosen!.length,
                    busy: _bulkBusy,
                    actions: _bulkActions(),
                    onAll: () => setState(
                      () => _chosen = {
                        for (final col in columns.values)
                          for (final t in col)
                            if (t.isSaved && !t.pending) t.id!,
                      },
                    ),
                    onDone: () => setState(() => _chosen = null),
                  ),
          ),
        const SizedBox(height: 8),
        if (columns == null)
          _error == null
              ? const Skeleton(cards: 2, lines: 3)
              : const SizedBox.shrink()
        else
          TaskBoard(
            key: const ValueKey('team-board'),
            order: phoneList == null ? TaskBoard.teamBoard : [phoneList],
            team: true,
            columns: columns,
            meta: meta,
            selected: _chosen,
            onSelect: _toggle,
            busy: _busy,
            onOpen: (t) => _openTask(context, ref, meta, t),
            onMove: _move,
            canMove: (t, to) =>
                canMoveOnTeamBoard(t, to, reviewable: _canReview(t)),
            canReview: _canReview,
            onApprove: _approve,
            onReturn: _return,
            onPin: (t, on) => _pinTask(context, ref, t, on),
            onDuplicate: (t) => _duplicateTask(context, ref, meta, t),
            canDelete: (t) => canDeleteTask(
              meta,
              t,
              admin: ref.read(isAdminProvider),
              blocked: ref.read(blockedActionsProvider),
            ),
            onDelete: (t) => _deleteTask(context, ref, t),
            headerActions: {
              if (phoneList == null && waitingForMe.length > 1)
                BoardColumn.review: TextButton(
                  key: const ValueKey('approve-all'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _busy.isNotEmpty
                      ? null
                      : () => _approveAll(waitingForMe),
                  child: const TrText('Approve all'),
                ),
            },
          ),
      ],
    );
  }

  /// Who has reported, the figures and department totals for a period,
  /// and the exports.
  Widget _reporting(ThemeData theme, Clarity c, TextStyle? muted) {
    final summary = _summary;
    final periodPills = SegmentedButton<_Period>(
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
    );
    final export = MenuAnchor(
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
            : () => controller.isOpen ? controller.close() : controller.open(),
        icon: _exporting
            ? const LogoLoading(size: 14)
            : const Icon(Icons.download, size: 16),
        label: const TrText('Export'),
      ),
    );
    final scope = _scopeFilters();
    final controls = widget.phone
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              periodPills,
              if (scope.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: scope),
              ],
              const SizedBox(height: 10),
              Align(alignment: Alignment.centerLeft, child: export),
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [periodPills, ...scope],
                ),
              ),
              const SizedBox(width: 12),
              export,
            ],
          );
    final head = <Widget>[controls];
    if (summary == null) {
      return Column(
        key: const ValueKey('team-reporting'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...head,
          const SizedBox(height: 16),
          if (_summaryError case final e?)
            LoadFailed(
              describeReportError(e),
              key: const ValueKey('reporting-error'),
              onRetry: _loadSummary,
            )
          else
            const Skeleton(lines: 5),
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
        if (r.missingToday) r,
    ];
    final off = [
      for (final r in s.compliance)
        if (!r.submittedToday && r.offToday) r,
    ];
    final todayOnly = _from == _to && _to == meta.today;
    // Today: who hasn't sent anything comes first, those off last.
    final compliance = todayOnly
        ? [...notYet, ...reported, ...off]
        : s.compliance;
    final remindable = todayOnly
        ? _remindable(s.compliance)
        : const <ComplianceRow>[];

    return Column(
      key: const ValueKey('team-reporting'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...head,
        // Those of before still show, so it's said they may be old.
        if (_summaryError case final e?) ...[
          const SizedBox(height: 8),
          Text(describeReportError(e), style: muted),
        ],
        // Chosen dates: which ones (the other periods say it on the chip).
        if (_period == _Period.custom) ...[
          const SizedBox(height: 8),
          Text(_periodLabel, style: muted),
        ],
        const SizedBox(height: 16),
        SummaryRow(
          tiles: [
            SummaryTile(s.submitted, 'Sent', key: const ValueKey('stat-total')),
            SummaryTile(
              s.reviewed(ReviewState.approved),
              'Approved',
              color: c.positiveFg,
            ),
            SummaryTile(s.open, 'Open'),
            SummaryTile(
              s.count(ReportStatus.blocked),
              'Blocked',
              color: negativeTag(theme).fg,
            ),
            SummaryTile(
              s.overdue.length,
              'Overdue',
              key: const ValueKey('stat-overdue'),
              color: negativeTag(theme).fg,
            ),
          ],
        ),
        const SizedBox(height: 24),
        // Who has reported and the department totals: side by side when
        // there's room.
        _sideBySide(
          [
            ReportHeading(
              'Who has reported',
              // As tall as the heading beside it, with or without it.
              trailing: SizedBox(
                height: 48,
                child: remindable.length > 1
                    ? Center(
                        widthFactor: 1,
                        child: _remindButton(
                          remindable,
                          key: const ValueKey('remind-all'),
                        ),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            ReportList(
              key: const ValueKey('who-reported'),
              empty: const ListEmpty(
                'Nobody is in a department yet. An admin puts people in them in '
                'Settings › People › Departments.',
              ),
              children: [
                for (final r in compliance)
                  ReportRow(
                    tapKey: ValueKey('person-${r.id}'),
                    title: r.fullName,
                    meta: [r.departmentName, if (r.open > 0) '${r.open} open'],
                    actions: [
                      if (todayOnly && r.submittedToday)
                        StatusTag('Reported (${r.entries})', c.green)
                      else if (todayOnly && r.offToday)
                        StatusTag('Off today', c.neutral)
                      else if (todayOnly) ...[
                        if (r.id != meta.myId)
                          r.remindedToday
                              ? TrText(
                                  'Reminded',
                                  key: ValueKey('reminded-${r.id}'),
                                  style: muted,
                                )
                              : _remindButton([
                                  r,
                                ], key: ValueKey('remind-${r.id}')),
                        StatusTag('Not yet', c.neutral),
                      ] else
                        StatusTag(
                          '${r.daysSubmitted} of ${s.workingDays} days',
                          r.daysSubmitted >= s.workingDays && s.workingDays > 0
                              ? c.green
                              : c.neutral,
                        ),
                      if (meta.person(r.id) != null)
                        IconButton(
                          key: ValueKey('weekly-pdf-${r.id}'),
                          tooltip: 'This week’s report for ${r.fullName} (PDF)',
                          visualDensity: VisualDensity.compact,
                          onPressed: _exporting
                              ? null
                              : () => _weeklyFor(meta.person(r.id)!),
                          icon: const Icon(
                            Icons.picture_as_pdf_outlined,
                            size: 18,
                          ),
                        ),
                    ],
                    // Their work on the board above.
                    onTap: () => _showOnBoard(person: r.id),
                  ),
              ],
            ),
          ],
          [
            // As tall as the heading beside it (with its button).
            const ReportHeading(
              'Department totals',
              trailing: SizedBox(height: 48),
            ),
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
                        ? () => _showOnBoard(department: d.id)
                        : null,
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  /// Two lists side by side when there's room (900px), else one under the
  /// other.
  Widget _sideBySide(List<Widget> left, List<Widget> right) => LayoutBuilder(
    builder: (context, box) {
      Widget col(List<Widget> children) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
      if (box.maxWidth < 900) {
        return col([...left, const SizedBox(height: 24), ...right]);
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: col(left)),
          const SizedBox(width: 20),
          Expanded(child: col(right)),
        ],
      );
    },
  );
}

/// Asks what should change before work goes back: the comment is
/// required, so they know what to fix.
class _ReturnDialog extends StatefulWidget {
  const _ReturnDialog({required this.task, this.people = const []});
  final ActivityReport task;

  /// Who can be @mentioned in the comment.
  final List<MentionPerson> people;

  @override
  State<_ReturnDialog> createState() => _ReturnDialogState();
}

class _ReturnDialogState extends State<_ReturnDialog> {
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _send() {
    final note = _note.text.trim();
    if (note.isEmpty) {
      setState(() => _error = 'Add a comment so they know what to fix.');
      return;
    }
    Navigator.pop(context, note);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = widget.task;
    return AppDialog(
      title: const TrText('Return with comment'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${t.userName.isEmpty ? 'Their' : '${t.userName}’s'} task: '
              '“${t.description}”',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            MentionAutocomplete(
              controller: _note,
              people: widget.people,
              keyPrefix: 'review-mention',
              child: TextField(
                key: const ValueKey('review-comment'),
                controller: _note,
                autofocus: true,
                minLines: 2,
                maxLines: 4,
                maxLength: 1000,
                textCapitalization: TextCapitalization.sentences,
                spellCheckConfiguration: AppSpellCheck.configuration,
                contextMenuBuilder: spellCheckMenu,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                decoration: InputDecoration(
                  counterText: '',
                  hintText: widget.people.isEmpty
                      ? 'What should change? (required)'
                      : 'What should change? Type @ to tell someone.',
                  errorText: _error,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('review-confirm'),
          onPressed: _send,
          child: const TrText('Return'),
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
    child: AppSelect<T>(
      key: ValueKey(value),
      value: items.containsKey(value) ? value : items.keys.first,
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
