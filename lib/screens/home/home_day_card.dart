import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/leave_service.dart';
import '../../services/spell_check.dart';
import '../../services/todo_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../daily_reports/report_editor.dart' show reportSnack;
import '../dashboard/people_cards.dart' show myDayTodoDue;
import '../leave/leave_screen.dart' show showLeaveDialog;
import '../todo/todo_editor.dart' show showTodoEditor, todoDayLabel;
import 'home_actions.dart' show writeTodaysReport;
import 'home_data.dart';
import 'home_rows.dart';
import '../../l10n/words.dart';

/// What was typed in "Add a to-do" and not added yet: kept while the app
/// is open, also when Home is put away for other pages.
final _draftProvider = Provider<_Draft>((ref) {
  ref.watch(currentUserProvider.select((u) => u?.id));
  return _Draft();
});

class _Draft {
  String text = '';
}

/// "My day": today's report, the to-dos for today (ticked off and added
/// here) and who's away.
class HomeDayCard extends ConsumerStatefulWidget {
  const HomeDayCard({super.key});

  /// How many to-dos show; the rest are on the To-do page.
  static const shown = 6;

  @override
  ConsumerState<HomeDayCard> createState() => _HomeDayCardState();
}

class _HomeDayCardState extends ConsumerState<HomeDayCard> {
  final _input = TextEditingController();
  final _focus = FocusNode(debugLabel: 'home to-do');

  TodoListNotifier get _list => ref.read(todoListProvider.notifier);

  @override
  void initState() {
    super.initState();
    _input.text = ref.read(_draftProvider).text;
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _keep(String text) => ref.read(_draftProvider).text = text;

  void _add() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final added = _list.addLines([text]);
    if (added.isEmpty) return;
    _input.clear();
    _keep('');
    _focus.requestFocus();
    // Not one for today: it isn't in the list below, so say where it went.
    final t = added.single;
    final day = t.planned;
    if (day == null || day.isAfter(todoToday())) {
      reportSnack(
        ScaffoldMessenger.of(context),
        day == null
            ? 'Added “${t.title}” for later'
            : 'Added “${t.title}” for ${todoDayLabel(day)}',
      );
    }
  }

  void _tick(TodoItem t) {
    tickFelt(context);
    final list = _list;
    list.setDone([t.key], true);
    reportSnack(
      ScaffoldMessenger.of(context),
      'Done: “${t.title}”',
      onUndo: () {
        final next = list.byKey(t.key)?.spawned;
        list.setDone([t.key], false);
        // A repeating one had made its next: that goes too.
        if (next != null && t.spawned == null) {
          list
            ..remove([t.team ? 't$next' : 'p$next'])
            ..edit([t.key], (x) => x.copyWith(spawned: null));
        }
      },
    );
  }

  /// Whether today's report was sent; null: not known (offline, and what's
  /// on this device is from another day), or this person isn't expected to.
  bool? _reported() {
    final badge = ref.watch(reportBadgeProvider);
    if (badge != null) {
      return badge.needsReport || badge.submittedToday
          ? badge.submittedToday
          : null;
    }
    final start = ref.watch(reportStartProvider);
    if (start == null) return null;
    final today = midnightOf(ref.watch(homeClockProvider));
    if (!DateUtils.isSameDay(start.meta.today, today)) return null;
    final b = start.badge;
    return b.needsReport || b.submittedToday ? b.submittedToday : null;
  }

