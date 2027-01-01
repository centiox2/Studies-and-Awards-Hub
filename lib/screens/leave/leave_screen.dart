import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/holidays_service.dart';
import '../../services/leave_service.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../daily_reports/report_style.dart' show SoftSegments;
import 'holidays_dialog.dart';
import 'leave_allowances_dialog.dart';
import 'leave_calendar.dart';
import 'leave_request_dialog.dart';
import 'leave_widgets.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/messages.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/fields.dart';

/// The parts of the Leave page.
enum LeaveTab { calendar, mine, approvals }

/// The Leave page: who's away this month, asking for leave, one's own
/// requests and days left, and (for department heads and admins) the
/// requests waiting for an answer. A page of its own on a phone.
Future<void> showLeaveDialog(
  BuildContext context, {
  LeaveTab tab = LeaveTab.calendar,
}) => showAppDialog<void>(
  context: context,
  page: true,
  builder: (_) => LeaveDialog(initialTab: tab),
);

class LeaveDialog extends ConsumerStatefulWidget {
  const LeaveDialog({super.key, this.initialTab = LeaveTab.calendar});

  final LeaveTab initialTab;

  @override
  ConsumerState<LeaveDialog> createState() => _LeaveDialogState();
}

class _LeaveDialogState extends ConsumerState<LeaveDialog> {
  late LeaveTab _tab = widget.initialTab;
  late DateTime _month = _firstOfMonth(DateTime.now());
  late DateTime _selected = DateUtils.dateOnly(DateTime.now());

  /// A day was tapped on the calendar (not just today, chosen to start).
  bool _dayPicked = false;
  LeaveOverview? _data;

  /// The month [_data] is of.
  DateTime? _read;
  LeaveBalances? _balances;
  String? _error;

  /// Requests being answered or cancelled (their buttons wait).
  final _busy = <int>{};

