import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../design/app_theme.dart';
import 'motion.dart';
import 'chart_tip.dart';
import '../l10n/words.dart';
import '../models/dates.dart';

/// Cards side by side, [perRow] to a row, all in a row as tall as the
/// tallest.
class EvenRows extends StatelessWidget {
  const EvenRows({
    super.key,
    required this.perRow,
    required this.children,
    this.gap = Dt.s12,
  });

  final int perRow;
  final List<Widget> children;
  final double gap;

  /// Two to a row and one left over: it takes the whole row.
  bool _alone(int i) => perRow == 2 && i == children.length - 1;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < children.length; i += perRow) ...[
        if (i > 0) SizedBox(height: gap),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = i; j < (_alone(i) ? i + 1 : i + perRow); j++) ...[
                if (j > i) SizedBox(width: gap),
                Expanded(
                  child: j < children.length
                      ? children[j]
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ),
      ],
    ],
  );
}

/// A card's look: the usual surface, or the calm amber tint used for AI
/// output and insights.
enum PanelTone { normal, notice }

/// A Clarity card with a header: title and an optional subtitle on
/// the left, a caption, legend or link on the right, flowing straight into
/// the content (no rule under it). The app's standard container.
class AppPanel extends StatelessWidget {
  const AppPanel({
    super.key,
    required this.title,
    this.icon,
    required this.child,
    this.subtitle,
    this.trailing,
    this.trailingWidget,
    this.compactHeader = false,
    this.tone = PanelTone.normal,
  });

  final String title;

  /// Kept for older call sites; Clarity card headers carry no icon.
  final IconData? icon;
  final Widget child;
  final String? subtitle;

  /// A short caption on the right ("9 of 15 active").
  final String? trailing;

  /// Header content on the right that isn't plain text (a legend, a link).
  final Widget? trailingWidget;

  /// Keep short headings and a single icon action on one row.
  final bool compactHeader;

  /// [PanelTone.notice]: on a calm amber tint.
  final PanelTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final notice = tone == PanelTone.notice;
    return FadeSlideIn(
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: notice ? c.noticeBg : c.surface,
          border: Border.all(color: notice ? c.noticeBorder : c.border),
          borderRadius: BorderRadius.circular(Dt.rMd),
          boxShadow: notice ? null : c.shadowCard,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                Dt.s20,
                compactHeader ? Dt.s12 : Dt.s16,
                compactHeader ? Dt.s12 : Dt.s20,
                0,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final heading = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        header: true,
                        child: TrText(
                          title,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        TrText(
                          subtitle!,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ],
                    ],
                  );
                  final details = Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (trailing != null)
                        Text(
                          trailing!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ?trailingWidget,
                    ],
                  );
                  if (compactHeader && trailing == null) {
                    return Row(
                      children: [
                        Expanded(child: heading),
                        if (trailingWidget != null) ...[
                          const SizedBox(width: 12),
                          // Shrinks rather than overflowing on a phone.
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: constraints.maxWidth * 0.6,
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: trailingWidget!,
                            ),
                          ),
                        ],
                      ],
                    );
                  }
                  // A count stays on the title's line; tools go under it.
                  final scaler = MediaQuery.textScalerOf(context);
                  final short =
                      trailingWidget == null &&
                      (trailing?.length ?? 0) <= 24 &&
                      constraints.maxWidth >= scaler.scale(240);
                  if (constraints.maxWidth < 440 && !compactHeader && !short) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        heading,
                        if (trailing != null || trailingWidget != null) ...[
                          const SizedBox(height: 8),
                          details,
                        ],
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: compactHeader
                        ? CrossAxisAlignment.center
                        : CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: heading),
                      if (trailing != null || trailingWidget != null) ...[
                        const SizedBox(width: 12),
                        Flexible(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: details,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
            child,
          ],
        ),
      ),
    );
  }
}

/// "● New  ● Existing" — always shown beside a two-series chart so the
/// series are never told apart by colour alone.
class NewExistingLegend extends StatelessWidget {
  const NewExistingLegend({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    Widget item(String label, Color color) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(Dt.rMark),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: c.textSecondary,
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      children: [item('New', c.seriesNew), item('Existing', c.seriesExisting)],
    );
  }
}

/// One day's numbers for [StackedDayChart].
class ChartDay {
  const ChartDay({
    required this.date,
    required this.newClients,
    required this.existingClients,
    this.offCount = 0,
    this.isHoliday = false,
  });

  final DateTime date;
  final int newClients;
  final int existingClients;
  final int offCount;
  final bool isHoliday;

