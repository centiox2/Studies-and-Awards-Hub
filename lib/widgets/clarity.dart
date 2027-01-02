import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../state/app_state.dart';
import 'app_layout.dart';
import 'card_board.dart';
import 'motion.dart';
import 'sliding_mark.dart';
import 'parts/buttons.dart';
import 'parts/messages.dart';
import 'parts/people.dart' show personLetters;
import 'parts/tags.dart';

/// Clarity building blocks (see the design kit): page header, KPI cards,
/// status pills, meters, notices and list rows. Colours always come from
/// the tokens, so dark mode works by itself.

/// The page's side padding: 32, or 16 on phones.
double clarityHPad(BuildContext context) =>
    MediaQuery.sizeOf(context).width < 640 ? 16.0 : 32.0;

/// What's above a page's tabs: as little on phones as over the tabs that
/// stay put, so they're at one height on every page.
double clarityTop(BuildContext context) =>
    MediaQuery.sizeOf(context).width < 600 ? 4.0 : 16.0;

/// Page padding: 24 top, 32 sides (16 on phones).
EdgeInsets clarityPagePadding(double width) => width < 640
    ? const EdgeInsets.fromLTRB(16, 16, 16, 32)
    : const EdgeInsets.fromLTRB(32, 24, 32, 40);

/// A page's header: the title, optional context and a
/// toolbar with at most one primary button. Wraps on narrow screens.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
  });

  final String title;

  /// Muted metadata under the title, usually today's date.
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final phone = MediaQuery.sizeOf(context).width < 640;
    final titleText = Semantics(
      header: true,
      child: Text(
        title,
        style: theme.textTheme.headlineMedium?.copyWith(
          fontSize: phone ? 22 : 24,
        ),
      ),
    );
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title.contains(' '))
          titleText
        else
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: titleText,
          ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(
            subtitle!,
            // Beside buttons one line, so the page under it starts at the
            // same height whichever buttons there are.
            maxLines: actions.isEmpty || phone ? null : 1,
            overflow: actions.isEmpty || phone ? null : TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      ],
    );
    if (actions.isEmpty) return heading;
    return LayoutBuilder(
      builder: (context, constraints) {
        final toolbar = Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: actions,
        );
        // Use the space available beside the sidebar, not the window width.
        // Phones (and large text): the actions on a row of their own.
        if (constraints.maxWidth < 520 ||
            MediaQuery.textScalerOf(context).scale(14) > 18) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [heading, const SizedBox(height: 12), toolbar],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: heading),
            const SizedBox(width: 24),
            // The actions take what they need (up to 60%), so the title
            // keeps its one line.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * .6),
              child: toolbar,
            ),
          ],
        );
      },
    );
  }
}

/// A bordered Clarity surface, optionally with a keyboard-accessible action.
class ClarityCard extends StatelessWidget {
  const ClarityCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
    this.color,
    this.borderColor,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Color? borderColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final radius = BorderRadius.circular(Dt.rMd);
    // A cell of a grouped grid (phones): the group draws the card.
    if (KpiGroupCell.of(context)) {
      final body = Padding(padding: padding, child: child);
      return onTap == null ? body : InkWell(onTap: onTap, child: body);
    }
    if (onTap != null) {
      return _TapCard(
        color: color ?? c.surface,
        border: borderColor ?? c.border,
        hoverBorder: borderColor ?? c.borderStrong,
        onTap: onTap!,
        child: Padding(padding: padding, child: child),
      );
    }
    return Container(
      clipBehavior: Clip.antiAlias,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? c.surface,
        border: Border.all(color: borderColor ?? c.border),
        borderRadius: radius,
        boxShadow: c.shadowCard,
      ),
      child: child,
    );
  }
}

/// A card that opens something: its edge firms up under the pointer.
class _TapCard extends StatefulWidget {
  const _TapCard({
    required this.color,
    required this.border,
    required this.hoverBorder,
    required this.onTap,
    required this.child,
  });