  static DateTime _firstOfMonth(DateTime d) => DateTime(d.year, d.month);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final service = ref.read(leaveServiceProvider);
    final month = _month;
    try {
      // Both at once.
      final both = await Future.wait<Object>([
        service.list(
          from: DateTime(month.year, month.month, -6),
          to: DateTime(month.year, month.month + 1, 7),
        ),
        service.balances(),
      ]);
      if (!mounted || month != _month) return;
      setState(() {
        _data = both[0] as LeaveOverview;
        _read = month;
        _balances = both[1] as LeaveBalances;
        _error = null;
      });
    } catch (e) {
      if (mounted && month == _month) {
        setState(() => _error = describeLeaveError(e));
      }
    }
  }

  /// Being read after a change made here.
  bool _own = false;

  /// After a change: this page, and what else shows leave.
  Future<void> _changed(LeaveVersion version) async {
    _own = mounted;
    version.bump();
    _own = false;
    // (The page was left meanwhile: only the rest needed to know.)
    if (!mounted) return;
    await _load();
  }

  void _showMonth(DateTime month) {
    setState(() {
      _month = _firstOfMonth(month);
      _error = null;
    });
    _load();
  }

  Future<void> _ask() async {
    final today = _data?.today ?? DateUtils.dateOnly(DateTime.now());
    // A weekday picked on the calendar, from today on, is the first guess.
    final picked =
        _tab == LeaveTab.calendar &&
            _dayPicked &&
            !_selected.isBefore(today) &&
            HolidayBook.isWorkday(_selected)
        ? DateTimeRange(start: _selected, end: _selected)
        : null;
    final sent = await showLeaveRequestDialog(
      context,
      balances: _balances,
      mine: _data?.mine ?? const [],
      days: picked,
    );
    if (sent == null || !mounted) return;
    setState(() => _tab = LeaveTab.mine);
    await _changed(ref.read(leaveVersionProvider.notifier));
  }

  Future<void> _run(int id, Future<void> Function() job) async {
    final version = ref.read(leaveVersionProvider.notifier);
    setState(() {
      _busy.add(id);
      _error = null;
    });
    try {
      await job();
      await _changed(version);
    } catch (e) {
      if (mounted) setState(() => _error = describeLeaveError(e));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _cancel(LeaveRequest r) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        key: const ValueKey('leave-cancel-confirm'),
        title: const TrText('Cancel this leave?'),
        content: Text(
          '${r.type?.name ?? 'Leave'}, ${leaveDates(r.start, r.end)}. '
          '${r.status == LeaveStatus.approved ? 'Whoever approved it is told.' : 'It’s taken off the approvals list.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const TrText('Keep it'),
          ),
          FilledButton(
            key: const ValueKey('leave-cancel-go'),
            onPressed: () => Navigator.pop(context, true),
            child: const TrText('Cancel leave'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(r.id, () => ref.read(leaveServiceProvider).cancel(r.id));
  }

  Future<void> _decide(LeaveRequest r, {required bool approve}) async {
    var note = '';
    if (!approve) {
      final given = await showDeclineDialog(context, r);
      if (given == null || !mounted) return;
      note = given;
    }
    await _run(
      r.id,
      () => ref
          .read(leaveServiceProvider)
          .decide(r.id, approve: approve, note: note),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    // (The calendar shows the holidays.)
    ref.watch(holidaysProvider);
    // A request or an answer came while this is open.
    ref.listen(leaveVersionProvider, (_, _) {
      if (!_own) _load();
    });
    final size = MediaQuery.sizeOf(context);
    final framed = AppLayout.sidebar(context);
    final data = _data;
    final waiting = data?.toApprove.length ?? 0;
    final approver = (data?.approver ?? false) || waiting > 0;
    final tab = _tab == LeaveTab.approvals && !approver
        ? LeaveTab.calendar
        : _tab;
    final narrow = size.width < 560;

    final header = Padding(
      padding: EdgeInsets.fromLTRB(framed ? 24 : 4, framed ? 18 : 4, 12, 4),
      child: Row(
        children: [
          if (!framed) ...[const PhoneBackButton(), const SizedBox(width: 4)],
          Expanded(
            child: TrText(
              'Leave',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (data?.admin ?? false)
            AppIconButton(
              AppIcons.date,
              key: const ValueKey('leave-holidays'),
              name: 'Public holidays',
              onPressed: () =>
                  showHolidaysDialog(context)
                      .then((_) => mounted ? _load() : null),
            ),
          if (data?.admin ?? false)
            narrow
                ? IconButton(
                    key: const ValueKey('leave-allowances'),
                    tooltip: 'Allowances',
                    onPressed: () =>
                        showLeaveAllowancesDialog(context)
                            .then((_) => mounted ? _load() : null),
                    icon: const Icon(Icons.tune_rounded, size: 20),
                  )
                : TextButton.icon(
                    key: const ValueKey('leave-allowances'),
                    onPressed: () =>
                        showLeaveAllowancesDialog(context)
                            .then((_) => mounted ? _load() : null),
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    label: const TrText('Allowances'),
                  ),
          const SizedBox(width: 6),
          FilledButton.icon(
            key: const ValueKey('leave-ask'),
            onPressed: data == null ? null : _ask,
            icon: const Icon(Icons.add, size: 18),
            label: Text(narrow ? 'Ask' : 'Ask for leave'),
          ),
          if (framed) ...[
            const SizedBox(width: 4),
            IconButton(
              key: const ValueKey('leave-close'),
              tooltip: 'Close',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ],
        ],
      ),
    );

    final segments = Padding(
      padding: EdgeInsets.fromLTRB(framed ? 24 : 16, 8, framed ? 24 : 16, 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SoftSegments<LeaveTab>(
            options: [
              (
                LeaveTab.calendar,
                'Team calendar',
                const ValueKey('leave-tab-calendar'),
              ),
              (LeaveTab.mine, 'My leave', const ValueKey('leave-tab-mine')),
              if (approver)
                (
                  LeaveTab.approvals,
                  waiting == 0 ? 'Approvals' : 'Approvals · $waiting',
                  const ValueKey('leave-tab-approvals'),
                ),
            ],
            selected: tab,
            onChanged: (t) => setState(() => _tab = t),
          ),
        ),
      ),
    );

    final hPad = framed ? 24.0 : 16.0;
    Widget body;
    if (data == null) {
      body = Padding(
        padding: EdgeInsets.fromLTRB(hPad, 24, hPad, 32),
        child: _error == null
            ? const AppLoading()
            : _ErrorLine(_error!, onRetry: _load),
      );
    } else {
      body = RiseSwitcher(
        child: KeyedSubtree(
          key: ValueKey(tab),
          child: switch (tab) {
            LeaveTab.calendar => LeaveMonthCalendar(
              key: const ValueKey('leave-calendar'),
              month: _month,
              today: data.today,
              team: data.team,
              known: _read == _month,
              failed: _error != null,
              selected: _selected,
              onSelect: (d) => setState(() {
                _selected = d;
                _dayPicked = true;
              }),
              onMonth: _showMonth,
            ),
            LeaveTab.mine => _MyLeave(
              data: data,
              balances: _balances,
              busy: _busy,
              onCancel: _cancel,
              onAsk: _ask,
            ),
            LeaveTab.approvals => _Approvals(
              data: data,
              busy: _busy,
              onDecide: _decide,
            ),
          },
        ),
      );
      body = Padding(
        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null) ...[
              _ErrorLine(_error!, onRetry: _load),
              const SizedBox(height: 10),
            ],
            body,
          ],
        ),
      );
    }

    final content = Column(
      key: const ValueKey('leave-page'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        segments,
        Divider(height: 1, color: c.borderSubtle),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 16),
            child: body,
          ),
        ),
      ],
    );
    if (!framed) {
      return OwnPhoneBar(
        child: Material(color: c.bg, child: content),
      );
    }
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 920,
          maxHeight: size.height * 0.9,
        ),
        child: SizedBox(width: 920, child: content),
      ),
    );
  }
}

