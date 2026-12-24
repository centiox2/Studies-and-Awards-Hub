import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';

/// The icon of a kind of column.
IconData gridTypeIcon(GridType t) => switch (t) {
  GridType.text => Icons.short_text,
  GridType.longText => Icons.notes,
  GridType.number => Icons.tag,
  GridType.money => Icons.payments_outlined,
  GridType.date => Icons.calendar_today_outlined,
  GridType.datetime => Icons.schedule,
  GridType.checkbox => Icons.check_box_outlined,
  GridType.choice => Icons.arrow_drop_down_circle_outlined,
  GridType.choices => Icons.checklist,
  GridType.email => Icons.alternate_email,
  GridType.phone => Icons.phone_outlined,
  GridType.people => Icons.person_outline,
  GridType.files => Icons.attach_file,
  GridType.links => Icons.link,
};

/// An option exactly as Airtable shows it.
class GridTag extends StatelessWidget {
  const GridTag(this.choice, {super.key, this.wrap = false});
  final GridChoice choice;
  final bool wrap;

  static const textStyle = TextStyle(
    fontFamily: Dt.font,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.35,
  );

  /// The room at its left and right, together.
  static const sides = 18.0;

  @override
  Widget build(BuildContext context) {
    final (fill, text) = AirtableTags.exact(choice.color);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: sides / 2, vertical: 2),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(wrap ? 11 : 99),
      ),
      child: Text(
        choice.name.trim(),
        maxLines: wrap ? null : 1,
        overflow: wrap ? null : TextOverflow.ellipsis,
        style: textStyle.copyWith(color: text),
      ),
    );
  }
}

/// A record linked to, as Airtable shows it. [onOpen] opens it; [onRemove]
/// takes the link off.
class GridLinkChip extends StatelessWidget {
  const GridLinkChip(this.name, {super.key, this.onOpen, this.onRemove});
  final String name;
  final VoidCallback? onOpen;
  final VoidCallback? onRemove;

  static TextStyle textStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall!
          .copyWith(color: context.clarity.text, fontSize: 13, height: 1.35);

  /// The room at its left and right, together.
  static const sides = 14.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final dark = theme.brightness == Brightness.dark;
    final text = Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: textStyle(context),
    );
    final colour = dark ? const Color(0xFF2A3342) : const Color(0xFFE8EEF9);
    const shape = BorderRadius.all(Radius.circular(6));
    if (onOpen == null && onRemove == null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: sides / 2, vertical: 2),
        decoration: BoxDecoration(color: colour, borderRadius: shape),
        child: text,
      );
    }
    return Material(
      color: colour,
      borderRadius: shape,
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: InkWell(
              onTap: onOpen,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  10,
                  8,
                  onRemove == null ? 10 : 6,
                  8,
                ),
                child: text,
              ),
            ),
          ),
          if (onRemove case final remove?)
            Tooltip(
              message: 'Take this link off',
              child: InkWell(
                onTap: remove,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 9, 9, 9),
                  child: Icon(Icons.close, size: 15, color: c.textMuted),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// What a column is being used for, shown as Airtable does: a tint down the
/// whole column, and the button in that colour.
enum GridUse { filtered, grouped, sorted, colored, hidden }

/// The colour record [r] takes from its option in choice column [f].
Color? gridRowColor(GridField? f, GridRow r) => f == null || r[f] == null
    ? null
    : switch (GridWords.choicesOf(f, r[f]).firstOrNull) {
        final choice? => AirtableTags.exact(choice.color).$1,
        null => null,
      };

/// The colour of a button whose [use] is on.
Color gridUseFill(BuildContext context, GridUse use) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (use) {
    GridUse.filtered => Color(dark ? 0xFF1C3B20 : 0xFFCFF5D1),
    GridUse.grouped => Color(dark ? 0xFF332A57 : 0xFFE0DAFD),
    GridUse.sorted => Color(dark ? 0xFF4A2B1B : 0xFFFFE0CC),
    GridUse.colored => Color(dark ? 0xFF46370F : 0xFFFFEAB6),
    GridUse.hidden => Color(dark ? 0xFF17364A : 0xFFC4ECFF),
  };
}

