import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../design/logo_shapes.dart';
import '../../services/app_info.dart';
import '../../services/update_check.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/drifting_drawings.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';
import '../../widgets/update_prompt.dart';
import '../daily_reports/chat/chat_style.dart';

/// Settings › Updates: the version on the logo's own colours, what's new in
/// it, who makes the app, and every version before.
class UpdatesSection extends StatelessWidget {
  const UpdatesSection({super.key});

  @override
  Widget build(BuildContext context) {
    final latest = AppInfo.releases.first;
    return Column(
      key: const ValueKey('updates-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const UpdatesPanel(),
        const SizedBox(height: 12),
        AppPanel(
          title: 'New in ${latest.version}',
          subtitle: latest.date,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: ReleaseNews(latest),
          ),
        ),
        const SizedBox(height: 12),
        const _MadeBy(),
        const SizedBox(height: 12),
        const _EarlierVersions(),
      ],
    );
  }
}

/// After an update, or asked for: what changed in this version. The ones
/// before are a press away.
Future<void> showWhatsNew(BuildContext context) => showAppDialog<void>(
  context: context,
  page: true,
  builder: (context) => AppDialog(
    key: const ValueKey('whats-new'),
    title: Text(
      PhonePageScope.here(context)
          ? 'What’s new'
          : 'What’s new in ${Dt.appName} ${AppInfo.version}',
    ),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const UpdatesPanel(brief: true),
            const SizedBox(height: 20),
            ReleaseNews(AppInfo.releases.first),
          ],
        ),
      ),
    ),
    actions: [
      Consumer(
        builder: (context, ref, _) => TextButton(
          key: const ValueKey('whats-new-all'),
          onPressed: () {
            ref.read(settingsCategoryRequestProvider.notifier).open('updates');
            ref.read(navTabProvider.notifier).set(AppTab.settings);
            Navigator.of(context).pop();
          },
          child: const Text('All versions'),
        ),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Got it'),
      ),
    ],
  ),
);

// ----------------------------------------------------------- the version --

/// The version on navy, with the logo very large beside it: its gold line
/// is drawn in when this opens, and fills as a new version downloads. The
/// office's small drawings float behind it.
class UpdatesPanel extends ConsumerStatefulWidget {
  const UpdatesPanel({super.key, this.brief = false});

  /// Only the version, in the window after an update.
  final bool brief;

  @override
  ConsumerState<UpdatesPanel> createState() => _UpdatesPanelState();
}

