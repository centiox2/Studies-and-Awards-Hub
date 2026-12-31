import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../widgets/app_dialog.dart';
import '../../design/app_theme.dart';
import '../../services/converter/converter_state.dart';
import '../../services/converter/scan/page_finder.dart';
import '../../widgets/motion.dart';
import 'page_thumbs.dart';
import 'take_drag.dart';
import '../../l10n/words.dart';

/// Sets the four corners of the page in a photo by hand.
Future<void> showCornerEditor(BuildContext context, ConverterItem item) =>
    showAppDialog<void>(
      context: context,
      page: true,
      builder: (_) => _CornerEditor(item),
    );

class _CornerEditor extends ConsumerStatefulWidget {
  const _CornerEditor(this.item);
  final ConverterItem item;

  @override
  ConsumerState<_CornerEditor> createState() => _CornerEditorState();
}

class _CornerEditorState extends ConsumerState<_CornerEditor> {
  /// The corner being dragged, and where it is.
  int? _held;

  int get _id => widget.item.id;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final s = ref.watch(converterProvider);
    final notifier = ref.read(converterProvider.notifier);
    final corners = s.corners[_id] ?? PageCorners.whole;
    final turn = s.turns[_id] ?? 0;
    final side = turn % 180 != 0;
    final w = (side ? widget.item.height : widget.item.width).toDouble();
    final h = (side ? widget.item.width : widget.item.height).toDouble();
    final size = MediaQuery.sizeOf(context);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('The page', style: theme.textTheme.titleSmall),
                    Text(
                      'Drag the corners onto the corners of the paper.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('corners-turn'),
                tooltip: 'Turn right',
                onPressed: () => notifier.turnPicture(_id),
                icon: const Icon(Icons.rotate_right, size: 20),
              ),
              const SizedBox(width: 4),
              FilledButton(
                key: const ValueKey('corners-done'),
                onPressed: () => Navigator.of(context).pop(),
                child: const TrText('Done'),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: c.borderSubtle),
        Expanded(
          child: ColoredBox(
            color: c.chrome,
            child: LayoutBuilder(
              builder: (context, box) {
                final fit = math.min(
                  (box.maxWidth - 48) / w,
                  (box.maxHeight - 48) / h,
                );
                final view = Size(w * fit, h * fit);
                Offset at(int i) => Offset(
                  corners.points[i].$1 * view.width,
                  corners.points[i].$2 * view.height,
                );
                final held = _held;
                return Center(
                  child: SizedBox.fromSize(
                    size: view,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: RotatedBox(
                            quarterTurns: turn ~/ 90,
                            child: ItemPicture(widget.item, side: 1600),
                          ),
                        ),
                        Positioned.fill(
                          child: CustomPaint(
                            painter: CornersPainter(corners, c.accent),
                          ),
                        ),
                        for (var i = 0; i < 4; i++)
                          Positioned(
                            left: at(i).dx - 24,
                            top: at(i).dy - 24,
                            child: _Handle(
                              key: ValueKey('corner-$i'),
                              label: const [
                                'Top left corner',
                                'Top right corner',
                                'Bottom right corner',
                                'Bottom left corner',
                              ][i],
                              held: held == i,
                              onStart: () => setState(() => _held = i),
                              onEnd: () => setState(() => _held = null),
                              onMove: (by) {
                                final now =
                                    ref.read(converterProvider).corners[_id] ??
                                    PageCorners.whole;
                                final (x, y) = now.points[i];
                                notifier.setCorners(
                                  _id,
                                  now.moved(
                                    i,
                                    x + by.dx / view.width,
                                    y + by.dy / view.height,
                                  ),
                                );
                              },
                            ),
                          ),
                        // What's under the finger, larger.
                        if (held != null)
                          Positioned(
                            left: (at(held).dx - 60).clamp(
                              0.0,
                              math.max(0.0, view.width - 120),
                            ),
                            top: at(held).dy > 170
                                ? at(held).dy - 170
                                : at(held).dy + 50,
                            child: IgnorePointer(
                              child: _Loupe(
                                item: widget.item,
                                turn: turn,
                                view: view,
                                at: at(held),
                                color: c.accent,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Divider(height: 1, color: c.borderSubtle),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(
            spacing: 8,
            children: [
              TextButton(
                key: const ValueKey('corners-whole'),
                onPressed: () => notifier.setCorners(_id, PageCorners.whole),
                child: const Text('Use the whole picture'),
              ),
              TextButton(
                key: const ValueKey('corners-find'),
                onPressed: () => notifier.findAgain(_id),
                child: const Text('Find it again'),
              ),
            ],
          ),
        ),
      ],
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: FocusScope(
        autofocus: true,
        child: size.width < 700
            ? Scaffold(
                key: const ValueKey('corner-editor'),
                body: OwnPhoneBar(child: SafeArea(child: body)),
              )
            : Dialog(
                key: const ValueKey('corner-editor'),
                insetPadding: const EdgeInsets.all(24),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  width: (size.width * .8).clamp(560.0, 900.0),
                  height: size.height * .9,
                  child: body,
                ),
              ),
      ),
    );
  }
}

class _Handle extends StatelessWidget {
  const _Handle({
    super.key,
    required this.label,
    required this.held,
    required this.onStart,
    required this.onEnd,
    required this.onMove,
  });
  final String label;
  final bool held;
  final VoidCallback onStart;
  final VoidCallback onEnd;
  final void Function(Offset by) onMove;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return CallbackShortcuts(
      bindings: {
        for (final (key, by) in const [
          (LogicalKeyboardKey.arrowLeft, Offset(-2, 0)),
          (LogicalKeyboardKey.arrowRight, Offset(2, 0)),
          (LogicalKeyboardKey.arrowUp, Offset(0, -2)),
          (LogicalKeyboardKey.arrowDown, Offset(0, 2)),
        ])
          SingleActivator(key): () => onMove(by),
      },
      child: Focus(
        child: Builder(
          builder: (context) => Semantics(
            label: label,
            child: DragBox(
              onStart: (_) {
                Focus.of(context).requestFocus();
                onStart();
              },
              onMove: (by, _) => onMove(by),
              onEnd: onEnd,
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: SizedBox.square(
                  dimension: 48,
                  child: Center(
                    child: Container(
                      width: held ? 12 : 20,
                      height: held ? 12 : 20,
                      decoration: BoxDecoration(
                        color: held ? Colors.transparent : c.accent,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Focus.of(context).hasFocus && !held
                              ? c.focus
                              : Colors.white,
                          width: 2.5,
                        ),
                      ),
                    ),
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

class _Loupe extends StatelessWidget {
  const _Loupe({
    required this.item,
    required this.turn,
    required this.view,
    required this.at,
    required this.color,
  });
  final ConverterItem item;
  final int turn;
  final Size view;
  final Offset at;
  final Color color;

  @override
  Widget build(BuildContext context) {
    const size = 120.0, zoom = 3.0;
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.black,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: size / 2 - 2 - at.dx * zoom,
            top: size / 2 - 2 - at.dy * zoom,
            width: view.width * zoom,
            height: view.height * zoom,
            child: RotatedBox(
              quarterTurns: turn ~/ 90,
              child: ItemPicture(item, side: 1600),
            ),
          ),
          Center(
            child: SizedBox.square(
              dimension: 26,
              child: CustomPaint(painter: _CrossPainter(color)),
            ),
          ),
        ],
      ),
    );
  }
}

class _CrossPainter extends CustomPainter {
  const _CrossPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (paint, width) in [(Colors.white, 3.0), (color, 1.4)]) {
      final pen = Paint()
        ..color = paint
        ..strokeWidth = width;
      canvas
        ..drawLine(
          Offset(size.width / 2, 0),
          Offset(size.width / 2, size.height),
          pen,
        )
        ..drawLine(
          Offset(0, size.height / 2),
          Offset(size.width, size.height / 2),
          pen,
        );
    }
  }

  @override
  bool shouldRepaint(_CrossPainter old) => old.color != color;
}

/// The page's outline over its photo, with the rest darker.
class CornersPainter extends CustomPainter {
  const CornersPainter(this.corners, this.color, {this.width = 2});
  final PageCorners corners;
  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    if (corners.isWhole) return;
    final path = Path()
      ..addPolygon([
        for (final (x, y) in corners.points)
          Offset(x * size.width, y * size.height),
      ], true);
    canvas
      ..drawPath(
        Path.combine(
          PathOperation.difference,
          Path()..addRect(Offset.zero & size),
          path,
        ),
        Paint()..color = const Color(0x73000000),
      )
      ..drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width,
      );
  }

  @override
  bool shouldRepaint(CornersPainter old) =>
      old.corners != corners || old.color != color;
}