/// The tint of a column in [use], over [base].
Color gridUseTint(BuildContext context, GridUse use, Color base) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final fill = gridUseFill(context, use);
  return Color.alphaBlend(fill.withValues(alpha: dark ? .5 : .4), base);
}

/// How wide a column is: room for its usual contents.
double gridColumnWidth(GridField f, {bool name = false}) {
  if (name) return 250;
  return switch (f.type) {
    GridType.longText => 300,
    GridType.text => 200,
    GridType.number || GridType.money => 120,
    GridType.date => 150,
    GridType.datetime => 210,
    GridType.checkbox => 116,
    // The longest option, within reason.
    GridType.choice =>
      (f.choices.values.fold<int>(
                    0,
                    (n, c) => c.name.length > n ? c.name.length : n,
                  ) *
                  7.0 +
              40)
          .clamp(120.0, 210.0),
    GridType.choices => 240,
    GridType.email => 220,
    GridType.phone => 150,
    GridType.people => 180,
    GridType.files => 200,
    GridType.links => 200,
  };
}

/// How wide column [f] is to show what [rows] hold, within reason (before
/// larger text widens every column).
double gridFitWidth(
  BuildContext context,
  GridField f,
  Iterable<GridRow> rows,
  GridWords words,
) {
  const most = 480.0;
  final base = DefaultTextStyle.of(context).style
      .merge(Theme.of(context).textTheme.bodySmall)
      .copyWith(fontSize: 13);
  double measure(String text, [FontWeight? weight]) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: weight == null ? base : base.copyWith(fontWeight: weight),
      ),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  // A cell's words, and what each has round it.
  final sides = f.type.isChoice
      ? GridTag.sides
      : f.type == GridType.links
      ? GridLinkChip.sides
      : f.type == GridType.files
      ? GridLinkChip.sides + 4
      : 0.0;
  final cells = <List<String>>[
    if (f.type != GridType.checkbox)
      for (final r in rows)
        if (r[f] case final v?)
          f.type.isChoice
              ? [for (final o in GridWords.choicesOf(f, v)) o.name.trim()]
              : words.linked(f, v)?.map((r) => r.name).toList() ??
                    // Its longest line.
                    [
                      words
                          .text(f, v)
                          .split('\n')
                          .fold('', (a, b) => b.length > a.length ? b : a),
                    ],
  ];
  // The longest few are measured, not every record.
  int letters(List<String> parts) =>
      parts.fold(parts.length * 3, (n, p) => n + p.length);
  cells.sort((a, b) => letters(b).compareTo(letters(a)));
  // Its heading: the kind's icon, the name and the arrow.
  var width = measure(f.name, FontWeight.w500) + 58;
  for (final parts in cells.take(12)) {
    var w = 20.0 + math.max(0, parts.length - 1) * 4;
    for (final p in parts) {
      w += measure(p) + sides + 1;
    }
    width = math.max(width, w);
  }
  return width.clamp(gridMinWidth, most).ceilToDouble();
}

/// Options or links in a cell: as many as there's room for in whole lines,
/// then how many more there are.
class _Chips extends StatelessWidget {
  const _Chips({
    required this.names,
    required this.style,
    required this.sides,
    required this.lines,
    required this.chip,
  });

  final List<String> names;
  final TextStyle style;

  /// What a chip is wider than its words.
  final double sides;
  final int lines;
  final Widget Function(int i) chip;

