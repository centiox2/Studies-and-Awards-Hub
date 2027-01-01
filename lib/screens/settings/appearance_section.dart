import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../state/app_state.dart';
import '../../state/sidebar_state.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/detail_pane.dart' show isTouchDevice;
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';
import 'about_section.dart' show TextSizePicker;

/// How the app looks on this device: light or dark (each shown as a small
/// picture of the app), and how big things are.
class AppearanceSection extends ConsumerWidget {
  const AppearanceSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppPanel(
    title: 'Theme and text size',
    subtitle: 'How the app looks on this device.',
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ThemePicker(
            selected: ref.watch(themeModeProvider),
            onChanged: ref.read(themeModeProvider.notifier).set,
          ),
          const SizedBox(height: Dt.s12),
          const SettingLine(
            'Text size',
            note: 'Smaller fits more on the screen.',
            child: TextSizePicker(),
          ),
          if (!isTouchDevice)
            SettingLine(
              'Row height',
              note: 'In lists and tables.',
              child: AppSegments<bool>(
                key: const ValueKey('row-height'),
                options: const [
                  (false, 'Comfortable', null),
                  (true, 'Compact', null),
                ],
                selected: ref.watch(compactProvider),
                onChanged: ref.read(compactProvider.notifier).set,
              ),
            ),
          SettingLine(
            'Lighter on this device',
            note:
                'For a slow computer or phone: nothing slides or drifts, and '
                'fewer pages stay open in memory. Going back to one can take '
                'a moment.',
            child: Switch(
              key: const ValueKey('lighter-switch'),
              value: ref.watch(lighterProvider),
              onChanged: ref.read(lighterProvider.notifier).set,
            ),
          ),
          if (AppLayout.sidebar(context))
            SettingLine(
              'Recently opened in the menu',
              note:
                  'The last 3 records, tasks or tables you opened, at the '
                  'foot of the menu.',
              child: Switch(
                key: const ValueKey('menu-recent-switch'),
                value: ref.watch(menuRecentProvider),
                onChanged: ref.read(menuRecentProvider.notifier).set,
              ),
            ),
        ],
      ),
    ),
  );
}

/// One setting: what it is at the left, what changes it at the right (under
/// it where there isn't the room), with a soft rule above.
class SettingLine extends StatelessWidget {
  const SettingLine(this.label, {super.key, this.note, required this.child});

  final String label;
  final String? note;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TrText(label, style: theme.textTheme.titleSmall),
        if (note case final note?) ...[
          const SizedBox(height: 2),
          TrText(
            note,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      ],
    );
    final control = Semantics(container: true, label: tr(label), child: child);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Dt.s12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.borderSubtle)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final wide =
              box.maxWidth >= 560 &&
              MediaQuery.textScalerOf(context).scale(14) <= 20;
          // A switch fits beside its words anywhere.
          if (wide || child is Switch) {
            return Row(
              children: [
                Expanded(child: words),
                const SizedBox(width: Dt.s16),
                if (child is Switch)
                  control
                else
                  Flexible(
                    flex: 2,
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: control,
                    ),
                  ),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              words,
              const SizedBox(height: Dt.s8),
              control,
            ],
          );
        },
      ),
    );
  }
}

/// Light, System or Dark, each as a small picture of the app in it.
class ThemePicker extends StatelessWidget {
  const ThemePicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final ThemeMode selected;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 620),
    child: Row(
      children: [
        for (final (i, (mode, label)) in const [
          (ThemeMode.light, 'Light'),
          (ThemeMode.system, 'System'),
          (ThemeMode.dark, 'Dark'),
        ].indexed) ...[
          if (i > 0) const SizedBox(width: Dt.s12),
          Expanded(
            child: _ThemeCard(
              key: ValueKey('theme-${mode.name}'),
              label: label,
              mode: mode,
              on: mode == selected,
              onTap: () => onChanged(mode),
            ),
          ),
        ],
      ],
    ),
  );
}

class _ThemeCard extends StatefulWidget {
  const _ThemeCard({
    super.key,
    required this.label,
    required this.mode,
    required this.on,
    required this.onTap,
  });

