import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/menu_row.dart';
import '../bar_actions.dart' show BarAction;
import '../daily_reports/chat/chat_style.dart';
import '../daily_reports/chat/chat_wallpaper.dart';
import 'home_data.dart';

/// The top of Home, in the office's navy and gold: hello, the day in a
/// line, and what to start. One gold button for what matters most now, the
/// next two beside it, the rest under More.
class HomeHero extends ConsumerWidget {
  const HomeHero({super.key, required this.actions, this.trailing});

  /// What can be started (none: they were hidden, or there are none).
  final List<BarAction> actions;

  /// The page's own buttons, at the top right.
  final Widget? trailing;

  /// Today's report while it isn't sent; otherwise what comes first.
  static List<BarAction> inOrder(
    List<BarAction> actions, {
    required bool reportDue,
  }) => [
    if (reportDue) ...actions.where((a) => a.key == 'write-report'),
    ...actions.where((a) => !reportDue || a.key != 'write-report'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final look = ChatColors.of(context);
    // Phones say hello in the page's large title.
    final sidebar = AppLayout.sidebar(context);
    final day = ref.watch(homeDayProvider);
    final date = DateFormat('EEEE, d MMMM')
        .format(ref.watch(homeClockProvider));
    final due = ref.watch(
      reportBadgeProvider.select(
        (b) => b != null && b.needsReport && !b.submittedToday,
      ),
    );
    final ordered = inOrder(actions, reportDue: due);
    // Until the tasks are here there's nothing true to say.
    final summary = day.loaded ? day.summary : null;
    return ClipRRect(
      key: const ValueKey('home-hero'),
      borderRadius: BorderRadius.circular(Dt.rLg),
      child: CustomPaint(
        painter: _HeroPainter(
          look.mine,
          line: look.mineText.withValues(alpha: .07),
          gold: look.gold.withValues(alpha: .22),
        ),
        child: Padding(
          padding: EdgeInsets.all(sidebar ? Dt.s24 : Dt.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          date,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: look.mineMuted,
                          ),
                        ),
                        if (sidebar) ...[
                          const SizedBox(height: Dt.s4),
                          Semantics(
                            header: true,
                            child: Text(
                              ref.watch(homeGreetingProvider),
                              style: theme.textTheme.headlineMedium?.copyWith(
                                color: look.mineText,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  ?trailing,
                ],
              ),
              if (summary != null) ...[
                const SizedBox(height: Dt.s4),
                Text(
                  '$summary.',
                  key: const ValueKey('home-summary'),
                  style:
                      (sidebar
                              ? theme.textTheme.bodyLarge
                              : theme.textTheme.titleMedium)
                          ?.copyWith(color: look.mineText),
                ),
              ],
              if (ordered.isNotEmpty) ...[
                const SizedBox(height: Dt.s20),
                _Actions(ordered, few: !sidebar),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Actions extends ConsumerWidget {
  const _Actions(this.actions, {required this.few});

  final List<BarAction> actions;

  /// A phone: the main one across, and the next as tiles under it.
  final bool few;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sizes = context.sizes;
    // One left over shows itself, rather than a menu of one.
    const n = 3;
    final most = few ? n + 2 : n + 1;
    final shown = actions.length <= most ? actions : actions.take(most - 1);
    final more = actions.skip(shown.length).toList();
    if (few) return _tiles(context, ref, [...shown], more);
    ButtonStyle style({required bool main}) => navyButton(context, main: main);
    return Wrap(
      spacing: Dt.s8,
      runSpacing: Dt.s8,
      children: [
        for (final (i, a) in shown.indexed)
          TextButton.icon(
            key: ValueKey('home-action-${a.key}'),
            style: style(main: i == 0),
            onPressed: () => a.run(context, ref),
            icon: Icon(a.icon, size: 18),
            label: Text(a.label),
          ),
        if (more.isNotEmpty)
          Builder(
            builder: (button) => TextButton.icon(
              key: const ValueKey('home-actions-more'),
              style: style(main: false),
              onPressed: () => _more(context, button, ref, more),
              iconAlignment: IconAlignment.end,
              icon: const Icon(AppIcons.opensList, size: 18),
              label: const Text('More'),
            ),
          ),
      ],
    );
  }

  Future<void> _more(
    BuildContext context,
    BuildContext button,
    WidgetRef ref,
    List<BarAction> more,
  ) async {
    final box = button.findRenderObject()! as RenderBox;
    final area =
        Overlay.of(button, rootOverlay: true).context.findRenderObject()!
            as RenderBox;
    final at = box.localToGlobal(Offset(0, box.size.height + 4)) & box.size;
    final picked = await showMenu<BarAction>(
      context: button,
      useRootNavigator: true,
      position: RelativeRect.fromRect(at, Offset.zero & area.size),
      items: [
        for (final a in more)
          PopupMenuItem(
            key: ValueKey('home-action-${a.key}'),
            value: a,
            height: button.sizes.menuRow,
            child: MenuRow(a.icon, a.label),
          ),
      ],
    );
    if (picked != null && context.mounted) picked.run(context, ref);
  }

  /// A phone: the main one as wide as the panel, the next as equal tiles
  /// with their words under the picture, so nothing is squeezed.
  Widget _tiles(
    BuildContext context,
    WidgetRef ref,
    List<BarAction> shown,
    List<BarAction> more,
  ) {
    final main = shown.first;
    final tiles = [
      for (final a in shown.skip(1))
        _Tile(
          key: ValueKey('home-action-${a.key}'),
          icon: a.icon,
          label: a.label,
          onTap: (_) => a.run(context, ref),
        ),
      if (more.isNotEmpty)
        _Tile(
          key: const ValueKey('home-actions-more'),
          icon: Icons.more_horiz,
          label: 'More',
          onTap: (tile) => _more(context, tile, ref, more),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextButton.icon(
          key: ValueKey('home-action-${main.key}'),
          style: navyButton(context, main: true, tall: true),
          onPressed: () => main.run(context, ref),
          icon: Icon(main.icon, size: 18),
          label: Text(main.label),
        ),
        if (tiles.isNotEmpty) ...[
          const SizedBox(height: Dt.s8),
          LayoutBuilder(
            builder: (context, box) {
              // Two in a row where the letters are large.
              final word = MediaQuery.textScalerOf(context).scale(66);
              final across = tiles.length * (word + Dt.s8) <= box.maxWidth + 24
                  ? tiles.length
                  : 2;
              return Column(
                children: [
                  for (var i = 0; i < tiles.length; i += across)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : Dt.s8),
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var k = i; k < i + across; k++) ...[
                              if (k > i) const SizedBox(width: Dt.s8),
                              Expanded(
                                child: k < tiles.length
                                    ? tiles[k]
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

/// Something to start, on a phone's panel: its picture, and its words under
/// it.
class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final void Function(BuildContext tile) onTap;

  @override
  Widget build(BuildContext context) {
    final look = ChatColors.of(context);
    return Semantics(
      button: true,
      child: Material(
        color: look.mineSoft,
        borderRadius: BorderRadius.circular(Dt.rMd),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onTap(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 21, color: look.gold),
                const SizedBox(height: Dt.s6),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: look.mineText, height: 1.2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The panel's colour with the conversations' drawings faintly on it.
class _HeroPainter extends CustomPainter {
  const _HeroPainter(this.color, {required this.line, required this.gold});

  final Color color;
  final Color line;
  final Color gold;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = color)
      ..clipRect(Offset.zero & size);
    // On the right half only: the words are on the left.
    final from = size.width > 700 ? size.width * .55 : size.width * .7;
    for (var x = from; x < size.width; x += wallpaperTile.width) {
      for (var y = 0.0; y < size.height; y += wallpaperTile.height) {
        canvas
          ..save()
          ..translate(x, y);
        paintWallpaperTile(canvas, line: line, gold: gold);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_HeroPainter old) =>
      old.color != color || old.line != line || old.gold != gold;
}