  int get total => newClients + existingClients;
}

/// Clients per day as stacked bars: new (orange) at the bottom, existing
/// (blue) on top, 4px top corners, the day's total above each bar, a tidy
/// y-axis with gridlines every quarter. A day with nothing entered shows no
/// bar (not a zero bar). A tooltip carries the exact split.
class StackedDayChart extends StatelessWidget {
  const StackedDayChart({
    super.key,
    required this.days,
    this.height = 180,
    this.byWeek = false,
    this.columnDividers = false,
    this.padding = const EdgeInsets.fromLTRB(20, 20, 20, 12),
  });

  final List<ChartDay> days;

  /// Height of the plot area (bars), without the labels.
  final double height;
  final bool byWeek;

  /// A hairline between the columns (the Overview's week).
  final bool columnDividers;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final now = DateTime.now();
    final max = days.fold<int>(0, (m, d) => d.total > m ? d.total : m);
    // The tallest bar fills the plot; its total sits above it.
    final top = max <= 0 ? 1 : max;
    final dense = days.length > 7;
    const totalH = 20.0;
    final plotH = height;
    final dateFormat = DateFormat(byWeek ? 'd MMM' : 'EEE d');

    bool sameDay(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;

    final small = theme.textTheme.labelSmall!.copyWith(
      color: c.textMuted,
      fontWeight: FontWeight.w400,
      fontSize: dense ? 10.5 : 11,
    );

    Widget column(int index, ChartDay d) {
      final h = top == 0 ? 0.0 : plotH * d.total / top;
      final newH = d.total == 0 ? 0.0 : h * d.newClients / d.total;
      final exH = h - newH;
      final date = byWeek
          ? 'Week of ${dateFormat.format(d.date)}'
          : Dates.weekdayDayMonth.format(d.date);
      final tip = d.isHoliday
          ? '$date\nHoliday'
          : '$date\n'
                '${d.newClients} new · ${d.existingClients} existing'
                '${d.offCount > 0 ? '\n${d.offCount} staff off' : ''}';
      return Expanded(
        child: ChartTip(
          message: tip,
          child: LayoutBuilder(
            builder: (context, box) {
              final barW = (box.maxWidth * (dense ? 0.64 : 0.56)).clamp(
                4.0,
                40.0,
              );
              return Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (d.total > 0)
                    SizedBox(
                      height: totalH,
                      child: Text(
                        '${d.total}',
                        style: Dt.tab(theme.textTheme.labelSmall!).copyWith(
                          fontWeight: FontWeight.w600,
                          color: c.text,
                          fontSize: dense ? 10.5 : 12,
                        ),
                      ),
                    ),
                  if (d.total > 0)
                    GrowIn(
                      index: index,
                      child: ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(Dt.rTag),
                        ),
                        child: SizedBox(
                          width: barW,
                          child: Column(
                            children: [
                              if (exH > 0)
                                Container(height: exH, color: c.seriesExisting),
                              if (newH > 0)
                                Container(height: newH, color: c.seriesNew),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      );
    }

    // No value axis: each bar carries its own total. Faint guides at a
    // third and two thirds of the height, and, with [columnDividers], a
    // hairline between the days.
    return Semantics(
      label:
          'Clients per ${byWeek ? 'week' : 'day'}: '
          '${[for (final d in days)
            if (d.total > 0) '${dateFormat.format(d.date)} ${d.newClients} new and ${d.existingClients} existing'].join(', ')}',
      child: Padding(
        padding: padding,
        child: Column(
          children: [
            SizedBox(
              height: plotH + totalH,
              child: Stack(
                children: [
                  for (final q in const [1, 2])
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: plotH * q / 3,
                      child: Container(height: 1, color: c.gridline),
                    ),
                  if (columnDividers)
                    Row(
                      children: [
                        for (var i = 0; i < days.length; i++)
                          Expanded(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                border: Border(
                                  left: i == 0
                                      ? BorderSide.none
                                      : BorderSide(color: c.gridline),
                                ),
                              ),
                              child: const SizedBox.expand(),
                            ),
                          ),
                      ],
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(height: 1, color: c.borderStrong),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [for (final (i, d) in days.indexed) column(i, d)],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (final d in days)
                  Expanded(
                    child: Center(
                      child: Text(
                        dense ? '${d.date.day}' : dateFormat.format(d.date),
                        maxLines: 1,
                        style: small.copyWith(
                          fontWeight: sameDay(d.date, now)
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: sameDay(d.date, now) ? c.text : c.textMuted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