class _ErrorLine extends StatelessWidget {
  const _ErrorLine(this.text, {required this.onRetry});

  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Row(
      key: const ValueKey('leave-error'),
      children: [
        Icon(Icons.error_outline, size: 18, color: c.negativeFg),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: c.negativeFg),
          ),
        ),
        TextButton(onPressed: onRetry, child: const TrText('Try again')),
      ],
    );
  }
}

/// One's days left this year, then one's requests, newest first.
class _MyLeave extends StatelessWidget {
  const _MyLeave({
    required this.data,
    required this.balances,
    required this.busy,
    required this.onCancel,
    required this.onAsk,
  });

  final LeaveOverview data;
  final LeaveBalances? balances;
  final Set<int> busy;
  final ValueChanged<LeaveRequest> onCancel;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final b = balances;
    return Column(
      key: const ValueKey('leave-mine'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (b != null) ...[
          Text('Days left in ${b.year}', style: theme.textTheme.titleSmall),
          const SizedBox(height: 10),
          LeaveBalanceTiles(balances: b),
          const SizedBox(height: 8),
          TrText(
            'Working days, Monday to Friday. Waiting requests aren’t taken '
            'off until they’re approved.',
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: 22),
        ],
        TrText('Your requests', style: theme.textTheme.titleSmall),
        const SizedBox(height: 10),
        if (data.mine.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: PanelEmpty(
              icon: Icons.luggage_outlined,
              title: 'No leave asked for yet',
              message:
                  'Ask for leave and your department head (or an admin) '
                  'answers here.',
              actions: [('Ask for leave', onAsk)],
            ),
          )
        else
          LeaveList(
            children: [
              for (final r in data.mine)
                LeaveRow(
                  key: ValueKey('leave-mine-${r.id}'),
                  request: r,
                  today: data.today,
                  showName: false,
                  trailing: r.canCancel(data.today)
                      ? TextButton(
                          key: ValueKey('leave-cancel-${r.id}'),
                          style: TextButton.styleFrom(
                            foregroundColor: c.negativeFg,
                          ),
                          onPressed: busy.contains(r.id)
                              ? null
                              : () => onCancel(r),
                          child: const TrText('Cancel'),
                        )
                      : null,
                ),
            ],
          ),
      ],
    );
  }
}

/// The requests waiting for this person's answer, soonest first.
class _Approvals extends ConsumerWidget {
  const _Approvals({
    required this.data,
    required this.busy,
    required this.onDecide,
  });

  final LeaveOverview data;
  final Set<int> busy;
  final void Function(LeaveRequest r, {required bool approve}) onDecide;

