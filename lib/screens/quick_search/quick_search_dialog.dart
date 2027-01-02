import '../../database/fast_dates.dart' show midnightOf;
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
import '../../services/office_links.dart';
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

import '../../repositories/revenue_repository.dart' show formatMoney;
import '../../services/search_text.dart';
import '../../services/grid_search.dart';
import '../../services/grid_tables.dart';
import '../applications/applications_screen.dart' show showApplicationDetails;
import '../tables/grid_find.dart' show showGridFind;
import '../menu_stars.dart';
import '../reports/reports_screen.dart' show showStaffProfile;
import '../../l10n/words.dart';
import '../../models/staff_profile.dart' show StaffPerson;
import '../../services/profile_service.dart' show staffDirectoryProvider;
import '../../widgets/parts/parts.dart';
import '../leave/leave_screen.dart' show LeaveTab, showLeaveDialog;
import '../people/profile_sheet.dart' show showPersonProfile;
import '../settings/settings_index.dart';
import '../tools/links_view.dart' show openOfficeLink;
import '../tools/tools_view.dart';
import '../../models/dates.dart';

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

  /// The row Enter opens. Moving it draws the two rows it's between, not
  /// the search again.
  final _highlight = ValueNotifier(0);

  /// What's found online, each asked a moment after typing stops.
  late final _tasks = _Lookup<ActivityReport>(
    on: AppTab.dailyReports,
    letters: 3,
    find: (q) =>
        ref.read(dailyReportsProvider).list(ReportFilter(search: q, limit: 5)),
  );
  late final _records = _Lookup<GridFoundTable>(
    on: AppTab.tables,
    letters: gridSearchLetters,
    find: (q) => ref.read(gridServiceProvider).search(q, limit: 3),
  );
  late final _messages = _Lookup<InboxFound>(
    on: AppTab.inbox,
    letters: 3,
    find: (q) => ref.read(inboxServiceProvider).search(q),
  );
  late final List<_Lookup<Object>> _lookups = [_tasks, _records, _messages];

  bool get _searching => _lookups.any((l) => l.busy);

  void _typed(String text) {
    _highlight.value = 0;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final q = text.trim();
    final allowed = ref.read(availableAppTabsProvider);
    for (final l in _lookups) {
      l.ask(
        q.startsWith('>') || !allowed.contains(l.on) ? '' : q,
        done: () {
          if (mounted) setState(() {});
        },
      );
    }
    setState(() {});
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

  @override
  void dispose() {
    for (final l in _lookups) {
      l.stop();
    }
    _controller.dispose();
    _scroll.dispose();
    _highlight.dispose();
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

    if (!search.isEmpty && accounts && may(AppTab.converter)) {
      final links = ref.watch(officeLinksProvider).value;
      for (final l in (links?.find(rawQuery) ?? const <OfficeLink>[]).take(5)) {
        results.add(
          _Result(
            group: 'Links',
            icon: AppIcons.opensElsewhere,
            title: l.name,
            subtitle: [l.site, if (l.topic.isNotEmpty) l.topic].join(' · '),
            run: (context, _) => openOfficeLink(context, l),
          ),
        );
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
    final records = _records.found(typed);
    if (records.isNotEmpty && may(AppTab.tables)) {
      const most = 6;
      // The best of each table, before more of any one.
      final found = [
        for (var i = 0; i < most; i++)
          for (final t in records)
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
      final all = records.fold<int>(0, (n, t) => n + t.total);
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

    if (may(AppTab.dailyReports)) {
      for (final t in _tasks.found(typed)) {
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

    if (may(AppTab.inbox)) {
      final me = user?.id;
      for (final m in _messages.found(typed).take(5)) {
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

    if (!search.isEmpty && accounts && user != null) {
      final people = [
        for (final p
            in ref.watch(staffDirectoryProvider).value ?? const <StaffPerson>[])
          if (search.matchesAny([p.fullName, p.jobTitle, p.department])) p,
      ];
      for (final p in people.take(5)) {
        results.add(
          _Result(
            group: 'Colleagues',
            icon: Icons.person_outline,
            title: p.fullName,
            subtitle: [
              if (p.jobTitle.isNotEmpty) p.jobTitle,
              if (p.department.isNotEmpty) p.department,
            ].join(' · '),
            run: (context, ref) => showPersonProfile(context, ref, p.id),
          ),
        );
      }
      if (may(AppTab.inbox)) {
        final groups = [
          for (final chat
              in ref.watch(inboxListProvider).value?.chats ??
                  const <InboxChat>[])
            if (chat.isGroup && search.matches(chat.title(user.id))) chat,
        ];
        for (final chat in groups.take(4)) {
          results.add(
            _Result(
              group: 'Groups',
              icon: Icons.groups_outlined,
              title: chat.title(user.id),
              subtitle: '${chat.people.length} people',
              run: (context, ref) =>
                  openAppLink(context, ref, AppLink.chat(chat.id)),
            ),
          );
        }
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
    for (final (at, place) in findSettings(ref, search).take(5)) {
      results.add(
        _Result(
          group: 'Settings',
          icon: Icons.settings_outlined,
          title: place.title,
          subtitle: 'In ${place.partName}',
          run: (_, ref) {
            ref.read(settingsCategoryRequestProvider.notifier).open(at);
            ref.read(appActionsProvider).selectTab(AppTab.settings);
          },
        ),
      );
    }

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
            title: shortRangeLabel(w.week.startDate, w.week.endDate),
            subtitle:
                '${w.totals.total} ${w.totals.total == 1 ? 'client' : 'clients'} · open in '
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
                '${Dates.dayMonthYear.format(e.date)}',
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
      if (accounts && user != null)
        (
          _Result(
            group: 'Commands',
            icon: Icons.event_available_outlined,
            title: 'Ask for time off',
            subtitle: 'Your leave, and the days you have left',
            run: (context, _) => showLeaveDialog(context, tab: LeaveTab.mine),
          ),
          'ask leave time off holiday sick day away request annual',
        ),
      if (may(AppTab.converter))
        for (final (view, title, icon, words) in [
          (
            ToolsView.converter,
            'Convert, sign or scan a file',
            Icons.file_present_outlined,
            'convert file word pdf excel merge split sign compress resize '
                'scan photo jpg png tools',
          ),
          if (accounts && user != null) ...[
            (
              ToolsView.costs,
              'Course costs',
              Icons.calculate_outlined,
              'course costs bank statement calculator tuition fees proof of '
                  'funds tools',
            ),
            (
              ToolsView.templates,
              'Message templates',
              Icons.quickreply_outlined,
              'message templates replies whatsapp email words tools',
            ),
            (
              ToolsView.forms,
              'Office forms',
              Icons.description_outlined,
              'office forms agreement application documents print tools',
            ),
            (
              ToolsView.links,
              'Useful links',
              Icons.link,
              'useful links websites portal visa biometrics booking pages '
                  'tools',
            ),
          ],
          (
            ToolsView.currencies,
            'Currency converter',
            Icons.currency_exchange,
            'currency currencies exchange rate convert money dollar shilling '
                'aud usd gbp tools',
          ),
        ])
          (
            _Result(
              group: 'Commands',
              icon: icon,
              title: title,
              subtitle: 'In Tools',
              run: (_, ref) => openTool(ref, view),
            ),
            words,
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
      final previous = _highlight.value.clamp(0, results.length - 1);
      final next = (previous + step) % results.length;
      _highlight.value = next;
      final direction = next >= previous
          ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
          : ScrollPositionAlignmentPolicy.keepVisibleAtStart;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final row = _rowKeys[next]?.currentContext;
        if (row != null) {
          Scrollable.ensureVisible(row, alignmentPolicy: direction);
        }
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _choose(results[_highlight.value.clamp(0, results.length - 1)]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final typed = _controller.text;
    final results = _results(typed);
    final words = [
      for (final w in typed.replaceFirst('>', '').split(RegExp(r'\s+')))
        if (w.isNotEmpty) w,
    ];

    final rows = <Widget>[];
    String? group;
    for (var i = 0; i < results.length; i++) {
      final r = results[i];
      if (r.group != group) {
        group = r.group;
        rows.add(
          Padding(
            padding: EdgeInsets.fromLTRB(16, rows.isEmpty ? 10 : 14, 16, 4),
            child: Semantics(
              header: true,
              child: TrText(group, style: microLabel(theme)),
            ),
          ),
        );
      }
      rows.add(
        ListenableBuilder(
          key: _rowKeys.putIfAbsent(i, GlobalKey.new),
          listenable: _highlight,
          builder: (context, _) => _ResultRow(
            result: r,
            words: words,
            highlighted: i == _highlight.value.clamp(0, results.length - 1),
            onTap: () => _choose(r),
            onPoint: () => _highlight.value = i,
          ),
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
                    tooltip: tr('Back'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back),
                  ),
                Expanded(
                  child: TextField(
                    key: const ValueKey('quick-search-field'),
                    controller: _controller,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: _typed,
                    decoration: InputDecoration(
                      hintText: phone
                          ? tr('Search everything')
                          : 'Search clients, students, tasks, chats, '
                                'settings… (> for commands)',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      // Still asking online, or the way to start again.
                      suffixIcon: _searching
                          ? const Padding(
                              key: ValueKey('quick-search-busy'),
                              padding: EdgeInsets.all(12),
                              child: LogoLoading(size: 16, label: 'Searching'),
                            )
                          : typed.isEmpty
                          ? null
                          : IconButton(
                              key: const ValueKey('quick-search-clear'),
                              tooltip: tr('Clear'),
                              icon: const Icon(AppIcons.close, size: 16),
                              onPressed: () {
                                _controller.clear();
                                _typed('');
                              },
                            ),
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
                ? SingleChildScrollView(
                    child: _searching
                        ? const Padding(
                            padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
                            child: Skeleton(lines: 4),
                          )
                        : EmptyMessage(
                            icon: Icons.search_off,
                            compact: true,
                            title: 'No matches for “${typed.trim()}”',
                            text:
                                'Try fewer letters, or another word for it. '
                                'Only what you can open is searched.',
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
              child: Wrap(
                spacing: Dt.s16,
                runSpacing: Dt.s4,
                children: [
                  for (final (key, does) in const [
                    ('↑ ↓', 'Move'),
                    ('Enter', 'Open'),
                    ('>', 'Commands only'),
                    ('Esc', 'Close'),
                  ])
                    DefaultTextStyle(
                      style: AppText.smallest.copyWith(color: c.textMuted),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          KeyMark(key),
                          const SizedBox(width: Dt.s6),
                          TrText(does),
                        ],
                      ),
                    ),
                ],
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
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 560),
        child: body,
      ),
    );
  }
}

/// One thing looked up online as someone types: asked a moment after they
/// stop, and only the answer to what's typed now is shown.
class _Lookup<T extends Object> {
  _Lookup({required this.on, required this.letters, required this.find});

  /// The page it's on: only people who have it search it.
  final AppTab on;

  /// Shorter than this finds too much.
  final int letters;
  final Future<List<T>> Function(String query) find;

  static const _wait = Duration(milliseconds: 350);

  List<T> _found = const [];
  String _for = '';
  String _asked = '';
  Timer? _timer;

  bool get busy => _asked.isNotEmpty && _asked != _for;

  /// What was found for [query]; nothing while it's being asked.
  List<T> found(String query) => query == _for ? _found : const [];

  void ask(String query, {required void Function() done}) {
    _timer?.cancel();
    if (query.length < letters) {
      _asked = '';
      return;
    }
    _asked = query;
    if (query == _for) return;
    _timer = Timer(_wait, () async {
      List<T> found;
      try {
        found = await find(query);
      } catch (_) {
        // Offline: left out of the results.
        found = const [];
      }
      if (_asked != query) return;
      _found = found;
      _for = query;
      done();
    });
  }

  void stop() {
    _timer?.cancel();
    _asked = '';
  }
}

/// "just now", "5 min ago", "3 h ago", "yesterday", "4 Dec".
String viewedAgo(DateTime at, DateTime now) {
  final d = now.difference(at);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  final today = midnightOf(now);
  if (!at.isBefore(today)) return '${d.inHours} h ago';
  if (!at.isBefore(today.subtract(const Duration(days: 1)))) {
    return 'yesterday';
  }
  return Dates.dayMonth.format(at);
}

/// [text] with the letters that were typed marked in it.
TextSpan _marked(String text, List<String> words, TextStyle mark) {
  final lower = text.toLowerCase();
  // (A few letters change length in lower case: then nothing is marked.)
  if (words.isEmpty || lower.length != text.length) return TextSpan(text: text);
  final on = List.filled(text.length, false);
  for (final word in words) {
    final w = word.toLowerCase();
    for (var i = lower.indexOf(w); i >= 0; i = lower.indexOf(w, i + 1)) {
      on.fillRange(i, i + w.length, true);
    }
  }
  final parts = <TextSpan>[];
  for (var from = 0; from < text.length;) {
    var to = from + 1;
    while (to < text.length && on[to] == on[from]) {
      to++;
    }
    parts.add(
      TextSpan(text: text.substring(from, to), style: on[from] ? mark : null),
    );
    from = to;
  }
  return TextSpan(children: parts);
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({
    required this.result,
    required this.words,
    required this.highlighted,
    required this.onTap,
    required this.onPoint,
  });

  final _Result result;

  /// What was typed, marked where it's found.
  final List<String> words;
  final bool highlighted;
  final VoidCallback onTap;

  /// The mouse moved over it. (Not the list under a still mouse, as the
  /// arrow keys scroll it.)
  final VoidCallback onPoint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final mark = TextStyle(
      fontWeight: FontWeight.w600,
      color: c.text,
      backgroundColor: c.amber.bg,
    );
    final title = tr(result.title);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: MouseRegion(
        onHover: highlighted ? null : (_) => onPoint(),
        child: Material(
          color: highlighted ? c.selectedBg : Colors.transparent,
          borderRadius: BorderRadius.circular(Dt.rSm),
          child: Semantics(
            selected: highlighted,
            child: InkWell(
              borderRadius: BorderRadius.circular(Dt.rSm),
              hoverColor: Colors.transparent,
              onTap: onTap,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: MediaQuery.sizeOf(context).width < 600 ? 11 : 8,
                ),
                child: Row(
                  children: [
                    Icon(
                      result.icon,
                      size: 18,
                      color: highlighted ? c.text : c.textMuted,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text.rich(
                            _marked(title, words, mark),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (result.subtitle case final under?
                              when under.isNotEmpty)
                            Text.rich(
                              _marked(under, words, mark),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: c.textMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (result.shortcut case final keys?
                        when !context.sizes.isTouch) ...[
                      const SizedBox(width: Dt.s8),
                      KeyMark(keys),
                    ] else if (highlighted && !context.sizes.isTouch) ...[
                      const SizedBox(width: Dt.s8),
                      Icon(Icons.keyboard_return, size: 14, color: c.textMuted),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