class _UpdatesPanelState extends ConsumerState<UpdatesPanel>
    with TickerProviderStateMixin {
  late final _draw = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  );
  late final _line = CurvedAnimation(
    parent: _draw,
    curve: Curves.easeInOutCubic,
  );

  /// How much has been downloaded. It glides from one figure to the next:
  /// they come in jumps.
  late final _fill = AnimationController(vsync: this);
  double? _fillTo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_draw.value > 0) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _draw.value = 1;
    } else {
      _draw.forward();
    }
  }

  @override
  void dispose() {
    _line.dispose();
    _draw.dispose();
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = ChatColors.of(context);
    final loading = ref.watch(
      updateCheckProvider.select(
        (s) => s.phase == UpdatePhase.downloading ? s.progress : null,
      ),
    );
    if (loading == null) {
      _fill.value = 0;
    } else if (loading != _fillTo) {
      _fill.animateTo(
        loading.clamp(0.0, 1.0),
        duration: Motion.of(context, const Duration(milliseconds: 600)),
        curve: Motion.curve,
      );
    }
    _fillTo = loading;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 560;
        final words = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              Dt.appName,
              style: theme.textTheme.titleMedium?.copyWith(
                color: look.mineText,
              ),
            ),
            const SizedBox(height: Dt.s4),
            Text(
              AppInfo.version,
              key: const ValueKey('updates-version'),
              style: theme.textTheme.displaySmall?.copyWith(
                color: look.mineText,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: Dt.s4),
            Text(
              AppInfo.releases.first.date,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: look.mineMuted,
              ),
            ),
          ],
        );
        return ClipRRect(
          key: const ValueKey('updates-panel'),
          borderRadius: BorderRadius.circular(Dt.rLg),
          child: DriftingDrawings.panel(
            look.mine,
            line: look.mineText.withValues(alpha: .07),
            gold: look.gold.withValues(alpha: .22),
            child: CustomPaint(
              painter: _PanelPainter(
                loading == null ? _line : _fill,
                letters: look.mineText.withValues(alpha: .07),
                gold: look.gold,
                wide: wide,
              ),
              child: Padding(
                padding: EdgeInsets.all(wide ? Dt.s24 : Dt.s20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        // Room for the logo beside or behind the version.
                        minHeight: widget.brief ? 112 : 124,
                      ),
                      child: words,
                    ),
                    if (!widget.brief) ...[
                      SizedBox(height: wide ? Dt.s12 : Dt.s20),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: wide ? box.maxWidth * .44 : double.infinity,
                        ),
                        child: updatesHere
                            ? UpdateRow(
                                main: navyButton(context, main: true),
                                quiet: navyButton(context, main: false),
                                textColor: look.mineText,
                              )
                            : Text(
                                'A browser always has the latest version.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: look.mineText,
                                ),
                              ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PanelPainter extends CustomPainter {
  _PanelPainter(
    this.drawn, {
    required this.letters,
    required this.gold,
    required this.wide,
  }) : super(repaint: drawn);

  /// How much of the gold line is there.
  final Animation<double> drawn;
  final Color letters;
  final Color gold;
  final bool wide;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    // Large and cut off by the edges when there's room beside the words;
    // whole, in the corner, when there isn't.
    final scale = wide
        ? (size.height * 1.3 / logoHeight).clamp(0.0, size.width * .56 / 290)
        // (Never under the version.)
        : (size.width * .36).clamp(72.0, 132.0) / logoWidth;
    final at = wide
        ? Offset(
            size.width - logoWidth * scale * .92,
            (size.height - logoHeight * scale) / 2,
          )
        : Offset(size.width - logoWidth * scale - Dt.s20, Dt.s24);
    canvas
      ..translate(at.dx, at.dy)
      ..scale(scale);
    final paint = Paint();
    canvas
      ..drawPath(
        logoLetters,
        paint..color = wide ? letters : letters.withValues(alpha: .16),
      )
      ..drawPath(logoLine, paint..color = gold.withValues(alpha: .14));
    paintLogoLine(canvas, gold, to: drawn.value);
  }

  @override
  bool shouldRepaint(_PanelPainter old) =>
      old.drawn != drawn ||
      old.letters != letters ||
      old.gold != gold ||
      old.wide != wide;
}

// ------------------------------------------------------------ what's new --

/// One change, as a heading and what there is to say about it. What comes
/// before a colon is the heading ("Tables: see who else…").
({String? title, String text}) releaseItem(String item) {
  final at = item.indexOf(': ');
  if (at < 0 || at > 40) return (title: null, text: item);
  final rest = item.substring(at + 2);
  return (
    title: item.substring(0, at),
    text: rest.isEmpty ? rest : rest[0].toUpperCase() + rest.substring(1),
  );
}

/// A picture and colour for a change, from what it's about.
(IconData, Tone) releaseLook(String item) {
  final said = item.toLowerCase();
  // What comes before the colon says most; then the rest.
  final about = releaseItem(item).title?.toLowerCase() ?? '';
  for (final (words, icon, tone) in _looks) {
    if (words.hasMatch(about)) return (icon, tone);
  }
  for (final (words, icon, tone) in _looks) {
    if (words.hasMatch(said)) return (icon, tone);
  }
  return (AppIcons.madeByAi, Tone.neutral);
}

final _looks = <(RegExp, IconData, Tone)>[
  (RegExp(r'\bfixe[ds]\b|\bbug'), Icons.build_outlined, Tone.neutral),
  (
    RegExp('typeface|new look|design|redesign|colours of'),
    Icons.palette_outlined,
    Tone.purple,
  ),
  (RegExp('inbox|chat|conversation|voice'), Icons.forum_outlined, Tone.blue),
  (
    RegExp('secur|password|sign(ing|ed)? in'),
    Icons.shield_outlined,
    Tone.green,
  ),
  (RegExp('convert|scan|pdf'), Icons.file_present_outlined, Tone.red),
  (RegExp(r'\btables?\b|airtable'), AppIcons.table, Tone.green),
  (RegExp('timeline|calendar|month view'), AppIcons.date, Tone.blue),
  (RegExp('notif|bell|sound'), AppIcons.notifications, Tone.amber),
  (RegExp('android|phone|tablet'), Icons.phone_android_outlined, Tone.blue),
  (RegExp('windows|computer'), Icons.desktop_windows_outlined, Tone.blue),
  (RegExp('faster|quicker|smoother|lighter'), Icons.bolt, Tone.amber),
  (RegExp('revenue|receipt|payment|m-pesa'), AppIcons.payment, Tone.green),
  (RegExp('applicat'), AppIcons.application, Tone.purple),
  (RegExp('student|client'), AppIcons.student, Tone.purple),
  (RegExp('task|to-do|daily report'), AppIcons.task, Tone.blue),
  (RegExp('report|insight|overview'), AppIcons.report, Tone.purple),
  (RegExp('news'), Icons.newspaper_outlined, Tone.red),
  (RegExp('sync|offline|online'), Icons.cloud_outlined, Tone.blue),
];

/// What changed in [release], each with a picture, two beside each other
/// where there's room.
/// The changes, those under one heading together ("Inbox: …" twice).
List<List<String>> releaseGroups(List<String> items) {
  final out = <List<String>>[];
  final byTitle = <String, List<String>>{};
  for (final item in items) {
    final title = releaseItem(item).title;
    final had = title == null ? null : byTitle[title];
    if (had != null) {
      had.add(item);
      continue;
    }
    final group = [item];
    if (title != null) byTitle[title] = group;
    out.add(group);
  }
  return out;
}

class ReleaseNews extends StatelessWidget {
  const ReleaseNews(this.release, {super.key});

  final Release release;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final two = box.maxWidth >= 640;
      final width = two ? (box.maxWidth - Dt.s24) / 2 : box.maxWidth;
      return Wrap(
        spacing: Dt.s24,
        runSpacing: Dt.s16,
        children: [
          for (final (i, items) in releaseGroups(release.items).indexed)
            SizedBox(
              width: width,
              child: FadeSlideIn(index: i, child: _NewsItem(items)),
            ),
        ],
      );
    },
  );
}