  /// "Also away then: Brian, Halima": those with leave on [r]'s days.
  static String? _alsoAway(LeaveRequest r, List<LeaveRequest>? team) {
    final names = {
      for (final x in team ?? const <LeaveRequest>[])
        if (x.userId != r.userId && x.overlaps(r.start, r.end)) x.name,
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (names.isEmpty) return null;
    final more = names.length - 4;
    return 'Also away then: ${names.take(more > 1 ? 4 : 5).join(', ')}'
        '${more > 1 ? ' and $more more' : ''}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final list = data.toApprove;
    final team = list.isEmpty ? null : ref.watch(teamAwayProvider).value;
    return Column(
      key: const ValueKey('leave-approvals'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          data.admin
              ? 'Everyone’s leave waiting for an answer. Heads answer for '
                    'their own department; as an admin you can answer any.'
              : 'Leave asked for by your department.',
          style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: 12),
        if (list.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: PanelEmpty(
              icon: Icons.done_all_rounded,
              title: 'Nothing waiting',
              message:
                  'New requests show here, and you’re told when one '
                  'comes in.',
            ),
          )
        else
          LeaveList(
            children: [
              for (final r in list)
                LeaveRow(
                  key: ValueKey('leave-approve-row-${r.id}'),
                  request: r,
                  today: data.today,
                  showStatus: false,
                  extra: r.left == null || r.type == null
                      ? null
                      : _leftAfter(r),
                  extraWarn: r.left != null && r.left! - _counted(r) < 0,
                  also: _alsoAway(r, team),
                  actions: [
                    OutlinedButton(
                      key: ValueKey('leave-decline-${r.id}'),
                      onPressed: busy.contains(r.id)
                          ? null
                          : () => onDecide(r, approve: false),
                      child: const TrText('Decline'),
                    ),
                    FilledButton(
                      key: ValueKey('leave-approve-${r.id}'),
                      onPressed: busy.contains(r.id)
                          ? null
                          : () => onDecide(r, approve: true),
                      child: const TrText('Approve'),
                    ),
                  ],
                ),
            ],
          ),
      ],
    );
  }

  /// Its days that come off that year's: what's left is of the year it
  /// starts in.
  static num _counted(LeaveRequest r) => r.workingDaysIn(r.start.year);

  static String _leftAfter(LeaveRequest r) {
    final after = r.left! - _counted(r);
    final type = r.type!.label.toLowerCase();
    return after < 0
        ? '${daysText(r.left!)} of $type left: ${daysText(-after)} over'
        : '${daysText(r.left!)} of $type left, ${daysText(after)} after';
  }
}

/// Asks for a reason (optional) before declining [r]. Null: not declined.
Future<String?> showDeclineDialog(BuildContext context, LeaveRequest r) =>
    showAppDialog<String>(
      context: context,
      builder: (_) => _DeclineDialog(request: r),
    );

class _DeclineDialog extends StatefulWidget {
  const _DeclineDialog({required this.request});

  final LeaveRequest request;

  @override
  State<_DeclineDialog> createState() => _DeclineDialogState();
}

class _DeclineDialogState extends State<_DeclineDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final c = context.clarity;
    return AppDialog(
      key: const ValueKey('leave-decline-dialog'),
      title: Text('Decline ${r.name.split(' ').first}’s leave?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${r.type?.name ?? 'Leave'}, ${leaveDates(r.start, r.end)} '
              '(${workingDaysText(r.workingDays)}).',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: c.textSecondary),
            ),
            const SizedBox(height: 14),
            AppField(
              'Why',
              optional: true,
              child: TextField(
                key: const ValueKey('leave-decline-note'),
                controller: _note,
                autofocus: true,
                maxLength: 500,
                minLines: 2,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'Two others are away that week…',
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const TrText('Back'),
        ),
        FilledButton(
          key: const ValueKey('leave-decline-go'),
          onPressed: () => Navigator.pop(context, _note.text.trim()),
          child: const TrText('Decline'),
        ),
      ],
    );
  }
}

/// "Mon 21 Dec", for headings.
String leaveDayHeading(DateTime d) => DateFormat('EEEE d MMMM').format(d);
