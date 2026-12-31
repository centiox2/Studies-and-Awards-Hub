import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../recent_changes/recent_changes_dialog.dart' show showRecentChanges;

import 'dart:async';

import '../../design/app_theme.dart';
import '../../services/app_links.dart';
import '../../services/daily_reports_service.dart';
import '../../services/inbox_service.dart';
import '../../services/todo_service.dart';
import '../open_link.dart';
import '../todo/todo_editor.dart' show showTodoEditor;
import '../../services/students_service.dart';
import '../daily_reports/task_detail.dart' show showReportDetails;
import '../students/students_screen.dart' show showStudentDetails;
import '../../state/app_state.dart';
import '../../state/menu_pages.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/week_label.dart';
import '../history/history_screen.dart' show weekMatchesQuery;
import '../todo/quick_todo.dart' show showQuickTodo;
import '../weekly_tracker/new_week_dialog.dart';
import 'shortcuts_dialog.dart' show showShortcutsDialog;

import 'package:intl/intl.dart';

import '../../repositories/revenue_repository.dart' show formatMoney;
import '../../services/search_text.dart';
import '../../services/grid_search.dart';
import '../../services/grid_tables.dart';
import '../applications/applications_screen.dart' show showApplicationDetails;
import '../tables/grid_find.dart' show showGridFind;
import '../menu_stars.dart';
import '../reports/reports_screen.dart' show showStaffProfile;

/// Opens the Ctrl+K quick search: find a client (and open their card), a
/// student, a Daily reports task, a staff member's record, a week, a
/// payment or a page.
Future<void> showQuickSearch(BuildContext context) => showAppDialog<void>(
  page: true,
  context: context,
  barrierColor: context.clarity.scrim,
  builder: (_) => const _QuickSearchDialog(),
);

class _Result {
  const _Result({
    required this.group,
    required this.icon,
    required this.title,
    required this.run,
    this.subtitle,
    this.shortcut,
  });

  final String group;
  final IconData icon;
  final String title;
  final String? subtitle;

  /// Its key, shown at the end of the row ("N", "Ctrl K").
  final String? shortcut;

  /// Runs after the dialog has closed, with the shell's context.
  final void Function(BuildContext context, WidgetRef ref) run;
}

class _QuickSearchDialog extends ConsumerStatefulWidget {
  const _QuickSearchDialog();

  @override
  ConsumerState<_QuickSearchDialog> createState() => _QuickSearchDialogState();
}

