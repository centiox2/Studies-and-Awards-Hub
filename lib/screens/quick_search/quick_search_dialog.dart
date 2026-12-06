import '../../widgets/motion.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:async';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/students_service.dart';
import '../daily_reports/task_detail.dart' show showReportDetails;
import '../students/students_screen.dart' show showStudentDetails;
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/week_label.dart';
import '../history/history_screen.dart' show weekMatchesQuery;
import '../weekly_tracker/new_week_dialog.dart';

import 'package:intl/intl.dart';

import '../../repositories/revenue_repository.dart' show formatMoney;
import '../../services/search_text.dart';
import '../applications/applications_screen.dart' show showApplicationDetails;
import '../reports/reports_screen.dart' show showStaffProfile;

/// Opens the Ctrl+K quick search: find a client (and open their card), a
/// student, a Daily reports task, a staff member's record, a week, a
/// payment or a page.
Future<void> showQuickSearch(BuildContext context) => showAppDialog<void>(
  context: context,
  barrierColor: Colors.black54,
  builder: (_) => const _QuickSearchDialog(),
);

class _Result {
  const _Result({
    required this.group,
    required this.icon,
    required this.title,
    required this.run,
    this.subtitle,
  });

  final String group;
  final IconData icon;
  final String title;
  final String? subtitle;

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
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<_Result> _results(String rawQuery) {
    final query = rawQuery.trim().toLowerCase();
    final search = TextSearch(rawQuery);
    final results = <_Result>[];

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
              subtitle: s.status.isEmpty ? 'Student tracker' : s.status,
              run: (context, _) => showStudentDetails(context, s, data),
            ),
          );
        }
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
              final service = ref.read(dailyReportsProvider);
              final meta =
                  ref.read(reportStartProvider)?.meta ?? await service.meta();
              if (context.mounted) {
                await showReportDetails(context, meta: meta, report: t);
              }
            },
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

    for (final tab in AppTab.values) {
      if (!may(tab)) continue;
      if (query.isEmpty || search.matches(tab.label)) {
        results.add(
          _Result(
            group: 'Pages',
            icon: tab.icon,
            title: tab.label,
            run: (_, ref) => ref.read(appActionsProvider).selectTab(tab),
          ),
        );
      }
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
            title: weekRangeLabel(w.week.startDate, w.week.endDate),
            subtitle:
                '${w.totals.total} clients · open in '
                '${openWeekIn == AppTab.week ? 'tracker' : 'History'}',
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

  void _choose(_Result result) {
    // Run against the shell's context: this dialog's context is gone once
    // it pops, and follow-up dialogs (New week) need a live one.
    final shell = ref.read(shellContextProvider);
    Navigator.of(context).pop();
    if (shell != null && shell.mounted) result.run(shell, ref);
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
              group.toUpperCase(),
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10,
                letterSpacing: 0.4,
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

    return Dialog(
      alignment: const Alignment(0, -0.6),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 460),
        child: Focus(
          onKeyEvent: (_, event) => _onKey(results, event),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(Dt.s12),
                child: TextField(
                  controller: _controller,
                  autofocus: true,
                  onChanged: (text) {
                    setState(() => _highlight = 0);
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                    _findTasks(text);
                  },
                  decoration: const InputDecoration(
                    hintText:
                        'Search clients, students, tasks, staff, payments…',
                    prefixIcon: Icon(Icons.search, size: 18),
                    isDense: true,
                  ),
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
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Text(
                  '↑↓ to move · Enter to open · Esc to close',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: Row(
              children: [
                Icon(result.icon, size: 16, color: scheme.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        result.title,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (result.subtitle != null)
                        Text(
                          result.subtitle!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (highlighted)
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