  final Color color;
  final Color border;
  final Color hoverBorder;
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_TapCard> createState() => _TapCardState();
}

class _TapCardState extends State<_TapCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(Dt.rMd);
    return AnimatedContainer(
      duration: Motion.of(context, Motion.fast),
      curve: Motion.curve,
      decoration: BoxDecoration(
        color: widget.color,
        borderRadius: radius,
        border: Border.all(color: _hover ? widget.hoverBorder : widget.border),
        boxShadow: context.clarity.shadowCard,
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: radius,
          onTap: widget.onTap,
          onHover: (h) => setState(() => _hover = h),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Which way a KPI moved.
enum DeltaTone { down, up, neutral }

/// A headline number: label → big number + unit → a delta or fact line.
class KpiCard extends StatelessWidget {
  const KpiCard({
    super.key,
    required this.label,
    required this.value,
    this.unit,
    this.caption,
    this.markerColor,
    this.tone = DeltaTone.neutral,
    this.onTap,
    this.valueColor,
  });

  final String label;
  final String value;

  /// Small text after the number ("this week", "8.5 / day").
  final String? unit;

  /// The line below ("↓ 6 (33%) vs last week", "November 2026").
  final String? caption;

  /// Identifies the matching series in the chart.
  final Color? markerColor;
  final DeltaTone tone;
  final VoidCallback? onTap;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    // Phones: tighter cards and a smaller number, so two fit side by side
    // without the words wrapping into tall boxes.
    final phone = MediaQuery.sizeOf(context).width < 600;
    return ClarityCard(
      onTap: onTap,
      padding: phone
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
          : const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (markerColor case final color?) ...[
                MeaningDot(color, size: 8),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: phone ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: AnimatedValueText(
                    value,
                    style: Dt.tab(
                      phone
                          ? theme.textTheme.headlineMedium!
                          : theme.textTheme.displaySmall!,
                    ).copyWith(color: valueColor),
                  ),
                ),
              ),
              if (unit != null) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    unit!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: c.textMuted,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (caption != null) ...[
            const SizedBox(height: 6),
            Text(
              caption!,
              maxLines: phone ? 2 : 3,
              overflow: TextOverflow.ellipsis,
              // Grey whichever way it went: the arrow says that, and fewer
              // isn't a mistake.
              style: Dt.tab(theme.textTheme.bodySmall!),
            ),
          ],
        ],
      ),
    );
  }
}

/// A row of KPI cards that wraps by itself: each at least [minWidth] wide.
///
/// With [orderKey], the cards can be rearranged by dragging (press and hold
/// on a phone or tablet); the order is remembered on this device. A card is
/// known by its label (or its key), so cards a profile doesn't see keep
/// their place.
class KpiGrid extends ConsumerStatefulWidget {
  const KpiGrid({
    super.key,
    required this.children,
    this.minWidth = 190,
    this.orderKey,
    this.columns,
    this.ids,
    this.grouped,
  });

  final List<Widget> children;
  final double minWidth;

  /// Figures ([KpiCard]s) are cells of one card, with soft lines between
  /// them, not a box for each. Cards of another kind can be so too: they
  /// say it here and draw themselves flat ([KpiGroupCell.of]).
  final bool? grouped;
  final String? orderKey;

  /// A fixed number per row, even when there are fewer cards (else as
  /// many as [minWidth] allows, stretched to fill the row).
  final int? columns;

  /// Names for the cards, in order (else their labels or keys).
  final List<String>? ids;

  @override
  ConsumerState<KpiGrid> createState() => _KpiGridState();
}

class _KpiGridState extends ConsumerState<KpiGrid> {
  String? _over;

  static String _idOf(Widget w, int i) => switch (w) {
    KpiCard(:final label) => label,
    Widget(key: ValueKey<String>(:final value)) => value,
    _ => '#$i',
  };

  String get _pref => 'cards.${widget.orderKey}';

  List<String> _saved() {
    final raw = ref.read(uiPrefProvider).get(_pref);
    return raw == null || raw.isEmpty ? const [] : raw.split('\u0001');
  }