  final String label;
  final ThemeMode mode;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_ThemeCard> createState() => _ThemeCardState();
}

class _ThemeCardState extends State<_ThemeCard> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final on = widget.on;
    final radius = BorderRadius.circular(Dt.rMd);
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        borderRadius: radius,
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
        onTap: widget.onTap,
        onHover: (h) => setState(() => _over = h),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: Motion.of(context, Motion.fast),
              curve: Motion.curve,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: on
                      ? c.accent
                      : _over
                      ? c.borderStrong
                      : c.border,
                  width: 2,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Dt.rMd - 5),
                child: AspectRatio(
                  aspectRatio: 1.6,
                  child: ExcludeSemantics(
                    child: CustomPaint(painter: _AppPicture(widget.mode)),
                  ),
                ),
              ),
            ),
            const SizedBox(height: Dt.s8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (on) ...[
                  Icon(AppIcons.chosen, size: 16, color: c.text),
                  const SizedBox(width: Dt.s4),
                ],
                Flexible(
                  child: TrText(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label.copyWith(
                      color: on ? c.text : c.textMuted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Dt.s4),
          ],
        ),
      ),
    );
  }
}

/// The app, very small: its menu, a banner and a few cards, in the light or
/// dark colours; for System one half in each.
class _AppPicture extends CustomPainter {
  const _AppPicture(this.mode);

  final ThemeMode mode;

  @override
  void paint(Canvas canvas, Size size) {
    if (mode != ThemeMode.system) {
      final dark = mode == ThemeMode.dark;
      _draw(canvas, size, dark ? Brightness.dark : Brightness.light);
      return;
    }
    _draw(canvas, size, Brightness.light);
    canvas
      ..save()
      ..clipPath(
        Path()
          ..moveTo(size.width * .62, 0)
          ..lineTo(size.width, 0)
          ..lineTo(size.width, size.height)
          ..lineTo(size.width * .38, size.height)
          ..close(),
      );
    _draw(canvas, size, Brightness.dark);
    canvas.restore();
  }

  void _draw(Canvas canvas, Size size, Brightness brightness) {
    final c = Clarity.forBrightness(brightness);
    // The banner is the logo's navy in both.
    final navy = Clarity.light.accent;
    // Drawn on a page of 160 × 100.
    final u = size.width / 160;
    void box(
      double x,
      double y,
      double w,
      double h,
      Color color, [
      double r = 2,
      Color? edge,
    ]) {
      final shape = RRect.fromRectAndRadius(
        Rect.fromLTWH(x * u, y * u, w * u, h * u),
        Radius.circular(r * u),
      );
      canvas.drawRRect(shape, Paint()..color = color);
      if (edge != null) {
        canvas.drawRRect(
          shape,
          Paint()
            ..color = edge
            ..style = PaintingStyle.stroke
            ..strokeWidth = u,
        );
      }
    }

    canvas.drawRect(Offset.zero & size, Paint()..color = c.chrome);
    box(8, 10, 10, 10, navy, 3);
    box(11, 13, 4, 4, Clarity.gold);
    for (final y in const [30.0, 40.0, 50.0]) {
      box(8, y, 14, 3, y == 30 ? c.textMuted : c.borderStrong, 1.5);
    }
    box(30, 5, 140, 100, c.bg, 5);
    box(38, 13, 114, 26, navy, 4, c.border);
    box(44, 19, 34, 4, Clarity.light.onAccent, 2);
    box(44, 28, 18, 6, Clarity.gold);
    box(38, 45, 54, 60, c.surface, 4, c.border);
    box(98, 45, 54, 60, c.surface, 4, c.border);
    for (final x in const [44.0, 104.0]) {
      box(x, 52, 22, 4, c.text);
      box(x, 62, 40, 3, c.borderStrong, 1.5);
      box(x, 71, 30, 3, c.borderStrong, 1.5);
      box(x, 80, 36, 3, c.borderStrong, 1.5);
    }
  }

  @override
  bool shouldRepaint(_AppPicture old) => old.mode != mode;
}
