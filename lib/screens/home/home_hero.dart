import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_icons.dart';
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

  /// Narrow: the main one, and one beside it.
  final bool few;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final look = ChatColors.of(context);
    final sizes = context.sizes;
    // One left over shows itself, rather than a menu of one.
    final n = few ? 2 : 3;
    final shown = actions.length <= n + 1 ? actions : actions.take(n);
    final more = actions.skip(shown.length).toList();
    final words = sizes.isTouch
        ? theme.textTheme.titleSmall
        : theme.textTheme.labelLarge;
    ButtonStyle style({required bool main}) => TextButton.styleFrom(
      backgroundColor: main ? look.gold : look.mineSoft,
      foregroundColor: main ? Dt.brandNavy : look.mineText,
      overlayColor: main ? Dt.brandNavy : look.mineText,
      minimumSize: Size(0, sizes.isTouch || few ? 48 : 40),
      padding: const EdgeInsets.symmetric(horizontal: Dt.s16),
      textStyle: words?.copyWith(fontWeight: FontWeight.w600),
      visualDensity: VisualDensity.standard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(sizes.radius),
      ),
    );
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
              onPressed: () async {
                final box = button.findRenderObject()! as RenderBox;
                final area =
                    Overlay.of(
                          button,
                          rootOverlay: true,
                        ).context.findRenderObject()!
                        as RenderBox;
                final at =
                    box.localToGlobal(Offset(0, box.size.height + 4)) &
                    box.size;
                final picked = await showMenu<BarAction>(
                  context: button,
                  useRootNavigator: true,
                  position: RelativeRect.fromRect(at, Offset.zero & area.size),
                  items: [
                    for (final a in more)
                      PopupMenuItem(
                        key: ValueKey('home-action-${a.key}'),
                        value: a,
                        height: sizes.menuRow,
                        child: MenuRow(a.icon, a.label),
                      ),
                  ],
                );
                if (picked != null && context.mounted) picked.run(context, ref);
              },
              iconAlignment: IconAlignment.end,
              icon: const Icon(AppIcons.opensList, size: 18),
              label: const Text('More'),
            ),
          ),
      ],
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
