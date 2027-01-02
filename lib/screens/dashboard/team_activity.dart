import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/profile_service.dart' show staffPersonNamedProvider;
import '../../services/students_service.dart'
    show StudentsFocus, studentsFocusProvider;
import '../../services/team_activity_service.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/logo_loading.dart';
import '../applications/applications_screen.dart' show showApplicationDetails;
import '../daily_reports/task_detail.dart';
import '../people/person_avatar.dart';
import '../people/profile_sheet.dart' show showPersonProfile;
import '../../l10n/words.dart';
import '../../models/dates.dart';

/// "Team today": what changed across the team (tasks finished, sent for
/// review, approved, client numbers, payments, application milestones,
/// student notes), newest first, for today or a day this week. Each
/// person sees only what they could already see elsewhere in the app.
class TeamActivityPanel extends ConsumerStatefulWidget {
  const TeamActivityPanel({super.key});

  /// Lines shown on the card before "View all".
  static const rows = 7;

  @override
  ConsumerState<TeamActivityPanel> createState() => _TeamActivityPanelState();
}

class _TeamActivityPanelState extends ConsumerState<TeamActivityPanel> {
  int _back = 0;
  TeamEventGroup? _group;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final async = ref.watch(teamActivityProvider(_back));
    final currency = ref.watch(currencyProvider);

    Widget body;
    if (async.value case final day?) {
      final groups = {for (final e in day.events) e.kind.group};
      final group = groups.contains(_group) ? _group : null;
      final events = [
        for (final e in day.events)
          if (group == null || e.kind.group == group) e,
      ];
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (groups.length > 1) ...[
            _Filters(
              groups: [
                for (final g in TeamEventGroup.values)
                  if (groups.contains(g)) g,
              ],
              selected: group,
              counts: {
                for (final g in groups)
                  g: day.events.where((e) => e.kind.group == g).length,
              },
              onChanged: (g) => setState(() => _group = g),
            ),
            const SizedBox(height: 6),
          ],
          if (events.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: InlineEmpty(
                _back == 0
                    ? 'Nothing has changed yet today. Finished tasks, client '
                          'numbers and other updates show here as they happen.'
                    : 'Nothing changed that day.',
                icon: Icons.bolt_outlined,
              ),
            )
          else ...[
            for (final (i, e) in events.take(TeamActivityPanel.rows).indexed)
              TeamEventLine(
                event: e,
                currency: currency,
                last: i == events.length - 1 || i == TeamActivityPanel.rows - 1,
                onTap: () => openTeamEvent(context, ref, e),
              ),
            if (events.length > TeamActivityPanel.rows)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const ValueKey('team-activity-all'),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: () => showTeamActivity(
                    context,
                    ref,
                    events: events,
                    day: day.day,
                  ),
                  child: Text('View all ${events.length}'),
                ),
              ),
          ],
        ],
      );
    } else if (async.hasError) {
      body = const InlineEmpty(
        'The team’s activity couldn’t be read. Check the internet; it '
        'tries again by itself.',
        icon: Icons.cloud_off_outlined,
      );
    } else {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Center(child: LogoLoading(size: 20)),
      );
    }

    return AppPanel(
      key: const ValueKey('overview-team-activity'),
      title: 'Team activity',
      icon: Icons.bolt_outlined,
      compactHeader: true,
      trailingWidget: _DayPicker(
        back: _back,
        onChanged: (b) => setState(() => _back = b),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
        child: DefaultTextStyle.merge(
          style: theme.textTheme.bodyMedium?.copyWith(color: c.text),
          child: body,
        ),
      ),
    );
  }
}

/// Today, Yesterday, or a day this week.
class _DayPicker extends StatelessWidget {
  const _DayPicker({required this.back, required this.onChanged});
  final int back;
  final ValueChanged<int> onChanged;

