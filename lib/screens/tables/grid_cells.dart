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

/// An option in its Airtable colour.
class GridTag extends StatelessWidget {
  const GridTag(this.choice, {super.key, this.wrap = false});
  final GridChoice choice;
  final bool wrap;

  @override
  Widget build(BuildContext context) => TagChip(
    choice.name,
    AirtableTags.named(choice.color, choice.name),
    dense: true,
    wrap: wrap,
  );
}

/// How wide a column is: room for its usual contents.
double gridColumnWidth(GridField f, {bool name = false}) {
  if (name) return 220;
  return switch (f.type) {
    GridType.longText => 300,
    GridType.text => 200,
    GridType.number || GridType.money => 120,
    GridType.date => 124,
    GridType.datetime => 172,
    GridType.checkbox => 96,
    // The longest option, within reason.
    GridType.choice =>
      (f.choices.values.fold<int>(
                    0,
                    (n, c) => c.name.length > n ? c.name.length : n,
                  ) *
                  7.0 +
              36)
          .clamp(130.0, 250.0),
    GridType.choices => 240,
    GridType.email => 220,
    GridType.phone => 150,
    GridType.people => 180,
    GridType.files => 200,
    GridType.links => 150,
  };
}

/// A cell in the grid: one line (text may take two).
class GridCell extends StatelessWidget {
  const GridCell({
    super.key,
    required this.field,
    required this.value,
    required this.words,
    this.name = false,
  });

  final GridField field;
  final Object? value;
  final GridWords words;

  /// The record's name: stands out.
  final bool name;

  @override
  Widget build(BuildContext context) {
    final v = value;
    if (v == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final c = context.clarity;
    if (field.type.isChoice) {
      final tags = GridWords.choicesOf(field, v);
      if (tags.length == 1) return GridTag(tags.single);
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
        Icons.check_box,
        size: 17,
        color: c.positiveFg,
        semanticLabel: 'Yes',
      );
    }
    final text = words
        .text(field, v)
        .trim()
        .replaceAll(RegExp(r'\s*\n\s*'), ' · ');
    if (field.type == GridType.files) {
      return Row(
        children: [
          Icon(Icons.attach_file, size: 14, color: c.textMuted),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: c.text),
            ),
          ),
        ],
      );
    }
    final number = field.type.isNumber;
    final base = theme.textTheme.bodySmall!.copyWith(
      color: field.type == GridType.links ? c.textMuted : c.text,
      fontWeight: name ? FontWeight.w600 : null,
    );
    return Text(
      text,
      maxLines: number || field.type.isDate ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      textAlign: number ? TextAlign.right : null,
      style: number || field.type.isDate ? Dt.tab(base) : base,
    );
  }
}