  /// [ids] in the saved order; new ones keep their place among the rest.
  List<String> _ordered(List<String> ids) {
    final saved = [
      for (final id in _saved())
        if (ids.contains(id)) id,
    ];
    if (saved.isEmpty) return ids;
    final out = [...saved];
    for (final (i, id) in ids.indexed) {
      if (!out.contains(id)) out.insert(i.clamp(0, out.length), id);
    }
    return out;
  }

  void _move(List<String> order, String from, String to) {
    final next = [...order]..remove(from);
    final at = next.indexOf(to);
    // Dropped on a later card: it goes after it; on an earlier one, before.
    final after = order.indexOf(from) < order.indexOf(to);
    next.insert(after ? at + 1 : at, from);
    ref.read(uiPrefProvider).set(_pref, next.join('\u0001'));
    setState(() => _over = null);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(cardOrderVersionProvider);
    final c = context.clarity;
    // Two cards with the same label each keep a place: a repeat gets
    // "#n" added rather than replacing the first.
    final byId = <String, Widget>{};
    for (final (i, w) in widget.children.indexed) {
      var id = widget.ids != null && i < widget.ids!.length
          ? widget.ids![i]
          : _idOf(w, i);
      if (byId.containsKey(id)) id = '$id#$i';
      byId[id] = w;
    }
    final order = widget.orderKey == null
        ? byId.keys.toList()
        : _ordered(byId.keys.toList());
    final touch = touchLayout(context);

    return LayoutBuilder(
      builder: (context, box) {
        const gap = Dt.gap;
        final n = order.length;
        // A fixed column count is kept even with fewer cards, so grids
        // stacked on one page give every card the same width.
        final capacity = widget.columns != null
            ? widget.columns!.clamp(1, 12)
            : ((box.maxWidth + gap) / (widget.minWidth + gap)).floor().clamp(
                1,
                n == 0 ? 1 : n,
              );
        final cols = widget.columns == null && n == 4 && capacity == 3
            ? 2
            : capacity;
        final w = (box.maxWidth - gap * (cols - 1)) / cols;

        Widget cell(String id, double width) {
          // The cards arrive one after another, in reading order.
          final child = FadeSlideIn(index: order.indexOf(id), child: byId[id]!);
          if (widget.orderKey == null) return child;
          final drag = holdToMove(
            id: id,
            width: width,
            touch: touch,
            child: child,
          );
          return DragTarget<String>(
            onWillAcceptWithDetails: (d) {
              if (d.data == id) return false;
              if (_over != id) setState(() => _over = id);
              return true;
            },
            onLeave: (_) {
              if (_over == id) setState(() => _over = null);
            },
            onAcceptWithDetails: (d) => _move(order, d.data, id),
            builder: (context, candidates, _) => DecoratedBox(
              key: ValueKey('kpi-slot-$id'),
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Dt.rMd),
                border: candidates.isEmpty
                    ? null
                    : Border.all(color: c.accent, width: 2),
              ),
              child: drag,
            ),
          );
        }

        final figures = widget.children.every((w) => w is KpiCard);
        final grouped =
            n > 1 &&
            (figures ? widget.grouped != false : widget.grouped == true);
        if (grouped) {
          final line = BorderSide(color: c.borderSubtle);
          final cells = <Widget>[];
          for (var i = 0; i < n; i += cols) {
            final row = order.sublist(i, (i + cols).clamp(0, n));
            final top = i == 0 ? BorderSide.none : line;
            // One row fills the card, as does the odd one of two; more keep their
            // columns under those above.
            final places = cols == 2 || n < cols ? row.length : cols;
            cells.add(
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (j, id) in row.indexed)
                      Expanded(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border(
                              top: top,
                              left: j == 0 ? BorderSide.none : line,
                            ),
                          ),
                          child: cell(id, box.maxWidth / places),
                        ),
                      ),
                    if (places > row.length)
                      Expanded(
                        flex: places - row.length,
                        child: DecoratedBox(
                          decoration: BoxDecoration(border: Border(top: top)),
                        ),
                      ),
                  ],
                ),
              ),
            );
          }
          return Container(
            key: const ValueKey('kpi-group'),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: c.surface,
              border: Border.all(color: c.border),
              borderRadius: BorderRadius.circular(Dt.rMd),
              boxShadow: c.shadowCard,
            ),
            child: KpiGroupCell(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: cells,
              ),
            ),
          );
        }
        final rows = <Widget>[];
        for (var i = 0; i < n; i += cols) {
          final row = order.sublist(i, (i + cols).clamp(0, n));
          // Two to a row and one left over: it takes the whole row rather
          // than leaving a hole beside it.
          if (cols == 2 && row.length == 1) {
            rows.add(cell(row.single, box.maxWidth));
            continue;
          }
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (j, id) in row.indexed) ...[
                    if (j > 0) const SizedBox(width: gap),
                    SizedBox(width: w, child: cell(id, w)),
                  ],
                ],
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, r) in rows.indexed) ...[
              if (i > 0) const SizedBox(height: gap),
              r,
            ],
          ],
        );
      },
    );
  }
}