  static String label(int back) {
    if (back == 0) return 'Today';
    if (back == 1) return 'Yesterday';
    final now = DateTime.now();
    return Dates.weekdayDayMonth.format(
      DateTime(now.year, now.month, now.day - back),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return PopupMenuButton<int>(
      key: const ValueKey('team-activity-day'),
      tooltip: 'Choose the day',
      position: PopupMenuPosition.under,
      initialValue: back,
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (var b = 0; b < teamActivityDaysBack; b++)
          PopupMenuItem(
            key: ValueKey('team-activity-day-$b'),
            height: Dt.menuRow,
            value: b,
            child: Text(label(b)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label(back),
              style: theme.textTheme.labelMedium?.copyWith(
                color: c.textSecondary,
              ),
            ),
            Icon(AppIcons.opensList, size: 18, color: c.textMuted),
          ],
        ),
      ),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.groups,
    required this.selected,
    required this.counts,
    required this.onChanged,
  });

  final List<TeamEventGroup> groups;
  final TeamEventGroup? selected;
  final Map<TeamEventGroup, int> counts;
  final ValueChanged<TeamEventGroup?> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget chip(String key, String label, bool on, VoidCallback tap) => Padding(
      padding: const EdgeInsetsDirectional.only(end: 6),
      child: FilterChip(
        key: ValueKey('team-activity-filter-$key'),
        label: Text(label),
        selected: on,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onSelected: (_) => tap(),
      ),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          chip('all', 'All', selected == null, () => onChanged(null)),
          for (final g in groups)
            chip(
              g.name,
              '${g.label} ${counts[g] ?? 0}',
              selected == g,
              () => onChanged(selected == g ? null : g),
            ),
        ],
      ),
    );
  }
}

/// The icon and colour of each kind of change.
(IconData, Color) teamEventLook(TeamEventKind kind, Clarity c) =>
    switch (kind) {
      TeamEventKind.taskDone ||
      TeamEventKind.taskApproved => (Icons.check_rounded, c.positiveFg),
      TeamEventKind.taskSubmitted => (Icons.send_outlined, c.accent),
      TeamEventKind.taskReturned => (Icons.undo_rounded, c.warningFg),
      TeamEventKind.taskBlocked => (Icons.block_rounded, c.negativeFg),
      TeamEventKind.taskComment => (Icons.chat_bubble_outline, c.textSecondary),
      TeamEventKind.taskGiven ||
      TeamEventKind.taskAdded => (Icons.add_task_outlined, c.accent),
      TeamEventKind.clients => (Icons.groups_outlined, c.seriesNew),
      TeamEventKind.payment => (Icons.payments_outlined, c.positiveFg),
      TeamEventKind.appOffer ||
      TeamEventKind.appCoe => (Icons.workspace_premium_outlined, c.brandGold),
      TeamEventKind.appStatus ||
      TeamEventKind.appAdded => (Icons.school_outlined, c.seriesExisting),
      TeamEventKind.studentNote => (Icons.edit_note_outlined, c.seriesThird),
      TeamEventKind.studentContact ||
      TeamEventKind.studentUpdate => (Icons.person_outline, c.seriesThird),
    };

/// One change: a round icon, the sentence, a quoted comment, and the time.
class TeamEventLine extends StatelessWidget {
  const TeamEventLine({
    super.key,
    required this.event,
    required this.currency,
    required this.onTap,
    this.last = false,
  });