class _QuickSearchDialogState extends ConsumerState<_QuickSearchDialog> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final _rowKeys = <int, GlobalKey>{};
  int _highlight = 0;

  /// Daily reports tasks found online for [_tasksFor] (asked a moment
  /// after typing stops).
  List<ActivityReport> _tasks = const [];
  String _tasksFor = '';
  Timer? _taskTimer;

  /// Records found in the tables for [_recordsFor], the same way.
  List<GridFoundTable> _records = const [];
  String _recordsFor = '';
  Timer? _recordTimer;

  void _findRecords(String raw) {
    _recordTimer?.cancel();
    final q = raw.trim();
    if (q.length < gridSearchLetters ||
        q.startsWith('>') ||
        !ref.read(availableAppTabsProvider).contains(AppTab.tables)) {
      return;
    }
    _recordTimer = Timer(const Duration(milliseconds: 350), () async {
      try {
        final found = await ref.read(gridServiceProvider).search(q, limit: 3);
        if (!mounted || _controller.text.trim() != q) return;
        setState(() {
          _records = found;
          _recordsFor = q;
        });
      } catch (_) {
        // Offline: records are left out of the results.
      }
    });
  }

  /// Messages of the Inbox found for [_messagesFor], the same way.
  List<InboxFound> _messages = const [];
  String _messagesFor = '';
  Timer? _messageTimer;

  void _findMessages(String raw) {
    _messageTimer?.cancel();
    final q = raw.trim();
    if (q.length < 3 ||
        q.startsWith('>') ||
        !ref.read(availableAppTabsProvider).contains(AppTab.inbox)) {
      return;
    }
    _messageTimer = Timer(const Duration(milliseconds: 350), () async {
      try {
        final found = await ref.read(inboxServiceProvider).search(q);
        if (!mounted || _controller.text.trim() != q) return;
        setState(() {
          _messages = found;
          _messagesFor = q;
        });
      } catch (_) {
        // Offline: messages are left out of the results.
      }
    });
  }

  @override
  void initState() {
    super.initState();
    // Students are found in the list read for the Student tracker; read
    // it now if this person may see it and it isn't here yet.
    if (ref.read(studentsCacheProvider) == null &&
        ref.read(availableAppTabsProvider).contains(AppTab.students)) {
      ref
          .read(studentsProvider)
          .read()
          .then((data) {
            if (mounted) ref.read(studentsCacheProvider.notifier).put(data);
          })
          .catchError((_) {});
    }
  }

  void _findTasks(String raw) {
    _taskTimer?.cancel();
    final q = raw.trim();
    if (q.length < 3 ||
        !ref.read(availableAppTabsProvider).contains(AppTab.dailyReports)) {
      if (_tasks.isNotEmpty) setState(() => _tasks = const []);
      return;
    }
    _taskTimer = Timer(const Duration(milliseconds: 350), () async {
      try {
        final found = await ref
            .read(dailyReportsProvider)
            .list(ReportFilter(search: q, limit: 5));
        if (!mounted || _controller.text.trim() != q) return;
        setState(() {
          _tasks = found;
          _tasksFor = q;
        });
      } catch (_) {
        // Offline: tasks are left out of the results.
      }
    });
  }

  @override
  void dispose() {
    _taskTimer?.cancel();
    _recordTimer?.cancel();
    _messageTimer?.cancel();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<_Result> _results(String rawQuery) {
    // "> …": commands only.
    final commandsOnly = rawQuery.trimLeft().startsWith('>');
    if (commandsOnly) {
      return _commands(rawQuery.trimLeft().substring(1).trim().toLowerCase());
    }
    final query = rawQuery.trim().toLowerCase();
    final search = TextSearch(rawQuery);
    final results = <_Result>[];
    // A whole S&A Hub link (a task's, a student's…): open it, first.
    final link = AppLink.parse(rawQuery);
    if (link != null) {
      results.add(
        _Result(
          group: 'Link',
          icon: switch (link.kind) {
            LinkKind.task => Icons.task_alt,
            LinkKind.student => Icons.person_search_outlined,
            LinkKind.client => Icons.school_outlined,
            LinkKind.staff => Icons.person_outline,
            LinkKind.table => Icons.table_chart_outlined,
            LinkKind.chat => Icons.forum_outlined,
            _ => Icons.link_rounded,
          },
          title: switch (link.kind) {
            LinkKind.task => 'Open task #${link.id}',
            LinkKind.student => 'Open this student',
            LinkKind.client => 'Open ${link.id}',
            LinkKind.staff => 'Open this staff record',
            LinkKind.table =>
              link.id.contains('/') ? 'Open this record' : 'Open this table',
            LinkKind.chat => 'Open this chat',
            LinkKind.payment => 'Open this payment',
            LinkKind.page => 'Go to ${link.tab?.label ?? 'the page'}',
            LinkKind.newTask => 'New task',
            LinkKind.newTodo => 'New to-do',
            LinkKind.newScan => 'Scan papers',
            LinkKind.notification => 'Open this notification',
          },
          subtitle: link.url,
          run: (context, ref) => openAppLink(context, ref, link),
        ),
      );
    }
    // With nothing typed: what's starred, what you opened
    // lately, then the commands.
    if (query.isEmpty) {
      for (final star in ref.watch(menuStarsProvider)) {
        results.add(
          _Result(
            group: 'Starred',
            icon: star.icon,
            title: star.label,
            run: (_, ref) => star.open(ref),
          ),
        );
      }
      for (final r in ref.watch(recentlyViewedProvider).take(6)) {
        results.add(
          _Result(
            group: 'Recently viewed',
            icon: switch (r.link.kind) {
              LinkKind.task => Icons.task_alt,
              LinkKind.student => Icons.person_search_outlined,
              LinkKind.client => Icons.school_outlined,
              LinkKind.staff => Icons.person_outline,
              LinkKind.table => Icons.table_chart_outlined,
              _ => Icons.history,
            },
            title: r.title,
            subtitle: [
              if (r.subtitle.isNotEmpty) r.subtitle,
              viewedAgo(r.at, DateTime.now()),
            ].join(' · '),
            run: (context, ref) => openAppLink(context, ref, r.link),
          ),
        );
      }
      results.addAll(_commands(''));
    }

    final role = ref.watch(sessionProvider);
    final user = ref.watch(currentUserProvider);
    final accounts = ref.watch(accountsEnabledProvider);
    final allowed = ref.watch(availableAppTabsProvider);
    bool may(AppTab tab) =>
        (!accounts || user != null) && allowed.contains(tab);

    // Clients first: the most common thing to look for.
    if (!search.isEmpty && may(AppTab.applications)) {
      final apps =
          ref
              .read(applicationRepositoryProvider)
              .all()
              .where(
                (a) => search.matchesAny([
                  a.student,
                  a.rto,
                  a.country,
                  a.assignee,
                  a.status,
                ]),
              )
              .toList()
            // Names that start with the search first, then the rest.
            ..sort((x, y) {
              final w = search.words.first;
              final xs = searchKey(x.student).startsWith(w) ? 0 : 1;
              final ys = searchKey(y.student).startsWith(w) ? 0 : 1;
              return xs != ys ? xs - ys : x.student.compareTo(y.student);
            });
      for (final a in apps.take(8)) {
        results.add(
          _Result(
            group: 'Clients',
            icon: Icons.school_outlined,
            title: a.student,
            subtitle: [
              if (a.status.isNotEmpty) a.status,
              if (a.rto.isNotEmpty) a.rto,
              if (a.assignee.isNotEmpty) a.assignee,
            ].join(' · '),
            run: (context, ref) => showApplicationDetails(context, ref, a),
          ),
        );
      }
    }

    if (!search.isEmpty && may(AppTab.students)) {
      final data = ref.watch(studentsCacheProvider);
      if (data != null) {
        final found =
            data.students.where((s) => search.matchesAny([s.name])).toList()
              ..sort((x, y) => x.name.compareTo(y.name));
        for (final s in found.take(6)) {
          results.add(
            _Result(
              group: 'Students',
              icon: Icons.person_search_outlined,
              title: s.name,
              subtitle: s.status.isEmpty ? 'Students' : s.status,
              run: (context, _) => showStudentDetails(context, s, data),
            ),
          );
        }
      }
    }

    if (!search.isEmpty && may(AppTab.tables)) {
      final found = [
        for (final t
            in ref.watch(gridTablesProvider).value ?? const <GridTable>[])
          if (!t.archived && search.matchesAny([t.name])) t,
      ];
      for (final t in found.take(5)) {
        results.add(
          _Result(
            group: 'Tables',
            icon: Icons.table_chart_outlined,
            title: t.name,
            subtitle: t.group.isEmpty ? null : t.group,
            run: (_, ref) {
              ref.read(tableRequestProvider.notifier).set(t.id);
              ref.read(appActionsProvider).selectTab(AppTab.tables);
            },
          ),
        );
      }
    }

    final typed = rawQuery.trim();
    if (_records.isNotEmpty && typed == _recordsFor && may(AppTab.tables)) {
      const most = 6;
      // The best of each table, before more of any one.
      final found = [
        for (var i = 0; i < most; i++)
          for (final t in _records)
            if (i < t.records.length) (t, t.records[i]),
      ];
      for (final (t, r) in found.take(most)) {
        final hit = r.hits.where((h) => h.text != r.name).firstOrNull;
        results.add(
          _Result(
            group: 'Table records',
            icon: Icons.table_rows_outlined,
            title: r.name,
            subtitle: [
              t.name,
              if (hit != null) '${hit.name}: ${hit.text}',
            ].join(' · '),
            run: (_, ref) => openGridRecordAt(ref, t.id, r.rec),
          ),
        );
      }
      final all = _records.fold<int>(0, (n, t) => n + t.total);
      if (all > most) {
        results.add(
          _Result(
            group: 'Table records',
            icon: Icons.manage_search,
            title: 'See all $all in every table',
            run: (context, _) => showGridFind(context, query: typed),
          ),
        );
      }
    }

    if (_tasksFor.isNotEmpty &&
        rawQuery.trim() == _tasksFor &&
        may(AppTab.dailyReports)) {
      for (final t in _tasks) {
        results.add(
          _Result(
            group: 'Tasks',
            icon: Icons.task_alt,
            title: t.description,
            subtitle: [
              if (t.userName.isNotEmpty) t.userName,
              '#${t.id}',
            ].join(' · '),
            run: (context, ref) async {
              final meta = ref.read(reportStartProvider)?.meta;
              final id = t.id;
              if (meta == null && id != null) {
                // Reads what it needs first, and says so when it can't.
                await openAppLink(context, ref, AppLink.task(id));
                return;
              }
              if (meta == null) return;
              await showReportDetails(context, meta: meta, report: t);
            },
          ),
        );
      }
    }

    if (_messages.isNotEmpty &&
        rawQuery.trim() == _messagesFor &&
        may(AppTab.inbox)) {
      final me = user?.id;
      for (final m in _messages.take(5)) {
        results.add(
          _Result(
            group: 'Messages',
            icon: Icons.chat_bubble_outline,
            title: m.words.replaceAll(RegExp(r'\s+'), ' ').trim(),
            subtitle: [
              if (m.userId == me) 'You' else m.userName,
              viewedAgo(m.at, DateTime.now()),
            ].join(' · '),
            run: (_, ref) {
              ref
                  .read(chatRequestProvider.notifier)
                  .open(ChatRequest(m.chat, message: m.id));
              ref.read(appActionsProvider).selectTab(AppTab.inbox);
            },
          ),
        );
      }
    }

    if (!search.isEmpty && may(AppTab.todo)) {
      final todos =
          ref
              .read(todoListProvider)
              .where((t) => !t.deleted && search.matchesAny([t.title, t.notes]))
              .toList()
            // Still to do first.
            ..sort((x, y) => (x.done ? 1 : 0) - (y.done ? 1 : 0));
      for (final t in todos.take(5)) {
        results.add(
          _Result(
            group: 'To-dos',
            icon: t.done ? Icons.check_circle_outline : Icons.circle_outlined,
            title: t.title,
            subtitle: t.done
                ? 'Done'
                : t.team
                ? 'Team list'
                : 'Your list',
            run: (context, ref) => showTodoEditor(context, ref, t),
          ),
        );
      }
    }

    if (!search.isEmpty && may(AppTab.staff)) {
      final staff = ref
          .read(staffListProvider)
          .where((s) => search.matches(s.name))
          .take(6);
      for (final s in staff) {
        results.add(
          _Result(
            group: 'Staff',
            icon: Icons.person_outline,
            title: s.name,
            subtitle: s.active ? 'Their record' : 'Inactive · their record',
            run: (context, _) => showStaffProfile(context, s.id),
          ),
        );
      }
    }

    if (query.isNotEmpty) results.addAll(_commands(query));
    if (!accounts || user != null) results.addAll(_pages(search));

    if ((role?.canEdit ?? false) &&
        may(AppTab.week) &&
        (query.isEmpty || 'new week'.contains(query))) {
      results.add(
        _Result(
          group: 'Actions',
          icon: Icons.add,
          title: 'New week…',
          subtitle: 'Create or open a Monday–Friday week',
          run: (context, ref) async {
            // This dialog's ref is gone once the week dialog returns; read
            // through the (still open) shell instead.
            final container = ProviderScope.containerOf(context, listen: false);
            final id = await showNewWeekDialog(context, ref);
            if (id != null) {
              container.read(appActionsProvider).selectTab(AppTab.week);
            }
          },
        ),
      );
    }

    final openWeekIn = may(AppTab.week)
        ? AppTab.week
        : may(AppTab.history)
        ? AppTab.history
        : null;
    if (openWeekIn != null) {
      final weeks = ref
          .read(historyProvider)
          .where((w) => weekMatchesQuery(w, query))
          .take(query.isEmpty ? 4 : 6);
      for (final w in weeks) {
        results.add(
          _Result(
            group: query.isEmpty ? 'Recent weeks' : 'Weeks',
            icon: Icons.calendar_month_outlined,
            title: weekRangeLabel(w.week.startDate, w.week.endDate),
            subtitle:
                '${w.totals.total} clients · open in '
                '${openWeekIn == AppTab.week ? 'the tracker' : 'Past weeks'}',
            run: (_, ref) => ref
                .read(appActionsProvider)
                .selectTab(openWeekIn, weekId: w.week.id),
          ),
        );
      }
    }

    if (!search.isEmpty && may(AppTab.revenue) && query.length >= 2) {
      final currency = ref.read(currencyProvider);
      for (final e
          in ref.read(revenueRepositoryProvider).search(rawQuery, limit: 5)) {
        results.add(
          _Result(
            group: 'Payments',
            icon: Icons.payments_outlined,
            title:
                '${formatMoney(e.amountCents, currency)} · '
                '${DateFormat('d MMM y').format(e.date)}',
            subtitle: e.note.isEmpty ? e.purpose : e.note,
            run: (_, ref) {
              ref.read(revenueDateProvider.notifier).set(e.date);
              ref.read(appActionsProvider).selectTab(AppTab.revenue);
            },
          ),
        );
      }
    }
    return results;
  }

  /// The menu's pages, then the tabs on them, by name. What a page was
  /// called before still finds it, and says what it's called now.
  List<_Result> _pages(TextSearch search) {
    final menu = ref.watch(menuEntriesProvider);
    if (search.isEmpty) {
      return [
        for (final e in menu)
          _Result(
            group: 'Pages',
            icon: e.icon,
            title: e.label,
            run: (_, ref) => openMenuEntry(ref, e),
          ),
      ];
    }
    final tabs = [
      for (final e in menu)
        // (With a single tab, the page is that tab.)
        if (ref.watch(sectionTabsProvider(e.lead)) case final tabs
            when tabs.length > 1)
          for (final t in tabs)
            // (My week and Team are among the commands.)
            if (t != SectionTab.mine && t != SectionTab.team) (e, t),
    ];
    _Result page(MenuEntry e, {String? was}) => _Result(
      group: 'Pages',
      icon: e.icon,
      title: e.label,
      subtitle: was == null ? null : 'Was called $was',
      run: (_, ref) => openMenuEntry(ref, e),
    );
    _Result tab(MenuEntry e, SectionTab t, {String? was}) => _Result(
      group: 'Pages',
      icon: t.view == AppTab.reports ? Icons.insights_outlined : t.view.icon,
      title: t.label,
      subtitle: 'In ${e.label}${was == null ? '' : ' · was called $was'}',
      run: (_, ref) => openSectionTab(ref, t),
    );
    // Its name first, then what it was called.
    return [
      for (final e in menu)
        if (search.matches(e.label)) page(e),
      for (final (e, t) in tabs)
        if (search.matches(t.label)) tab(e, t),
      if (menu.any((e) => e.has(AppTab.staff)) && search.matches('Staff'))
        _Result(
          group: 'Pages',
          icon: AppTab.staff.icon,
          title: 'Staff',
          subtitle: 'In Settings',
          run: (_, ref) => ref.read(appActionsProvider).selectTab(AppTab.staff),
        ),
      for (final e in menu)
        if (_oldNames[e.lead] case final was?)
          if (!search.matches(e.label) && search.matches(was))
            page(e, was: was),
      for (final (e, t) in tabs)
        if (t == SectionTab.pastWeeks && !search.matches(t.label))
          if (_oldNames[t.view] case final was? when search.matches(was))
            tab(e, t, was: was),
    ];
  }

  /// What views were called before the menu was put together (3.34).
  static const _oldNames = {
    AppTab.dailyReports: 'Tasks and reports',
    AppTab.week: 'Weekly tracker',
    AppTab.students: 'Student tracker',
    AppTab.history: 'History',
  };

  void _choose(_Result result) {
    // Run against the shell's context: this dialog's context is gone once
    // it pops, and follow-up dialogs (New week) need a live one.
    final shell = ref.read(shellContextProvider);
    Navigator.of(context).pop();
    if (shell != null && shell.mounted) result.run(shell, ref);
  }

  /// What can be done from here, by name: those matching [query] (all of
  /// them when it's empty).
  List<_Result> _commands(String query) {
    final user = ref.watch(currentUserProvider);
    final accounts = ref.watch(accountsEnabledProvider);
    final allowed = ref.watch(availableAppTabsProvider);
    bool may(AppTab tab) =>
        (!accounts || user != null) && allowed.contains(tab);
    final meta = ref.read(reportStartProvider)?.meta;
    final dark = Theme.of(context).brightness == Brightness.dark;
    void toReports(WidgetRef ref, ReportFocus f) {
      ref.read(appActionsProvider).selectTab(AppTab.dailyReports);
      ref.read(reportFocusProvider.notifier).request(f);
    }

    final all = <(_Result, String)>[
      if (may(AppTab.dailyReports)) ...[
        (
          _Result(
            group: 'Commands',
            icon: Icons.add_task,
            title: 'New task',
            subtitle: 'Add a task to your board',
            shortcut: 'N',
            run: (_, ref) => toReports(ref, ReportFocus.quickLine),
          ),
          'new task add create daily report',
        ),
        if (meta?.canAssign ?? false)
          (
            _Result(
              group: 'Commands',
              icon: Icons.person_add_alt,
              title: 'Assign a task…',
              subtitle: 'Give a task to someone',
              run: (_, ref) => toReports(ref, ReportFocus.assign),
            ),
            'assign give task someone delegate',
          ),
        (
          _Result(
            group: 'Commands',
            icon: Icons.view_kanban_outlined,
            title: 'My week',
            run: (_, ref) => toReports(ref, ReportFocus.mine),
          ),
          'my week board tasks daily reports',
        ),
        if ((meta?.seesOthers ?? false) || (meta?.reviews ?? false))
          (
            _Result(
              group: 'Commands',
              icon: Icons.groups_outlined,
              title: 'Team',
              subtitle:
                  'Who has reported, your team’s work, and what waits '
                  'for your review',
              run: (_, ref) => toReports(ref, ReportFocus.team),
            ),
            'team board people review approve',
          ),
        if (meta?.seesOthers ?? false)
          (
            _Result(
              group: 'Commands',
              icon: Icons.insights_outlined,
              title: 'Week summary',
              subtitle: 'Given, sent, approved, returned and late, per person',
              run: (_, ref) => toReports(ref, ReportFocus.reporting),
            ),
            'week summary weekly reporting manager late',
          ),
      ],
      if (may(AppTab.todo))
        (
          _Result(
            group: 'Commands',
            icon: Icons.checklist,
            title: 'Add a to-do',
            shortcut: 'T',
            run: (context, _) => showQuickTodo(context),
          ),
          'add to-do todo reminder',
        ),
      (
        _Result(
          group: 'Commands',
          icon: dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
          title: dark ? 'Switch to light theme' : 'Switch to dark theme',
          run: (_, ref) => ref
              .read(themeModeProvider.notifier)
              .set(dark ? ThemeMode.light : ThemeMode.dark),
        ),
        'theme dark light mode appearance',
      ),
      if (!accounts || user != null)
        (
          _Result(
            group: 'Commands',
            icon: Icons.history_toggle_off,
            title: 'Recent changes',
            subtitle: 'Your last changes on this device, with Undo',
            shortcut: 'Ctrl Z',
            run: (context, _) => showRecentChanges(context),
          ),
          'recent changes undo revert',
        ),
      (
        _Result(
          group: 'Commands',
          icon: Icons.keyboard_outlined,
          title: 'Keyboard shortcuts',
          shortcut: '?',
          run: (context, _) => showShortcutsDialog(context),
        ),
        'keyboard shortcuts keys help',
      ),
    ];
    final words = query.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    return [
      for (final (r, text) in all)
        if (words.every(
          (w) => text.contains(w) || r.title.toLowerCase().contains(w),
        ))
          r,
    ];
  }

  KeyEventResult _onKey(List<_Result> results, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (results.isEmpty) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      final previous = _highlight.clamp(0, results.length - 1);
      setState(() => _highlight = (previous + step) % results.length);
      final direction = _highlight >= previous
          ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
          : ScrollPositionAlignmentPolicy.keepVisibleAtStart;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final row = _rowKeys[_highlight]?.currentContext;
        if (row != null) {
          Scrollable.ensureVisible(row, alignmentPolicy: direction);
        }
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _choose(results[_highlight.clamp(0, results.length - 1)]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final results = _results(_controller.text);
    final highlight = results.isEmpty
        ? -1
        : _highlight.clamp(0, results.length - 1);

    final rows = <Widget>[];
    String? group;
    for (var i = 0; i < results.length; i++) {
      final r = results[i];
      if (r.group != group) {
        group = r.group;
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Text(
              group,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      }
      rows.add(
        _ResultRow(
          key: _rowKeys.putIfAbsent(i, GlobalKey.new),
          result: r,
          highlighted: i == highlight,
          onTap: () => _choose(r),
          onHover: () => setState(() => _highlight = i),
        ),
      );
    }

    final phone = MediaQuery.sizeOf(context).width < 600;
    final body = Focus(
      onKeyEvent: (_, event) => _onKey(results, event),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              phone ? 4 : Dt.s12,
              phone ? 8 : Dt.s12,
              Dt.s12,
              phone ? 8 : Dt.s12,
            ),
            child: Row(
              children: [
                if (phone)
                  IconButton(
                    key: const ValueKey('quick-search-back'),
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back),
                  ),
                Expanded(
                  child: TextField(
                    key: const ValueKey('quick-search-field'),
                    controller: _controller,
                    autofocus: true,
                    onChanged: (text) {
                      setState(() => _highlight = 0);
                      if (_scroll.hasClients) _scroll.jumpTo(0);
                      _findTasks(text);
                      _findRecords(text);
                      _findMessages(text);
                    },
                    decoration: InputDecoration(
                      hintText: phone
                          ? 'Search everything'
                          : 'Search clients, students, tasks, to-dos, staff, '
                                'payments… (> for commands)',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: !phone,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: results.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No matches for “${_controller.text.trim()}”',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    controller: _scroll,
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: rows,
                    ),
                  ),
          ),
          if (!phone) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                '↑↓ to move · Enter to open · > commands · Esc to close',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );
    if (phone) {
      // Phones: the whole screen, with room for the keyboard.
      return Dialog.fullscreen(
        key: const ValueKey('quick-search'),
        child: OwnPhoneBar(child: SafeArea(child: body)),
      );
    }
    return Dialog(
      key: const ValueKey('quick-search'),
      alignment: const Alignment(0, -0.6),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
        child: body,
      ),
    );
  }
}

/// "just now", "5 min ago", "3 h ago", "yesterday", "4 Dec".
String viewedAgo(DateTime at, DateTime now) {
  final d = now.difference(at);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  final today = DateTime(now.year, now.month, now.day);
  if (!at.isBefore(today)) return '${d.inHours} h ago';
  if (!at.isBefore(today.subtract(const Duration(days: 1)))) {
    return 'yesterday';
  }
  return DateFormat('d MMM').format(at);
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({
    super.key,
    required this.result,
    required this.highlighted,
    required this.onTap,
    required this.onHover,
  });

  final _Result result;
  final bool highlighted;
  final VoidCallback onTap;
  final VoidCallback onHover;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Material(
        color: highlighted ? scheme.surfaceContainerHigh : Colors.transparent,
        borderRadius: BorderRadius.circular(Dt.rSm),
        child: InkWell(
          borderRadius: BorderRadius.circular(Dt.rSm),
          onTap: onTap,
          onHover: (inside) {
            if (inside) onHover();
          },
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 8,
              vertical: MediaQuery.sizeOf(context).width < 600 ? 11 : 8,
            ),
            child: Row(
              children: [
                Icon(result.icon, size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        result.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (result.subtitle != null &&
                          result.subtitle!.isNotEmpty)
                        Text(
                          result.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (result.shortcut != null)
                  Container(
                    margin: const EdgeInsets.only(left: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: scheme.outlineVariant),
                      borderRadius: BorderRadius.circular(Dt.rTag),
                    ),
                    child: Text(
                      result.shortcut!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else if (highlighted)
                  Icon(
                    Icons.keyboard_return,
                    size: 14,
                    color: scheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
