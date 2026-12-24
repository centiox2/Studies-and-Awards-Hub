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

  @override
  Widget build(BuildContext context) {
    final (fill, text) = AirtableTags.exact(choice.color);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(wrap ? 11 : 99),
      ),
      child: Text(
        choice.name.trim(),
        maxLines: wrap ? null : 1,
        overflow: wrap ? null : TextOverflow.ellipsis,
        style: TextStyle(
          color: text,
          fontFamily: Dt.font,
          fontSize: 13,
          fontWeight: FontWeight.w400,
          height: 1.35,
        ),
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final dark = theme.brightness == Brightness.dark;
    final text = Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        color: c.text,
        fontSize: 13,
        height: 1.35,
      ),
    );
    final colour = dark ? const Color(0xFF2A3342) : const Color(0xFFE8EEF9);
    const shape = BorderRadius.all(Radius.circular(6));
    if (onOpen == null && onRemove == null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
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
      if (lines > 1) {
        return Wrap(
          spacing: 4,
          runSpacing: 4,
          clipBehavior: Clip.hardEdge,
          children: [for (final t in tags) GridTag(t)],
        );
      }
      return Row(
        children: [
          for (final t in tags.take(2))
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: GridTag(t),
              ),
            ),
          if (tags.length > 2)
            Text(
              '+${tags.length - 2}',
              style: theme.textTheme.labelSmall?.copyWith(color: c.textMuted),
            ),
        ],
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
      if (lines > 1) {
        return Wrap(
          spacing: 4,
          runSpacing: 4,
          clipBehavior: Clip.hardEdge,
          children: [for (final r in linked) GridLinkChip(r.name)],
        );
      }
      return Row(
        children: [
          for (final r in linked.take(2))
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: GridLinkChip(r.name),
              ),
            ),
          if (linked.length > 2)
            Text(
              '+${linked.length - 2}',
              style: theme.textTheme.labelSmall?.copyWith(color: c.textMuted),
            ),
        ],
      );
    }
    var text = words.text(field, v).trim();
    if (lines == 1) text = text.replaceAll(RegExp(r'\s*\n\s*'), ' ');
    if (field.type == GridType.files) {
      return Row(
        children: [
          Icon(Icons.attach_file, size: 14, color: c.textMuted),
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
