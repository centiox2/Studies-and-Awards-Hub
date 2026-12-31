import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/converter/converter_state.dart';
import '../../services/converter/marks.dart';
import '../../services/converter/pictures.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/motion.dart';
import 'page_editor.dart';
import 'take_drag.dart';
import '../../l10n/words.dart';

/// Draws black boxes over details on the pages of [item].
Future<void> showCoverEditor(BuildContext context, ConverterItem item) =>
    showAppDialog<void>(
      context: context,
      page: true,
      barrierDismissible: false,
      builder: (_) => _CoverEditor(item),
    );

class _CoverEditor extends ConsumerStatefulWidget {
  const _CoverEditor(this.item);
  final ConverterItem item;

  @override
  ConsumerState<_CoverEditor> createState() => _CoverEditorState();
}

class _CoverEditorState extends ConsumerState<_CoverEditor> {
  bool _draw = true;
  int? _chosen;

  /// The box being drawn: its page, and two corners (0 to 1).
  (int, Offset, Offset)? _now;

  int get _id => widget.item.id;
  int get _pages =>
      widget.item.kind == FileKind.pdf ? widget.item.pages.length : 1;
  List<Cover> get _covers =>
      ref.read(converterProvider).covers[_id] ?? const [];
  void _set(List<Cover> covers) =>
      ref.read(converterProvider.notifier).setCovers(_id, covers);

  int _nextId() => _covers.fold(0, (a, c) => math.max(a, c.id)) + 1;

  static Offset _part(Offset at, Size size) => Offset(
    (at.dx / size.width).clamp(0.0, 1.0),
    (at.dy / size.height).clamp(0.0, 1.0),
  );

  void _finish(Size size) {
    final now = _now;
    if (now == null) return;
    final (page, a, b) = now;
    final r = Rect.fromPoints(a, b);
    setState(() => _now = null);
    // A tap isn't a box.
    if (r.width * size.width < 5 || r.height * size.height < 4) return;
    final id = _nextId();
    _set([..._covers, Cover(id, page, r.left, r.top, r.width, r.height)]);
    setState(() => _chosen = id);
  }

  void _remove(int id) {
    _set([
      for (final c in _covers)
        if (c.id != id) c,
    ]);
    setState(() => _chosen = null);
  }

  void _everywhere(Cover c) {
    var id = _nextId();
    _set([
      ..._covers,
      for (var p = 0; p < _pages; p++)
        if (p != c.page &&
            !_covers.any((x) => x.page == p && x.x == c.x && x.y == c.y))
          Cover(id++, p, c.x, c.y, c.width, c.height),
    ]);
    setState(() => _spread = c.id);
  }

  /// Just put on every page: said instead of the hint.
  int? _spread;

  @override
  Widget build(BuildContext context) {
    final covers =
        ref.watch(converterProvider.select((s) => s.covers[_id])) ?? const [];
    final chosen = covers.where((c) => c.id == _chosen).firstOrNull;
    // A finger both draws and scrolls; a mouse has its wheel.
    final touch =
        !AppLayout.sidebar(context) ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    return PageEditor(
      key: const ValueKey('cover-editor'),
      item: widget.item,
      title: 'Black out details',
      hint: chosen != null && chosen.id == _spread
          ? 'It’s on every page now.'
          : _draw
          ? 'Drag over what has to go. What’s under a box can’t be brought '
                'back in the copy; your original stays as it is.'
          : 'Scroll to the place, then choose Draw boxes again.',
      tools: [
        if (touch) ...[
          EditorTool(
            key: const ValueKey('cover-draw'),
            label: 'Draw boxes',
            icon: Icons.crop_16_9,
            on: _draw,
            onPressed: () => setState(() => _draw = true),
          ),
          EditorTool(
            key: const ValueKey('cover-scroll'),
            label: 'Scroll',
            icon: Icons.pan_tool_outlined,
            on: !_draw,
            onPressed: () => setState(() => _draw = false),
          ),
        ],
        TextButton(
          key: const ValueKey('cover-undo'),
          onPressed: covers.isEmpty ? null : () => _remove(covers.last.id),
          child: const Text('Undo last'),
        ),
        if (chosen != null) ...[
          if (_pages > 1)
            TextButton(
              key: const ValueKey('cover-everywhere'),
              onPressed: () => _everywhere(chosen),
              child: const Text('On every page'),
            ),
          TextButton(
            key: const ValueKey('cover-remove'),
            onPressed: () => _remove(chosen.id),
            child: const TrText('Remove'),
          ),
        ],
      ],
      over: (context, page, size) {
        final now = _now;
        final view = Stack(
          children: [
            const Positioned.fill(child: SizedBox.expand()),
            for (final x in covers)
              if (x.page == page)
                Positioned(
                  left: x.x * size.width,
                  top: x.y * size.height,
                  width: x.width * size.width,
                  height: x.height * size.height,
                  child: _Box(chosen: x.id == _chosen),
                ),
            if (now != null && now.$1 == page)
              Positioned.fromRect(
                rect: Rect.fromPoints(
                  Offset(now.$2.dx * size.width, now.$2.dy * size.height),
                  Offset(now.$3.dx * size.width, now.$3.dy * size.height),
                ),
                child: const _Box(chosen: true),
              ),
          ],
        );
        Cover? under(Offset at) {
          final p = _part(at, size);
          return covers
              .where(
                (x) =>
                    x.page == page &&
                    Rect.fromLTWH(x.x, x.y, x.width, x.height).contains(p),
              )
              .lastOrNull;
        }

        if (!_draw) {
          return GestureDetector(
            key: ValueKey('cover-page-$page'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) =>
                setState(() => _chosen = under(d.localPosition)?.id),
            child: view,
          );
        }
        return MouseRegion(
          cursor: SystemMouseCursors.precise,
          child: DragBox(
            key: ValueKey('cover-page-$page'),
            onStart: (at) => setState(() {
              _chosen = under(at)?.id;
              final p = _part(at, size);
              _now = (page, p, p);
            }),
            onMove: (_, at) {
              final n = _now;
              if (n != null) {
                setState(() => _now = (n.$1, n.$2, _part(at, size)));
              }
            },
            onEnd: () => _finish(size),
            child: view,
          ),
        );
      },
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.chosen});
  final bool chosen;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Blacked out',
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black,
        border: chosen
            ? Border.all(color: context.clarity.accent, width: 2)
            : null,
      ),
    ),
  );
}