/// Inside a grouped [KpiGrid]: a card draws itself flat, the group being
/// its card.
class KpiGroupCell extends InheritedWidget {
  const KpiGroupCell({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<KpiGroupCell>() != null;

  @override
  bool updateShouldNotify(KpiGroupCell oldWidget) => false;
}

/// Main content left (2fr), supporting cards right (1fr) when there's room
/// (1180px of page); one column otherwise.
class MainAndSide extends StatelessWidget {
  const MainAndSide({
    super.key,
    required this.main,
    required this.side,
    this.breakpoint = 1000,
  });

  final Widget main;
  final List<Widget> side;

  /// Content width from which the two columns sit side by side.
  final double breakpoint;

  @override
  Widget build(BuildContext context) {
    Widget stack(List<Widget> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, w) in items.indexed) ...[
          if (i > 0) const SizedBox(height: Dt.gap),
          w,
        ],
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < breakpoint) return stack([main, ...side]);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 2, child: main),
            const SizedBox(width: Dt.gap),
            Expanded(child: stack(side)),
          ],
        );
      },
    );
  }
}

/// How a status reads.
enum PillTone {
  positive(Tone.green),
  warning(Tone.amber),
  neutral(Tone.neutral),
  negative(Tone.red),
  accent(Tone.blue);

  const PillTone(this.tone);
  final Tone tone;
}

/// A status, spelled out: "Entered", "Due today", "Upcoming".
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, this.tone = PillTone.neutral});

  final String label;
  final PillTone tone;

  @override
  Widget build(BuildContext context) => AppTag(label, tone: tone.tone);
}

/// A status with an icon ("Synced 08:27"). Good news is the words alone.
class StatusChip extends StatelessWidget {
  const StatusChip({
    super.key,
    required this.label,
    required this.icon,
    this.tone = PillTone.positive,
  });

  final String label;
  final IconData icon;
  final PillTone tone;

  @override
  Widget build(BuildContext context) => AppTag(
    label,
    tone: tone.tone,
    icon: tone == PillTone.positive ? null : icon,
  );
}

/// A label and number with a 6px bar under it (width = value ÷ highest).
/// One person's new (green) and existing (blue) clients as a single bar,
/// scaled to [max]; a tap opens their record.
class SplitMeter extends StatelessWidget {
  const SplitMeter({
    super.key,
    required this.label,
    required this.newCount,
    required this.existingCount,
    required this.max,
    this.onTap,
  });

