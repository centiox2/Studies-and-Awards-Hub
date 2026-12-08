import '../../widgets/motion.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';
import '../../widgets/clarity.dart';

/// The small building blocks the Daily reports pages share: tags, rows in a
/// bordered list, summary tiles and filter pills.

/// A tag's background and text colour.
typedef TagColors = ({Color bg, Color fg});

TagColors negativeTag(ThemeData theme) => theme.brightness == Brightness.dark
    ? (bg: const Color(0xFF3A1B1E), fg: const Color(0xFFFFB4B4))
    : (bg: const Color(0xFFFDEDED), fg: const Color(0xFFA82020));

TagColors doingTag(ThemeData theme) => theme.brightness == Brightness.dark
    ? (bg: const Color(0xFF1B2A4A), fg: const Color(0xFFA9C3FF))
    : (bg: const Color(0xFFE6ECF7), fg: const Color(0xFF0B2E6B));

/// Waiting on someone: a calm violet, apart from Blocked's red.
TagColors waitingTag(ThemeData theme) => theme.brightness == Brightness.dark
    ? (bg: const Color(0xFF2A2342), fg: const Color(0xFFC4B5FD))
    : (bg: const Color(0xFFEFEBFB), fg: const Color(0xFF5B3FC4));

/// "Blocked: no bank statement" or "Waiting on the visa office"; empty
/// when neither (or no reason was given).
String reasonLine(ActivityReport t) {
  if (t.blocker.trim().isEmpty) return '';
  return switch (t.status) {
    ReportStatus.blocked => 'Blocked: ${t.blocker.trim()}',
    ReportStatus.waiting => 'Waiting on ${t.blocker.trim()}',
    _ => '',
  };
}

/// The colour of [reasonLine].
Color reasonColor(ActivityReport t, ThemeData theme) =>
    t.status == ReportStatus.waiting
    ? waitingTag(theme).fg
    : negativeTag(theme).fg;

TagColors statusTag(ReportStatus s, ThemeData theme) {
  final c = Clarity.of(theme);
  return switch (s) {
    ReportStatus.blocked => negativeTag(theme),
    ReportStatus.waiting => waitingTag(theme),
    ReportStatus.inProgress => doingTag(theme),
    ReportStatus.toDo => (bg: c.neutralBg, fg: c.neutralFg),
    ReportStatus.done => (bg: c.positiveBg, fg: c.positiveFg),
  };
}

TagColors reviewTag(ReviewState r, ThemeData theme) {
  final c = Clarity.of(theme);
  return switch (r) {
    ReviewState.submitted => (bg: c.warningBg, fg: c.warningFg),
    ReviewState.approved => (bg: c.positiveBg, fg: c.positiveFg),
    ReviewState.returned => negativeTag(theme),
    ReviewState.none => (bg: c.neutralBg, fg: c.neutralFg),
  };
}

/// "Waiting", "Approved", "Returned".
String reviewWord(ReviewState r) => switch (r) {
  ReviewState.submitted => 'Waiting',
  ReviewState.approved => 'Approved',
  ReviewState.returned => 'Returned',
  ReviewState.none => '',
};

/// A word on a tinted, slightly rounded tag. Always a word, so it never
/// relies on colour alone.
class StatusTag extends StatelessWidget {
  const StatusTag(
    this.text,
    this.colors, {
    super.key,
    this.minWidth = 76,
    this.menu = false,
  });

  /// The tag for where [task] is: its review once sent, else its status.
  factory StatusTag.of(ActivityReport task, ThemeData theme, {Key? key}) {
    if (task.pending && task.isSubmitted) {
      final c = Clarity.of(theme);
      return StatusTag('Not sent yet', (
        bg: c.warningBg,
        fg: c.warningFg,
      ), key: key);
    }
    return task.review == ReviewState.none
        ? StatusTag(task.status.label, statusTag(task.status, theme), key: key)
        : StatusTag(
            reviewWord(task.review),
            reviewTag(task.review, theme),
            key: key,
          );
  }

  final String text;
  final TagColors colors;
  final double minWidth;

  /// Opens a menu: a small arrow after the word.
  final bool menu;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      text,
      maxLines: 1,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontFamily: Dt.font,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: colors.fg,
        height: 1.3,
      ),
    );
    return Container(
      constraints: BoxConstraints(minWidth: minWidth),
      // The same size and type as the app's status pills.
      padding: EdgeInsets.fromLTRB(8, 3, menu ? 2 : 8, 3),
      decoration: BoxDecoration(
        color: colors.bg,
        borderRadius: BorderRadius.circular(Dt.rTag),
      ),
      child: menu
          ? Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(child: label),
                Icon(Icons.arrow_drop_down, size: 16, color: colors.fg),
              ],
            )
          : label,
    );
  }
}

