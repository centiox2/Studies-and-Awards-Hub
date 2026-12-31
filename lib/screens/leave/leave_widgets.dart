import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../models/leave.dart';
import '../../widgets/clarity.dart';

/// A status's pill tone.
PillTone leaveStatusTone(LeaveStatus s) => switch (s) {
  LeaveStatus.pending => PillTone.warning,
  LeaveStatus.approved => PillTone.positive,
  LeaveStatus.declined => PillTone.negative,
  LeaveStatus.cancelled => PillTone.neutral,
};

/// A type's tint and colour (the same in the calendar and the lists).
(Color, Color) leaveTypeColors(LeaveType? t, Clarity c) => switch (t) {
  LeaveType.annual => (c.accentSoft, c.accent),
  LeaveType.sick => (c.warningBg, c.warningFg),
  LeaveType.other => (c.neutralBg, c.textSecondary),
  null => (c.accentSoft, c.accent),
};

/// The square with the type's icon.
class LeaveTypeIcon extends StatelessWidget {
  const LeaveTypeIcon(this.type, {super.key, this.size = 32});

  final LeaveType? type;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = leaveTypeColors(type, context.clarity);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      child: Icon(
        type?.icon ?? Icons.event_available_outlined,
        size: size * 0.53,
        color: fg,
      ),
    );
  }
}

/// Days left of each type this year: three tiles side by side (stacked on
/// a narrow phone).
class LeaveBalanceTiles extends StatelessWidget {
  const LeaveBalanceTiles({super.key, required this.balances});

  final LeaveBalances balances;

  @override
  Widget build(BuildContext context) {
    List<Widget> tiles({required bool compact}) => [
      for (final b in balances.types)
        _BalanceTile(
          key: ValueKey('leave-balance-${b.type.code}'),
          balance: b,
          compact: compact,
        ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        if (box.maxWidth < 430 * scale) {
          final narrowTiles = tiles(compact: true);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, t) in narrowTiles.indexed) ...[
                if (i > 0) const SizedBox(height: 8),
                t,
              ],
            ],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, t) in tiles(compact: false).indexed) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: t),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _BalanceTile extends StatelessWidget {
  const _BalanceTile({super.key, required this.balance, this.compact = false});

  final LeaveBalance balance;

  /// One line for the name and the days left (a narrow phone).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final b = balance;
    final (_, fg) = leaveTypeColors(b.type, c);
    final share = b.allowance <= 0
        ? (b.used > 0 ? 1.0 : 0.0)
        : (b.used / b.allowance).clamp(0.0, 1.0);
    final over = b.left < 0;
    final amount = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '${b.left}',
            style:
                Dt.tab(
                  (compact
                      ? theme.textTheme.titleLarge
                      : theme.textTheme.headlineSmall)!,
                ).copyWith(
                  fontWeight: FontWeight.w600,
                  color: over ? c.negativeFg : c.text,
                ),
          ),
          TextSpan(
            text: ' of ${b.allowance} left',
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              LeaveTypeIcon(b.type, size: 24),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  b.type.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (compact) amount,
            ],
          ),
          if (!compact) ...[const SizedBox(height: 10), amount],
          SizedBox(height: compact ? 6 : 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(Dt.rPill),
            child: LinearProgressIndicator(
              value: share,
              minHeight: 5,
              backgroundColor: c.track,
              color: over ? c.negativeFg : fg,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            [
              '${b.used} used',
              if (b.pending > 0) '${b.pending} waiting',
            ].join(' · '),
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      ),
    );
  }
}

/// Rows in one bordered box, with hairlines between.
class LeaveList extends StatelessWidget {
  const LeaveList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, w) in children.indexed) ...[
            if (i > 0) Divider(height: 1, color: c.borderSubtle),
            w,
          ],
        ],
      ),
    );
  }
}

/// One request: the type (or the person), the days, the note and the
/// answer, its status, and what can be done with it.
class LeaveRow extends StatelessWidget {
  const LeaveRow({
    super.key,
    required this.request,
    required this.today,
    this.showName = true,
    this.showStatus = true,
    this.extra,
    this.extraWarn = false,
    this.also,
    this.trailing,
    this.actions = const [],
  });

  final LeaveRequest request;
  final DateTime today;

  /// The person's name as the title (else the type).
  final bool showName;
  final bool showStatus;

  /// One more muted line ("16 days of annual left, 11 after").
  final String? extra;

  /// [extra] is a warning (more days than are left).
  final bool extraWarn;

  /// Who else is away on those days ("Also away: …").
  final String? also;
  final Widget? trailing;

  /// Buttons under the text (Approve, Decline).
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final r = request;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final title = showName ? r.name : (r.type?.name ?? 'Leave');
    final when = [
      leaveDates(r.start, r.end, today: today),
      workingDaysText(r.workingDays),
      ?r.half?.label,
      if (showName && r.type != null) r.type!.name,
    ].join(' · ');
    final decided = switch (r.status) {
      LeaveStatus.approved || LeaveStatus.declined
          when r.decidedBy.isNotEmpty =>
        '${r.status.label} by ${r.decidedBy}'
            '${r.decisionNote.isEmpty ? '' : ': ${r.decisionNote}'}',
      _ => null,
    };
    final side = <Widget>[
      if (showStatus)
        StatusPill(r.status.label, tone: leaveStatusTone(r.status)),
      ?trailing,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LeaveTypeIcon(r.type),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(when, style: muted),
                if (r.note.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '“${r.note}”',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textSecondary,
                    ),
                  ),
                ],
                if (decided != null) ...[
                  const SizedBox(height: 4),
                  Text(decided, style: muted),
                ],
                if (extra != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    extra!,
                    style: muted?.copyWith(
                      color: extraWarn ? c.warningFg : null,
                      fontWeight: extraWarn ? FontWeight.w600 : null,
                    ),
                  ),
                ],
                if (also != null) ...[
                  const SizedBox(height: 4),
                  Text(also!, key: const ValueKey('leave-also'), style: muted),
                ],
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, children: actions),
                ],
              ],
            ),
          ),
          if (side.isNotEmpty) ...[
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, w) in side.indexed) ...[
                  if (i > 0) const SizedBox(height: 4),
                  w,
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