  final TeamEvent event;
  final String currency;
  final VoidCallback onTap;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final (icon, color) = teamEventLook(event.kind, c);
    final quote = event.quote;
    final time = Dates.time12.format(event.at).toLowerCase();
    return InkWell(
      key: ValueKey(
        'team-event-${event.kind.code}-${event.at.toIso8601String()}',
      ),
      onTap: onTap,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Who(event: event, icon: icon, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.sentence(currency: currency),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.3),
                  ),
                  if (quote != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        quote,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                time,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: c.textMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Who made a change: their photo or initials with the kind of change
/// in a small badge (tap it for their profile), or just the kind's icon
/// when they aren't in the team list (Airtable, someone switched off).
class _Who extends ConsumerWidget {
  const _Who({required this.event, required this.icon, required this.color});

  final TeamEvent event;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final person = ref.watch(staffPersonNamedProvider(event.who));
    if (person == null) {
      return Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 15, color: color),
      );
    }
    return SizedBox.square(
      dimension: 28,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          PersonAvatar(
            userId: person.id,
            name: person.fullName,
            photoVersion: person.photoVersion,
            size: 28,
            tooltip: '${person.fullName}’s profile',
            onTap: () => showPersonProfile(context, ref, person.id),
          ),
          Positioned(
            right: -4,
            bottom: -4,
            child: IgnorePointer(
              child: Container(
                width: 16,
                height: 16,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: c.surface,
                  shape: BoxShape.circle,
                  border: Border.all(color: c.surface, width: 1.5),
                ),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Color.alphaBlend(
                      color.withValues(alpha: 0.16),
                      c.surface,
                    ),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 9, color: color),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens what a change is about: the task, the student, or the page.
Future<void> openTeamEvent(
  BuildContext context,
  WidgetRef ref,
  TeamEvent e,
) async {
  final actions = ref.read(appActionsProvider);
  switch (e.kind.group) {
    case TeamEventGroup.students:
      ref
          .read(studentsFocusProvider.notifier)
          .request(StudentsFocus(studentId: e.studentId));
      actions.selectTab(AppTab.students);
    case TeamEventGroup.applications:
      actions.selectTab(AppTab.applications);
      // The application itself, when the name says which one it is.
      final name = e.title?.trim().toLowerCase();
      final all = ref.read(applicationRepositoryProvider).all();
      final theirs = [
        for (final a in all)
          if (a.student.trim().toLowerCase() == name) a,
      ];
      if (theirs.length == 1 && context.mounted) {
        await showApplicationDetails(context, ref, theirs.single);
      }
    case TeamEventGroup.money:
      actions.selectTab(AppTab.revenue);
    case TeamEventGroup.clients:
      actions.selectTab(AppTab.reports);
    case TeamEventGroup.tasks:
      final id = e.taskId;
      if (id == null) {
        actions.selectTab(AppTab.dailyReports);
        return;
      }
      final messenger = ScaffoldMessenger.of(context);
      try {
        final service = ref.read(dailyReportsProvider);
        final meta =
            ref.read(reportStartProvider)?.meta ?? await service.meta();
        final found = await service.list(
          ReportFilter(search: '#$id', limit: 1),
        );
        final ActivityReport? task = found.where((t) => t.id == id).firstOrNull;
        if (!context.mounted) return;
        if (task == null) {
          messenger.showSnackBar(
            const SnackBar(content: TrText('That task has been deleted.')),
          );
          return;
        }
        await showReportDetails(context, meta: meta, report: task);
      } catch (_) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('The task couldn’t be opened. Check the internet.'),
          ),
        );
      }
  }
}

/// Every change of the day, in a dialog that scrolls.
Future<void> showTeamActivity(
  BuildContext context,
  WidgetRef ref, {
  required List<TeamEvent> events,
  required DateTime day,
}) => showAppDialog<void>(
  context: context,
  builder: (dialogContext) => Builder(
    builder: (dialogContext) {
      final currency = ref.read(currencyProvider);
      final now = DateTime.now();
      final today = midnightOf(now);
      final title = DateUtils.isSameDay(day, today)
          ? 'Team activity today'
          : 'Team activity, ${Dates.longDay.format(day)}';
      return AppDialog(
        key: const ValueKey('team-activity-dialog'),
        title: Text(title),
        contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
        content: SizedBox(
          width: 520,
          height: MediaQuery.sizeOf(dialogContext).height * 0.6,
          child: ListView.builder(
            itemCount: events.length,
            itemBuilder: (_, i) => TeamEventLine(
              event: events[i],
              currency: currency,
              last: i == events.length - 1,
              onTap: () {
                Navigator.of(dialogContext).pop();
                if (context.mounted) openTeamEvent(context, ref, events[i]);
              },
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const TrText('Done'),
          ),
        ],
      );
    },
  ),
);