/// Urgency as signal bars, the same everywhere a task shows: one bar for
/// low, two for normal, three for high (amber) and urgent (red). With a
/// tooltip, and read out, unless a word beside it already says it.
class UrgencyIcon extends StatelessWidget {
  const UrgencyIcon(this.u, {super.key, this.size = 16, this.labelled = true});

  final TaskUrgency u;
  final double size;

  /// False where the urgency's name is written beside it (a menu item).
  final bool labelled;

  static (IconData, Color) look(TaskUrgency u, Clarity c) => switch (u) {
    TaskUrgency.low => (Icons.signal_cellular_alt_1_bar, c.textMuted),
    TaskUrgency.normal => (Icons.signal_cellular_alt_2_bar, c.textMuted),
    TaskUrgency.high => (Icons.signal_cellular_alt, c.warningFg),
    TaskUrgency.urgent => (Icons.signal_cellular_alt, c.negativeFg),
  };

  @override
  Widget build(BuildContext context) {
    final (icon, color) = look(u, Clarity.of(Theme.of(context)));
    final mark = Icon(
      icon,
      size: size,
      color: color,
      semanticLabel: labelled ? '${u.label} urgency' : null,
    );
    return labelled
        ? Tooltip(message: '${u.label} urgency', child: mark)
        : ExcludeSemantics(child: mark);
  }
}

/// The urgency bars before a title, in line with its first line.
InlineSpan urgencyMark(TaskUrgency u) => WidgetSpan(
  alignment: PlaceholderAlignment.middle,
  child: Padding(
    padding: const EdgeInsets.only(right: 6),
    child: UrgencyIcon(u),
  ),
);

/// "High" or "Urgent" after a title, quietly. Nothing for normal and low.
InlineSpan? urgencySpan(TaskUrgency u, ThemeData theme) {
  if (u != TaskUrgency.high && u != TaskUrgency.urgent) return null;
  final c = Clarity.of(theme);
  return TextSpan(
    text: '  ${u.label}',
    style: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: u == TaskUrgency.urgent ? c.negativeFg : c.warningFg,
    ),
  );
}

final _short = DateFormat('EEE d MMM');
final _shortYear = DateFormat('EEE d MMM y');
final _time = DateFormat('HH:mm');

String _day(DateTime d, DateTime today) =>
    d.year == today.year ? _short.format(d) : _shortYear.format(d);

/// "Due today", "Due Fri 5 Dec" or "Overdue, Wed 2 Dec"; empty when there
/// is no due date or the task is finished.
String dueText(ActivityReport t, DateTime today) {
  final due = t.dueDate;
  if (due == null || !t.status.isOpen) return '';
  final at = t.dueMinute == null ? '' : ', ${dueTimeText(t.dueMinute!)}';
  if (t.isOverdue(today)) return 'Overdue, ${_day(due, today)}$at';
  if (t.isDueToday(today)) return 'Due today$at';
  if (due == today.add(const Duration(days: 1))) return 'Due tomorrow$at';
  return 'Due ${_day(due, today)}$at';
}

/// Minutes after midnight as "3 pm" or "9:30 am", as the due alerts say.
String dueTimeText(int minute) {
  final h = minute ~/ 60;
  final m = minute % 60;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  final half = h < 12 ? 'am' : 'pm';
  return m == 0 ? '$h12 $half' : '$h12:${m.toString().padLeft(2, '0')} $half';
}

/// "Sent 10:42", "Sent yesterday 15:05" or "Sent Wed 2 Dec".
String sentText(ActivityReport t, DateTime today) {
  final at = t.submittedAt;
  if (at == null) {
    final d = t.date;
    return d == null ? '' : 'Sent ${d == today ? 'today' : _day(d, today)}';
  }
  final day = DateTime(at.year, at.month, at.day);
  if (day == today) return 'Sent ${_time.format(at)}';
  if (day == today.subtract(const Duration(days: 1))) {
    return 'Sent yesterday ${_time.format(at)}';
  }
  return 'Sent ${_day(day, today)}';
}