  static const _gap = 4.0;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    final more = Theme.of(context).textTheme.labelSmall!
        .copyWith(color: context.clarity.textMuted);
    final scaler = MediaQuery.textScalerOf(context);
    Size measure(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: base.merge(style)),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final size = painter.size;
      painter.dispose();
      return size;
    }

    return LayoutBuilder(
      builder: (context, box) {
        final room = box.maxWidth;
        final high = measure('A', style).height + 4;
        final rows = lines == 1 || !box.maxHeight.isFinite
            ? lines
            : math.max(1, ((box.maxHeight + _gap) / (high + _gap)).floor());
        // No more of them are measured than could ever fit.
        final wide = [
          for (final n in names.take((room / (sides + _gap)).ceil() * rows))
            math.min(room, measure(n, style).width.ceilToDouble() + sides + 1),
        ];
        double moreWidth(int left) =>
            left == 0 ? 0 : measure('+$left', more).width.ceilToDouble() + 1;
        bool fits(int count) {
          var x = 0.0, y = 1;
          for (final w in [
            ...wide.take(count),
            if (count < names.length) moreWidth(names.length - count),
          ]) {
            if (x > 0 && x + _gap + w > room) {
              x = 0;
              y++;
            }
            x += (x > 0 ? _gap : 0) + w;
          }
          return y <= rows;
        }

        var shown = wide.length;
        while (shown > 1 && !fits(shown)) {
          shown--;
        }
        final left = names.length - shown;
        // Not even one and the number: that one gives way.
        final most = left == 0 || fits(shown)
            ? room
            : math.max(0.0, room - moreWidth(left) - _gap);
        // Too narrow for a letter of it: how many there are, not an empty
        // chip.
        if (most < sides + scaler.scale(12)) {
          return Text('+${names.length}', maxLines: 1, style: more);
        }
        return Wrap(
          spacing: _gap,
          runSpacing: _gap,
          crossAxisAlignment: WrapCrossAlignment.center,
          clipBehavior: Clip.hardEdge,
          children: [
            for (var i = 0; i < shown; i++)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: most),
                child: chip(i),
              ),
            if (left > 0) Text('+$left', maxLines: 1, style: more),
          ],
        );
      },
    );
  }
}

/// A cell in the grid, [lines] high.
class GridCell extends StatelessWidget {
  const GridCell({
    super.key,
    required this.field,
    required this.value,
    required this.words,
    this.name = false,
    this.lines = 1,
  });

  final GridField field;
  final Object? value;
  final GridWords words;

  /// The record's name: stands out.
  final bool name;

  final int lines;

  @override
  Widget build(BuildContext context) {
    final v = value;
    if (v == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final c = context.clarity;
    if (field.type.isChoice) {
      final tags = GridWords.choicesOf(field, v);
      if (tags.length == 1) return GridTag(tags.single);
      return _Chips(
        names: [for (final t in tags) t.name.trim()],
        style: GridTag.textStyle,
        sides: GridTag.sides,
        lines: lines,
        chip: (i) => GridTag(tags[i]),
      );
    }
    if (field.type == GridType.checkbox) {
      return Icon(
        Icons.check,
        size: 19,
        color: Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF5BD15F)
            : const Color(0xFF048A0E),
        semanticLabel: 'Ticked',
      );
    }
    if (words.linked(field, v) case final linked?) {
      if (linked.isEmpty) return const SizedBox.shrink();
      return _Chips(
        names: [for (final r in linked) r.name],
        style: GridLinkChip.textStyle(context),
        sides: GridLinkChip.sides,
        lines: lines,
        chip: (i) => GridLinkChip(linked[i].name),
      );
    }
    var text = words.text(field, v).trim();
    if (lines == 1) text = text.replaceAll(RegExp(r'\s*\n\s*'), ' ');
    if (field.type == GridType.files) {
      return Row(
        // Beside the first name.
        crossAxisAlignment: lines > 1
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Padding(
            padding: EdgeInsets.only(top: lines > 1 ? 2 : 0),
            child: Icon(Icons.attach_file, size: 14, color: c.textMuted),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              text,
              maxLines: lines,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: c.text,
                fontSize: 13,
              ),
            ),
          ),
        ],
      );
    }
    final number = field.type.isNumber;
    final base = theme.textTheme.bodySmall!.copyWith(
      color: field.type == GridType.links ? c.textMuted : c.text,
      fontSize: 13,
      fontWeight: name ? FontWeight.w500 : null,
      height: 1.35,
    );
    return Text(
      text,
      maxLines: number || field.type.isDate ? 1 : lines,
      overflow: TextOverflow.ellipsis,
      textAlign: number ? TextAlign.right : null,
      style: number || field.type.isDate ? Dt.tab(base) : base,
    );
  }
}