class _NewsItem extends StatelessWidget {
  const _NewsItem(this.items);

  /// One change, or several with the same heading.
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final said = [for (final item in items) releaseItem(item)];
    final (icon, tone) = releaseLook(items.first);
    final colours = c.tone(tone);
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colours.bg,
                borderRadius: BorderRadius.circular(Dt.rSm),
              ),
              child: SizedBox.square(
                dimension: 36,
                child: Icon(icon, size: 20, color: colours.fg),
              ),
            ),
          ),
          const SizedBox(width: Dt.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (said.first.title case final title?) ...[
                  Text(title, style: theme.textTheme.titleSmall),
                  for (final (i, change) in said.indexed)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 2 : Dt.s6),
                      child: Text(
                        change.text,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                ] else
                  Padding(
                    // Level with the picture's middle when it's one line.
                    padding: const EdgeInsets.only(top: Dt.s8),
                    child: Text(
                      said.first.text,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ who makes it --

/// Who designed and built the app, and how far it has come.
class _MadeBy extends StatelessWidget {
  const _MadeBy();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final releases = AppInfo.releases;
    final who = Row(
      children: [
        const _Monogram(),
        const SizedBox(width: Dt.s16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Designed and built by',
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: 2),
              Text(AppInfo.developer, style: theme.textTheme.titleLarge),
              const SizedBox(height: 2),
              Text(
                'Developer of ${Dt.appName}, for ${Dt.companyName}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
    final figures = [
      ('${releases.length}', 'versions'),
      (
        '${releases.fold(0, (n, r) => n + r.items.length)}',
        'changes and additions',
      ),
      (releases.last.date, 'first version'),
    ];
    return AppPanel(
      key: const ValueKey('made-by'),
      title: 'Made by',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            who,
            const SizedBox(height: Dt.s16),
            Divider(height: 1, color: c.borderSubtle),
            const SizedBox(height: Dt.s16),
            Wrap(
              spacing: Dt.s32,
              runSpacing: Dt.s12,
              children: [
                for (final (figure, what) in figures)
                  MergeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedValueText(
                          figure,
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(
                          what,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ],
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

/// The developer's initials on navy, in a gold ring that closes round them.
class _Monogram extends StatelessWidget {
  const _Monogram();

  @override
  Widget build(BuildContext context) {
    final look = ChatColors.of(context);
    final initials = AppInfo.developer
        .split(' ')
        .map((w) => w[0])
        .take(2)
        .join();
    return ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Motion.of(context, const Duration(milliseconds: 1300)),
        curve: Curves.easeInOutCubic,
        builder: (context, t, child) =>
            CustomPaint(foregroundPainter: _Ring(t, look.gold), child: child),
        child: SizedBox.square(
          dimension: 64,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: look.mine,
                shape: BoxShape.circle,
              ),
              child: Center(
                child: MediaQuery.withNoTextScaling(
                  child: Text(
                    initials,
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(color: look.mineText),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  const _Ring(this.closed, this.color);
  final double closed;
  final Color color;

  static const _wide = 2.5;

  @override
  void paint(Canvas canvas, Size size) {
    if (closed <= 0) return;
    canvas.drawArc(
      (Offset.zero & size).deflate(_wide / 2),
      // From the top, clockwise.
      -1.5707963267948966,
      6.283185307179586 * closed,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _wide
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_Ring old) => old.closed != closed || old.color != color;
}

// ------------------------------------------------------- earlier versions --

/// Every version before this one along a line, the newest first. A press
/// shows what it brought.
class _EarlierVersions extends StatefulWidget {
  const _EarlierVersions();

  @override
  State<_EarlierVersions> createState() => _EarlierVersionsState();
}

class _EarlierVersionsState extends State<_EarlierVersions> {
  static const _few = 6;
  static final _earlier = AppInfo.releases.skip(1).toList();

  final _open = <String>{};
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final shown = _all ? _earlier : _earlier.take(_few).toList();
    return AppPanel(
      key: const ValueKey('earlier-versions'),
      title: 'Earlier versions',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, r) in shown.indexed)
                _VersionRow(
                  r,
                  open: _open.contains(r.version),
                  first: i == 0,
                  last: i == shown.length - 1,
                  onTap: () => setState(() {
                    if (!_open.remove(r.version)) _open.add(r.version);
                  }),
                ),
              if (!_all && _earlier.length > _few)
                Padding(
                  padding: const EdgeInsets.only(left: Dt.s4, top: Dt.s8),
                  child: AppButton(
                    'Show all ${_earlier.length}',
                    key: const ValueKey('earlier-versions-all'),
                    kind: ButtonKind.quiet,
                    onPressed: () => setState(() => _all = true),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VersionRow extends StatelessWidget {
  const _VersionRow(
    this.release, {
    required this.open,
    required this.first,
    required this.last,
    required this.onTap,
  });

  final Release release;
  final bool open;
  final bool first;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final quiet = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    return CustomPaint(
      painter: _LinePainter(
        line: c.border,
        dot: open ? c.accent : c.borderStrong,
        first: first,
        last: last,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: open,
            child: InkWell(
              key: ValueKey('version-${release.version}'),
              borderRadius: BorderRadius.circular(Dt.rSm),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(36, 8, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text.rich(
                              TextSpan(
                                text: release.version,
                                style: theme.textTheme.titleSmall,
                                children: [
                                  TextSpan(
                                    text: '  ${release.date}',
                                    style: quiet,
                                  ),
                                ],
                              ),
                            ),
                            if (!open)
                              Text(
                                release.items.first,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: quiet,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: Dt.s8),
                      AnimatedRotation(
                        turns: open ? .5 : 0,
                        duration: Motion.of(context, Motion.medium),
                        curve: Motion.curve,
                        child: Icon(
                          AppIcons.opensList,
                          size: 18,
                          color: c.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SmoothSize(
            duration: Motion.medium,
            curve: Motion.curve,
            alignment: Alignment.topCenter,
            child: open
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(36, 8, 12, 20),
                    child: ReleaseNews(release),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

/// The line down the side, and this version's dot on it.
class _LinePainter extends CustomPainter {
  const _LinePainter({
    required this.line,
    required this.dot,
    required this.first,
    required this.last,
  });

  final Color line;
  final Color dot;
  final bool first;
  final bool last;

  static const _x = 18.0;
  static const _y = 20.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawLine(
        Offset(_x, first ? _y : 0),
        Offset(_x, last ? _y : size.height),
        Paint()
          ..color = line
          ..strokeWidth = 1.5,
      )
      ..drawCircle(const Offset(_x, _y), 4.5, Paint()..color = dot);
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.line != line ||
      old.dot != dot ||
      old.first != first ||
      old.last != last;
}