/// "Visa lodgements: 3, Offers received: 1".
String countsText(ActivityReport t, Department? dept) => [
  for (final e in t.outputs.entries)
    if (e.value > 0)
      '${dept?.outputLabel(e.key) ?? e.key.replaceAll('_', ' ')}: ${e.value}',
].join(', ');

/// A heading over a list ("Your open tasks"), with something on the right.
class ReportHeading extends StatelessWidget {
  const ReportHeading(this.text, {super.key, this.trailing, this.subtitle});

  final String text;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(text, style: theme.textTheme.titleMedium),
        ),
        if (subtitle != null)
          Text(
            subtitle!,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
      ],
    );
    if (trailing == null) return title;
    return LayoutBuilder(
      builder: (context, box) {
        // Narrow or large text: what's on the right goes underneath.
        final big = MediaQuery.textScalerOf(context).scale(14) > 20;
        if (box.maxWidth < 420 || big) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [title, const SizedBox(height: 4), trailing!],
          );
        }
        return Row(
          children: [
            Expanded(child: title),
            const SizedBox(width: 12),
            trailing!,
          ],
        );
      },
    );
  }
}

/// A bordered card with its rows separated by hairlines.
class ReportList extends StatelessWidget {
  const ReportList({super.key, required this.children, this.empty});

  final List<Widget> children;

  /// Shown inside the card when there are no rows.
  final Widget? empty;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (children.isEmpty && empty != null) empty!,
            for (final (i, row) in children.indexed) ...[
              if (i > 0)
                Divider(height: 1, thickness: 1, color: c.borderSubtle),
              row,
            ],
          ],
        ),
      ),
    );
  }
}

/// Words in the middle of an empty list.
class ListEmpty extends StatelessWidget {
  const ListEmpty(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: Clarity.of(theme).textMuted,
        ),
      ),
    );
  }
}

/// From this width a row's buttons sit beside its title.
const double rowWide = 560;

/// One task in a list: a tag or tick box, the title (with its urgency), a
/// line about it, and its buttons. Tapping it opens the task.
class ReportRow extends StatelessWidget {
  const ReportRow({
    super.key,
    required this.title,
    this.leading,
    this.urgency,
    this.meta = const [],
    this.metaColor,
    this.notes = const [],
    this.actions = const [],
    this.below,
    this.onTap,
    this.tapKey,
    this.focusNode,
  });

  final Widget? leading;
  final String title;

  /// A task's urgency, shown as bars before the title (none for rows
  /// that aren't tasks, such as a department).
  final TaskUrgency? urgency;

  /// Joined with " · " under the title.
  final List<String> meta;

  /// For the meta line (red when overdue).
  final Color? metaColor;

  /// More lines under the meta (a reviewer's comment, the details).
  final List<Widget> notes;
  final List<Widget> actions;

  /// Under the whole row (a reason or comment being typed).
  final Widget? below;
  final VoidCallback? onTap;

  /// The key on the tappable part.
  final Key? tapKey;

  /// For moving between rows with the arrow keys.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final metaLine = [
      for (final m in meta)
        if (m.isNotEmpty) m,
    ].join(' · ');
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              if (urgency case final u?) urgencyMark(u),
              TextSpan(text: title),
              if (urgency case final u?) ?urgencySpan(u, theme),
            ],
          ),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyLarge?.copyWith(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
        if (metaLine.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            metaLine,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 13,
              color: metaColor ?? c.textMuted,
              height: 1.35,
            ),
          ),
        ],
        ...notes,
      ],
    );
    return FadeSlideIn(
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= rowWide;
          final head = Row(
            crossAxisAlignment: wide
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 12)],
              Expanded(child: text),
              if (wide)
                for (final a in actions) ...[const SizedBox(width: 8), a],
            ],
          );
          return InkWell(
            key: tapKey,
            focusNode: focusNode,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  head,
                  if (!wide && actions.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: actions,
                    ),
                  ],
                  if (below != null) ...[const SizedBox(height: 10), below!],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A figure as on the app's other pages: the word, then the number.
class SummaryTile extends StatelessWidget {
  const SummaryTile(
    this.value,
    this.label, {
    super.key,
    this.onTap,
    this.color,
  });

  final int value;
  final String label;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => KpiCard(
    label: label,
    value: '$value',
    valueColor: value == 0 ? null : color,
    onTap: onTap,
  );
}