  final String label;
  final int newCount;
  final int existingCount;
  final int max;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final total = newCount + existingCount;
    final share = max <= 0 ? 0.0 : (total / max).clamp(0, 1).toDouble();
    final body = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: onTap == null ? null : c.text,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$newCount',
                style: Dt.tab(theme.textTheme.bodySmall!)
                    .copyWith(color: c.seriesNew, fontWeight: FontWeight.w600),
              ),
              Text(
                ' · ',
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
              Text(
                '$existingCount',
                style: Dt.tab(theme.textTheme.bodySmall!).copyWith(
                  color: c.seriesExisting,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(
                width: 36,
                child: Text(
                  '$total',
                  textAlign: TextAlign.right,
                  style: Dt.tab(theme.textTheme.bodyMedium!)
                      .copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(Dt.rMark),
            child: SizedBox(
              height: 6,
              child: Stack(
                children: [
                  Positioned.fill(child: ColoredBox(color: c.track)),
                  FractionallySizedBox(
                    widthFactor: share,
                    heightFactor: 1,
                    child: total == 0
                        ? const SizedBox.shrink()
                        : Row(
                            // Childless boxes take no height unless
                            // stretched: without this the bar is empty.
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (newCount > 0)
                                Expanded(
                                  flex: newCount,
                                  child: ColoredBox(color: c.seriesNew),
                                ),
                              if (existingCount > 0)
                                Expanded(
                                  flex: existingCount,
                                  child: ColoredBox(color: c.seriesExisting),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return body;
    return Semantics(
      button: true,
      label: '$label: $newCount new, $existingCount existing',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Dt.rSm),
        child: body,
      ),
    );
  }
}

class Meter extends StatelessWidget {
  const Meter({
    super.key,
    required this.label,
    required this.value,
    required this.max,
    this.valueLabel,
    this.color,
  });

  final String label;
  final num value;
  final num max;
  final String? valueLabel;
  final Color? color;

  @override
  Widget build(BuildContext context) => ProgressLine(
    label,
    value: value,
    of: max,
    says: valueLabel ?? '$value',
    color: color,
  );
}

/// Something the person must act on: a calm amber notice, a title, one
/// sentence, and what to do. One per screen at most.
class NoticeBox extends StatelessWidget {
  const NoticeBox({
    super.key,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => AppNote(
    title: title,
    text: message,
    tone: Tone.amber,
    action: actionLabel == null
        ? null
        : AppButton(actionLabel!, size: ButtonSize.small, onPressed: onAction),
  );
}

/// Label left, bold number right; rows divided by a subtle line.
class ListRows extends StatelessWidget {
  const ListRows({super.key, required this.rows});

  /// (label, caption or null, value, onTap or null)
  final List<(String, String?, String, VoidCallback?)> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, (label, caption, value, onTap)) in rows.indexed)
          InkWell(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                border: i == 0
                    ? null
                    : Border(top: BorderSide(color: c.borderSubtle)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        text: label,
                        children: [
                          if (caption != null)
                            TextSpan(
                              text: ' · $caption',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: c.textMuted,
                              ),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    value,
                    style: Dt.tab(theme.textTheme.bodyMedium!)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// "↓ 6 (33%) vs last week" / "↑ 3 (12%) vs last week" / "Same as last
/// week" — and which way it went.
(String, DeltaTone) deltaVsLast(
  int now,
  int before, {
  String vs = 'last week',
}) {
  if (before == 0 && now == 0) return ('Same as $vs', DeltaTone.neutral);
  final diff = now - before;
  if (diff == 0) return ('Same as $vs', DeltaTone.neutral);
  final pct = before == 0 ? null : (diff.abs() * 100 / before).round();
  final arrow = diff < 0 ? '↓' : '↑';
  return (
    '$arrow ${diff.abs()}${pct == null ? '' : ' ($pct%)'} vs $vs',
    diff < 0 ? DeltaTone.down : DeltaTone.up,
  );
}

/// The parts of a page as tabs ("Day · All transactions · Insights"): the
/// open one's word at full strength with a line in the accent under it, on
/// a soft rule. The letters keep their weight, so nothing shifts. Scrolls
/// sideways if the tabs don't fit.
class UnderlineTabs<T> extends StatefulWidget {
  const UnderlineTabs({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onChanged,
    this.trailing,
    this.stackTrailingOnNarrow = false,
    this.wrapTabs = false,
    this.badges = const {},
    this.keys = const {},
    this.cameFrom,
  });

  /// The one open on the page before, with this same row: the line slides
  /// here from it.
  final T? cameFrom;

  /// A count or a short note after a tab's label: (text, strong). Strong
  /// ones ("2 to review") are tinted; others are a quiet number.
  final Map<T, (String, bool)> badges;

  /// A key for a tab, where its label isn't enough (null: `tab-label`).
  final Map<T, Key> keys;

  /// (value, label) for each tab.
  final List<(T, String)> tabs;
  final T selected;
  final ValueChanged<T> onChanged;

  /// Something on the right of the tab row (a status line, a button).
  final Widget? trailing;

  /// Long action groups use their own row when the available width is small.
  final bool stackTrailingOnNarrow;
  final bool wrapTabs;

  @override
  State<UnderlineTabs<T>> createState() => _UnderlineTabsState<T>();
}

class _UnderlineTabsState<T> extends State<UnderlineTabs<T>> {
  /// Where each tab is, for the line under the open one. By what it is, not
  /// by its place: a tab that comes or goes doesn't move the others'.
  final _places = <T, GlobalKey>{};

  @override
  Widget build(BuildContext context) {
    // Phones: the count alone; the words are for wider rows.
    final short = MediaQuery.sizeOf(context).width < 600;
    final c = context.clarity;
    final UnderlineTabs(
      :tabs,
      :selected,
      :onChanged,
      :trailing,
      :stackTrailingOnNarrow,
      :wrapTabs,
      :badges,
      :cameFrom,
    ) = widget;
    final keys = [
      for (final (value, _) in tabs) _places.putIfAbsent(value, GlobalKey.new),
    ];
    final at = tabs.indexWhere((t) => t.$1 == selected);
    final buttons = [
      for (final (i, (value, label)) in tabs.indexed)
        Semantics(
          selected: value == selected,
          button: true,
          child: _Tab(
            place: keys[i],
            key: widget.keys[value] ?? ValueKey('tab-$label'),
            label: label,
            count: short
                ? badges[value]?.$1.split(' ').first
                : badges[value]?.$1,
            on: value == selected,
            onTap: () => onChanged(value),
          ),
        ),
    ];
    // Inside what scrolls sideways, so the line goes with its tab.
    Widget marked(Widget row) => SlidingMark(
      keys: keys,
      selected: at,
      cameFrom: cameFrom == null
          ? null
          : switch (tabs.indexWhere((t) => t.$1 == cameFrom)) {
              -1 => null,
              final i => i,
            },
      paint: (canvas, tab) => canvas.drawRect(
        Rect.fromLTRB(tab.left, tab.bottom - 2, tab.right, tab.bottom),
        Paint()..color = c.accent,
      ),
      child: row,
    );
    final row = wrapTabs
        ? marked(Wrap(children: buttons))
        : _TabRow(selected: at, wrap: marked, children: buttons);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.borderSubtle)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (stackTrailingOnNarrow &&
              trailing != null &&
              constraints.maxWidth < 900) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                row,
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: trailing,
                  ),
                ),
              ],
            );
          }
          if (trailing == null) {
            return Align(alignment: Alignment.bottomLeft, child: row);
          }
          return _TabsWithTools(
            tabs: row,
            tools: trailing,
            // Phones' tools are as tall as the tabs: with more under them
            // the row was lower here than on pages without any.
            below: AppLayout.sidebar(context) ? 8 : 0,
          );
        },
      ),
    );
  }
}

/// One tab: its word, and a count in a grey pill.
class _Tab extends StatefulWidget {
  const _Tab({
    super.key,
    required this.label,
    required this.on,
    required this.onTap,
    this.count,
    this.place,
  });

  /// On the part of it the line goes under.
  final GlobalKey? place;
  final String label;
  final String? count;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final sizes = context.sizes;
    final style = sizes.isTouch ? AppText.buttonTouch : AppText.label;
    // Phones too, whose controls are still a computer's elsewhere.
    final finger =
        sizes.isTouch ||
        switch (Theme.of(context).platform) {
          TargetPlatform.android || TargetPlatform.iOS => true,
          _ => false,
        };
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 20),
      child: InkWell(
        onTap: widget.onTap,
        onHover: (h) => setState(() => _over = h),
        hoverColor: Colors.transparent,
        borderRadius: BorderRadius.circular(Dt.rTag),
        child: Container(
          key: widget.place,
          constraints: BoxConstraints(minHeight: finger ? 48 : 36),
          alignment: Alignment.center,
          // (2 more at the foot: the line the row draws there.)
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style.copyWith(
                    color: widget.on || _over ? c.text : c.textMuted,
                  ),
                ),
              ),
              if (widget.count case final count?) ...[
                const SizedBox(width: Dt.s6),
                Container(
                  constraints: const BoxConstraints(minWidth: 18),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: c.neutralBg,
                    borderRadius: BorderRadius.circular(Dt.rPill),
                  ),
                  child: Text(
                    count,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: Dt.tab(
                      AppText.smallest,
                    ).copyWith(fontWeight: FontWeight.w600, color: c.neutralFg),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Tabs that scroll sideways when they don't all fit, the open one in sight.
class _TabRow extends StatefulWidget {
  const _TabRow({
    required this.selected,
    required this.wrap,
    required this.children,
  });

  final int selected;

  /// Goes round the row, inside what scrolls.
  final Widget Function(Widget row) wrap;
  final List<Widget> children;

  @override
  State<_TabRow> createState() => _TabRowState();
}

class _TabRowState extends State<_TabRow> {
  /// Each tab's place, kept as the open one changes (its focus and ripple
  /// stay with it).
  final _keys = <int, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _reveal(Duration.zero);
  }

  @override
  void didUpdateWidget(_TabRow old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected ||
        old.children.length != widget.children.length) {
      _reveal(Motion.medium);
    }
  }

  void _reveal(Duration duration) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final tab = _keys[widget.selected]?.currentContext;
        if (!mounted || tab == null) return;
        // This row only: never the page it's on.
        final row = Scrollable.maybeOf(tab)?.position;
        final box = tab.findRenderObject();
        if (row == null || box == null || !box.attached) return;
        if (!row.hasContentDimensions || row.maxScrollExtent <= 0) return;
        row.ensureVisible(
          box,
          alignment: .5,
          duration: Motion.of(context, duration),
          curve: Motion.curve,
        );
      });

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: widget.wrap(
      Row(
        children: [
          for (final (i, tab) in widget.children.indexed)
            KeyedSubtree(key: _keys.putIfAbsent(i, GlobalKey.new), child: tab),
        ],
      ),
    ),
  );
}

