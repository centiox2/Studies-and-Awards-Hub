import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import 'lists.dart';

/// A menu that comes up from a phone's bottom bar, on the bar's own grey:
/// white cards of pages ([PhoneTiles]) and rows ([PhoneSheetRow] in an
/// [AppRows]), 12 apart.
Future<void> showPhoneSheet(
  BuildContext context, {
  required Key key,
  required List<Widget> Function(BuildContext sheet) build,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  backgroundColor: context.clarity.chrome,
  constraints: BoxConstraints(
    maxHeight: MediaQuery.sizeOf(context).height * 0.85,
  ),
  builder: (sheet) => SafeArea(
    child: SingleChildScrollView(
      key: key,
      padding: const EdgeInsets.fromLTRB(Dt.s16, 0, Dt.s16, Dt.s16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, part) in build(sheet).indexed) ...[
            if (i > 0) const SizedBox(height: Dt.s12),
            part,
          ],
        ],
      ),
    ),
  ),
);

/// What a few of a sheet's cards are.
class PhoneSheetHeading extends StatelessWidget {
  const PhoneSheetHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Dt.s4, Dt.s4, Dt.s4, 0),
    child: Semantics(
      header: true,
      child: Text(text, style: microLabel(Theme.of(context))),
    ),
  );
}

/// One thing to open or do from a [showPhoneSheet].
class PhoneSheetRow extends StatelessWidget {
  const PhoneSheetRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
    this.opens = false,
    this.selected = false,
    this.danger = false,
  });

  final Widget icon;
  final String label;
  final String? detail;
  final VoidCallback onTap;

  /// It opens more: an arrow at the end.
  final bool opens;
  final bool selected;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.clarity;
    final colour = danger ? c.negativeFg : c.text;
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? c.selectedBg : Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Dt.s16,
                  vertical: Dt.s8,
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 36,
                      child: Center(
                        child: IconTheme.merge(
                          data: IconThemeData(
                            size: 22,
                            color: danger || selected ? colour : c.textMuted,
                          ),
                          child: icon,
                        ),
                      ),
                    ),
                    const SizedBox(width: Dt.s12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodyMedium?.copyWith(
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: colour,
                            ),
                          ),
                          if (detail case final detail?)
                            Text(
                              detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall?.copyWith(
                                color: c.textMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (opens)
                      Icon(Icons.chevron_right, size: 20, color: c.textMuted),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One of [PhoneTiles].
@immutable
class PhoneTile {
  const PhoneTile({
    required this.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final Key key;
  final Widget icon;
  final String label;
  final VoidCallback onTap;

  /// The page that's open.
  final bool selected;
}

/// Pages as small cards, three beside each other (two with big letters, or
/// where that leaves no gap).
class PhoneTiles extends StatelessWidget {
  const PhoneTiles(this.tiles, {super.key});

  final List<PhoneTile> tiles;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final room = MediaQuery.textScalerOf(context).scale(96) * 3 + 16;
      final cols = tiles.length == 2 || tiles.length == 4 || box.maxWidth < room
          ? 2
          : 3;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var t = 0; t < tiles.length; t += cols) ...[
            if (t > 0) const SizedBox(height: Dt.s8),
            // As high as the one with the longest name.
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var k = t; k < t + cols; k++) ...[
                    if (k > t) const SizedBox(width: Dt.s8),
                    Expanded(
                      child: k < tiles.length
                          ? _Tile(tiles[k], key: tiles[k].key)
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _Tile extends StatelessWidget {
  const _Tile(this.tile, {super.key});

  final PhoneTile tile;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final on = tile.selected;
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: on,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: on ? c.selectedBg : c.surface,
            border: Border.all(color: on ? c.borderStrong : c.border),
            borderRadius: BorderRadius.circular(Dt.rMd),
            boxShadow: on ? null : c.shadowCard,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: tile.onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 14, 6, 12),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconTheme.merge(
                      data: IconThemeData(
                        size: 24,
                        color: on ? c.text : c.textSecondary,
                      ),
                      child: tile.icon,
                    ),
                    const SizedBox(height: Dt.s8),
                    Text(
                      tile.label,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: c.text,
                        fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