/// Tiles in equal columns; two to a row on narrow screens.
class SummaryRow extends StatelessWidget {
  const SummaryRow({super.key, required this.tiles});
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final big = MediaQuery.textScalerOf(context).scale(14) > 18;
      final cols = box.maxWidth >= 560 && !big
          ? tiles.length
          : box.maxWidth >= 360
          ? (tiles.length == 5 ? 3 : 2)
          : 2;
      final w = (box.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final t in tiles) SizedBox(width: w, child: t)],
      );
    },
  );
}

/// A filter chip, as elsewhere in the app; the chosen one is tinted.
class FilterPill extends StatelessWidget {
  const FilterPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.avatar,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Before the label (the urgency bars on urgency choices).
  final Widget? avatar;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    // The app's filter chips: the chosen one tinted in the accent.
    avatar: avatar,
    label: Text(label),
    selected: selected,
    showCheckmark: false,
    onSelected: (_) => onTap(),
  );
}

/// Filter pills in a row that wraps.
class FilterPills<T> extends StatelessWidget {
  const FilterPills({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.keyPrefix,
  });

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onChanged;

  /// Each pill's key is "[keyPrefix]-[value's name]".
  final String? keyPrefix;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final (value, label) in options)
        FilterPill(
          key: keyPrefix == null
              ? null
              : ValueKey('$keyPrefix-${value is Enum ? value.name : '$value'}'),
          label: label,
          selected: value == selected,
          onTap: () => onChanged(value),
        ),
    ],
  );
}

/// An outlined button in the red of returning and deleting.
ButtonStyle dangerOutline(ThemeData theme) {
  final fg = negativeTag(theme).fg;
  return OutlinedButton.styleFrom(
    foregroundColor: fg,
    side: BorderSide(color: Clarity.of(theme).negativeFg),
  );
}

/// A count with − and + buttons, and a box to type it.
class CountStepper extends StatefulWidget {
  const CountStepper({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  final bool enabled;

  @override
  State<CountStepper> createState() => _CountStepperState();
}

class _CountStepperState extends State<CountStepper> {
  late final _text = TextEditingController(
    text: widget.value == 0 ? '' : '${widget.value}',
  );

  @override
  void didUpdateWidget(CountStepper old) {
    super.didUpdateWidget(old);
    final shown = int.tryParse(_text.text) ?? 0;
    if (shown != widget.value) {
      _text.text = widget.value == 0 ? '' : '${widget.value}';
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _set(int v) {
    final next = v.clamp(0, 99999);
    _text.text = next == 0 ? '' : '$next';
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        Expanded(child: Text(widget.label)),
        IconButton(
          tooltip: 'One less',
          visualDensity: VisualDensity.compact,
          onPressed: widget.enabled && widget.value > 0
              ? () => _set(widget.value - 1)
              : null,
          icon: const Icon(Icons.remove_circle_outline, size: 20),
        ),
        SizedBox(
          width: 64,
          child: TextField(
            controller: _text,
            enabled: widget.enabled,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(5),
            ],
            decoration: const InputDecoration(isDense: true, hintText: '0'),
            onChanged: (t) => widget.onChanged(int.tryParse(t) ?? 0),
          ),
        ),
        IconButton(
          tooltip: 'One more',
          visualDensity: VisualDensity.compact,
          onPressed: widget.enabled ? () => _set(widget.value + 1) : null,
          icon: const Icon(Icons.add_circle_outline, size: 20),
        ),
      ],
    ),
  );
}

/// Quick snooze choices from [today]: tomorrow, next Monday (unless that's
/// tomorrow) and a week from now.
List<(String, DateTime)> snoozeChoices(DateTime today) {
  DateTime plus(int n) => DateTime(today.year, today.month, today.day + n);
  final toMonday = (DateTime.monday - today.weekday + 7) % 7;
  return [
    ('Tomorrow', plus(1)),
    if (toMonday > 1) ('Next Monday', plus(toMonday)),
    ('In a week', plus(7)),
  ];
}

/// "Mon 14 Dec" (with the year when it isn't this one).
String snoozeDayText(DateTime day, DateTime? today) => DateFormat(
  day.year == (today ?? DateTime.now()).year ? 'EEE d MMM' : 'EEE d MMM y',
).format(day);

/// A day to snooze until: after [today], within a year; null if cancelled.
Future<DateTime?> pickSnoozeDay(BuildContext context, DateTime today) =>
    showDatePicker(
      context: context,
      helpText: 'Snooze until',
      initialDate: DateTime(today.year, today.month, today.day + 1),
      firstDate: DateTime(today.year, today.month, today.day + 1),
      lastDate: DateTime(today.year + 1, today.month, today.day),
    );