enum _TabsSlot { tabs, tools }

/// The tabs with their tools on the right, bottoms lined up. When both
/// don't fit on one line (a tablet held upright), the tools go on a line of
/// their own above, so every tab stays whole and against the rule.
class _TabsWithTools
    extends SlottedMultiChildRenderObjectWidget<_TabsSlot, RenderBox> {
  const _TabsWithTools({
    required this.tabs,
    required this.tools,
    required this.below,
  });

  /// Under the tools, over the rule.
  final double below;

  final Widget tabs;
  final Widget tools;

  @override
  Iterable<_TabsSlot> get slots => _TabsSlot.values;

  @override
  Widget childForSlot(_TabsSlot slot) => switch (slot) {
    _TabsSlot.tabs => tabs,
    _TabsSlot.tools => tools,
  };

  @override
  _RenderTabsWithTools createRenderObject(BuildContext context) =>
      _RenderTabsWithTools(below);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderTabsWithTools renderObject,
  ) => renderObject.below = below;
}

class _RenderTabsWithTools extends RenderBox
    with SlottedContainerRenderObjectMixin<_TabsSlot, RenderBox> {
  _RenderTabsWithTools(this._below);

  static const _gap = 12.0;

  double _below;
  set below(double value) {
    if (value == _below) return;
    _below = value;
    markNeedsLayout();
  }

  RenderBox get _tabs => childForSlot(_TabsSlot.tabs)!;
  RenderBox get _tools => childForSlot(_TabsSlot.tools)!;

  Size _arrange(
    BoxConstraints constraints,
    ChildLayouter layout, {
    void Function(Offset tabs, Offset tools)? place,
  }) {
    final width = constraints.maxWidth;
    final tools = layout(_tools, BoxConstraints(maxWidth: width));
    // The tabs' own width, laid out with all the room they want (a tab can
    // hold a LayoutBuilder, which can't report intrinsic sizes).
    final natural = layout(_tabs, const BoxConstraints()).width;
    final fits = natural + _gap + tools.width <= width;
    if (fits) {
      final tabs = layout(
        _tabs,
        BoxConstraints(maxWidth: width - _gap - tools.width),
      );
      final height = constraints.constrainHeight(
        math.max(tabs.height, tools.height + _below),
      );
      place?.call(
        Offset(0, height - tabs.height),
        Offset(width - tools.width, height - _below - tools.height),
      );
      return constraints.constrain(Size(width, height));
    }
    final tabs = layout(_tabs, BoxConstraints(maxWidth: width));
    final top = tools.height + _below;
    place?.call(Offset(0, top), Offset(width - tools.width, 0));
    return constraints.constrain(Size(width, top + tabs.height));
  }

  @override
  void performLayout() {
    size = _arrange(
      constraints,
      ChildLayoutHelper.layoutChild,
      place: (tabs, tools) {
        (_tabs.parentData! as BoxParentData).offset = tabs;
        (_tools.parentData! as BoxParentData).offset = tools;
      },
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _arrange(constraints, ChildLayoutHelper.dryLayoutChild);

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _tabs.getMinIntrinsicWidth(height),
    _tools.getMinIntrinsicWidth(height),
  );

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _tabs.getMaxIntrinsicWidth(height) +
      _gap +
      _tools.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _tabs.getMinIntrinsicHeight(width) +
      _below +
      _tools.getMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _tabs.getMaxIntrinsicHeight(width) +
      _below +
      _tools.getMaxIntrinsicHeight(width);

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in [_tabs, _tools]) {
      context.paintChild(
        child,
        offset + (child.parentData! as BoxParentData).offset,
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [_tools, _tabs]) {
      final at = (child.parentData! as BoxParentData).offset;
      final hit = result.addWithPaintOffset(
        offset: at,
        position: position,
        hitTest: (result, local) => child.hitTest(result, position: local),
      );
      if (hit) return true;
    }
    return false;
  }
}

/// Two letters for an avatar: "Morgan" → "MO", "Admin" → "AD".
String initialsOf(String name) =>
    name.trim().isEmpty ? '' : personLetters(name);

/// A small "You" tag beside the signed-in person's own name.
class YouTag extends StatelessWidget {
  const YouTag({super.key});

  @override
  Widget build(BuildContext context) =>
      const AppTag('You', key: ValueKey('you-tag'), small: true);
}

/// A figure with a small label over it and a caption under.
class FigureStat extends StatelessWidget {
  const FigureStat({
    super.key,
    required this.label,
    required this.value,
    this.caption,
    this.tone = DeltaTone.neutral,
    this.large = false,
    this.valueColor,
  });
  final String label;
  final String value;
  final String? caption;
  final DeltaTone tone;

  /// The card's headline figure (KPI size) rather than a supporting one.
  final bool large;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: AnimatedValueText(
            value,
            style: Dt.tab(
              large
                  ? theme.textTheme.displaySmall!
                  : theme.textTheme.titleLarge!,
            ).copyWith(color: valueColor),
          ),
        ),
        if (caption != null)
          Text(
            caption!,
            maxLines: 2,
            style: Dt.tab(theme.textTheme.bodySmall!),
          ),
      ],
    );
  }
}