  Widget _report(bool sent) {
    final c = context.clarity;
    return HomeRow(
      key: const ValueKey('home-report'),
      icon: sent ? Icons.check : Icons.edit_note_outlined,
      iconColors: sent ? c.green : c.amber,
      title: 'Today’s report',
      detail: sent ? 'Sent' : 'Not sent yet',
      trailing: sent
          ? SizedBox(
              width: 48,
              child: Icon(Icons.chevron_right, size: 20, color: c.textMuted),
            )
          : TextButton(
              key: const ValueKey('home-write-report'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => writeTodaysReport(context, ref),
              child: const TrText('Write it'),
            ),
      onTap: () => ref.read(appActionsProvider).selectTab(AppTab.dailyReports),
    );
  }

  Widget _away(LeaveOverview data) {
    final names = [for (final r in data.awayOn(data.today)) r.name];
    final more = names.length - 3;
    return HomeRow(
      key: const ValueKey('home-away'),
      icon: Icons.luggage_outlined,
      title: names.isEmpty
          ? 'Nobody’s away today'
          : '${names.length} away today',
      detail: names.isEmpty
          ? null
          : '${names.take(3).join(', ')}${more > 0 ? ' and $more more' : ''}',
      trailing: SizedBox(
        width: 48,
        child: Icon(
          Icons.chevron_right,
          size: 20,
          color: context.clarity.textMuted,
        ),
      ),
      onTap: () => showLeaveDialog(context),
    );
  }

  Widget _todo(TodoItem t) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final due = myDayTodoDue(t);
    return Material(
      key: ValueKey('home-todo-${t.key}'),
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () => showTodoEditor(context, ref, t),
        borderRadius: BorderRadius.circular(Dt.rSm),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 48,
              child: Checkbox(
                key: ValueKey('home-tick-${t.key}'),
                value: false,
                semanticLabel: t.title,
                shape: const CircleBorder(),
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onChanged: (_) => _tick(t),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                t.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            if (t.starred) ...[
              const SizedBox(width: 6),
              Icon(Icons.star, size: 15, color: c.warningFg),
            ],
            if (due != null) ...[
              const SizedBox(width: 8),
              Text(
                due,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: t.overdue ? c.negativeFg : c.textMuted,
                ),
              ),
            ],
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final tabs = ref.watch(availableAppTabsProvider);
    // A tick that went to its task too (sent for review), said here as on
    // the To-do page.
    ref.listen(todoNoticeProvider, (_, text) {
      if (text == null || !PageActivity.read(context)) return;
      ref.read(todoNoticeProvider.notifier).clear();
      reportSnack(ScaffoldMessenger.of(context), text);
    });
    final reported = tabs.contains(AppTab.dailyReports) ? _reported() : null;
    final hasTodo = tabs.contains(AppTab.todo);
    final todos = ref.watch(homeTodosProvider);
    final away = ref.watch(leaveAvailableProvider)
        ? ref.watch(upcomingLeaveProvider).value
        : null;
    final more = todos.length - HomeDayCard.shown;
    // One too many: it shows, rather than "1 more".
    final shown = more > 1 ? todos.take(HomeDayCard.shown) : todos;
    void openTodo() => ref.read(appActionsProvider).selectTab(AppTab.todo);
    final rule = Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Divider(height: 1, color: c.borderSubtle),
    );
    return AppPanel(
      key: const ValueKey('home-day'),
      title: 'My day',
      compactHeader: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (reported != null) ...[_report(reported), if (hasTodo) rule],
            if (hasTodo) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                child: TextField(
                  key: const ValueKey('home-todo-input'),
                  controller: _input,
                  focusNode: _focus,
                  maxLength: 300,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.done,
                  spellCheckConfiguration: AppSpellCheck.configuration,
                  contextMenuBuilder: spellCheckMenu,
                  decoration: InputDecoration(
                    hintText: tr('Add a to-do for today'),
                    counterText: '',
                    suffixIcon: IconButton(
                      key: const ValueKey('home-todo-add'),
                      tooltip: 'Add',
                      onPressed: _add,
                      icon: const Icon(Icons.add, size: 20),
                    ),
                  ),
                  onChanged: _keep,
                  onSubmitted: (_) => _add(),
                ),
              ),
              if (todos.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                  child: TrText(
                    'No to-dos for today.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ),
              for (final t in shown) _todo(t),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const ValueKey('home-open-todo'),
                  onPressed: openTodo,
                  child: TrText(more > 1 ? '$more more' : 'See all to-dos'),
                ),
              ),
            ],
            if (away != null) ...[
              if (hasTodo || reported != null) rule,
              _away(away),
            ],
            if (reported == null && !hasTodo && away == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: TrText(
                  'Nothing for today yet.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
