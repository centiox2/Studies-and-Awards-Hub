import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../widgets/app_dialog.dart';
import '../../design/app_theme.dart';
import '../../services/converter/converter_state.dart';
import '../../services/converter/pictures.dart';
import 'page_thumbs.dart';
import '../../l10n/words.dart';

/// The pages of a file, large, with something to do on each: signing,
/// filling in, blacking out. What's done is kept as it's done, so closing
/// it loses nothing.
class PageEditor extends ConsumerStatefulWidget {
  const PageEditor({
    super.key,
    required this.item,
    required this.title,
    required this.hint,
    required this.tools,
    required this.over,
    this.scroll,
  });

  final ConverterItem item;
  final String title;

  /// What to do now.
  final String hint;

  /// The buttons over the pages.
  final List<Widget> tools;

  /// What lies over page [page], which is [size] on the screen.
  final Widget Function(BuildContext context, int page, Size size) over;

  /// To bring a page into view from outside.
  final PageEditorScroll? scroll;

  @override
  ConsumerState<PageEditor> createState() => _PageEditorState();
}

/// Brings a place on a page into view.
class PageEditorScroll {
  _PageEditorState? _state;

  /// [y]: how far down page [page], 0 to 1.
  void to(int page, double y) => _state?._show(page, y);
}

class _PageEditorState extends ConsumerState<PageEditor> {
  late final _pages = PageThumbs(
    (pdf, page, dpi) =>
        ref.read(converterToolsProvider).drawPage(pdf, page, dpi),
    side: 1700,
    most: 4,
  );
  final _down = ScrollController();
  final _across = ScrollController();
  double _zoom = 1;
  double _width = 0;

  @override
  void initState() {
    super.initState();
    widget.scroll?._state = this;
  }

  @override
  void dispose() {
    widget.scroll?._state = null;
    _pages.dispose();
    _down.dispose();
    _across.dispose();
    super.dispose();
  }

  List<(double, double)> get _sizes => widget.item.kind == FileKind.pdf
      ? widget.item.pages
      : [(widget.item.width.toDouble(), widget.item.height.toDouble())];

  double _high(int page) {
    final (w, h) = _sizes[page];
    return (_width * h / w).clamp(20.0, 12000.0);
  }

  static const _gap = 16.0;

  void _show(int page, double y) {
    if (!_down.hasClients) return;
    var top = _gap;
    for (var i = 0; i < page; i++) {
      top += _high(i) + _gap;
    }
    final view = _down.position.viewportDimension;
    final at = (top + _high(page) * y - view * .4).clamp(
      0.0,
      _down.position.maxScrollExtent,
    );
    // It's in view already: no jumping about.
    if ((at - _down.offset).abs() < view * .25) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _down.jumpTo(at);
    } else {
      _down.animateTo(
        at,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  void _zoomBy(double by) {
    final next = (_zoom * by).clamp(1.0, 4.0);
    if (next == _zoom) return;
    // The middle of what's looked at stays there.
    final d = _down.hasClients ? _down.position : null;
    final a = _across.hasClients ? _across.position : null;
    final y = d == null
        ? 0.0
        : (d.pixels + d.viewportDimension / 2) * next / _zoom;
    final x = a == null
        ? 0.0
        : (a.pixels + a.viewportDimension / 2) * next / _zoom;
    setState(() => _zoom = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_down.hasClients) {
        final p = _down.position;
        _down.jumpTo(
          (y - p.viewportDimension / 2).clamp(0.0, p.maxScrollExtent),
        );
      }
      if (_across.hasClients) {
        final p = _across.position;
        _across.jumpTo(
          (x - p.viewportDimension / 2).clamp(0.0, p.maxScrollExtent),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final size = MediaQuery.sizeOf(context);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      widget.item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('editor-smaller'),
                tooltip: 'Smaller',
                onPressed: _zoom > 1 ? () => _zoomBy(1 / 1.4) : null,
                icon: const Icon(Icons.zoom_out, size: 20),
              ),
              IconButton(
                key: const ValueKey('editor-larger'),
                tooltip: 'Larger',
                onPressed: _zoom < 4 ? () => _zoomBy(1.4) : null,
                icon: const Icon(Icons.zoom_in, size: 20),
              ),
              const SizedBox(width: 4),
              FilledButton(
                key: const ValueKey('editor-done'),
                onPressed: () => Navigator.of(context).pop(),
                child: const TrText('Done'),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
        Divider(height: 1, color: c.borderSubtle),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.tools.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: widget.tools,
                ),
              const SizedBox(height: 6),
              Text(
                widget.hint,
                key: const ValueKey('editor-hint'),
                style: theme.textTheme.bodySmall,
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
                final fit = (box.maxWidth - 32).clamp(200.0, 820.0);
                _width = fit * _zoom;
                final wide = math.max(box.maxWidth, _width + 32);
                return Scrollbar(
                  controller: _across,
                  child: SingleChildScrollView(
                    controller: _across,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: wide,
                      height: box.maxHeight,
                      child: ListView.builder(
                        key: const ValueKey('editor-pages'),
                        controller: _down,
                        padding: const EdgeInsets.only(top: _gap),
                        itemCount: _sizes.length,
                        itemBuilder: (context, i) {
                          final at = Size(_width, _high(i));
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: _gap),
                              child: SizedBox.fromSize(
                                key: ValueKey('editor-page-$i'),
                                size: at,
                                child: Stack(
                                  children: [
                                    Positioned.fill(
                                      child: ThumbView(
                                        thumbs: _pages,
                                        item: widget.item,
                                        page: i,
                                      ),
                                    ),
                                    Positioned.fill(
                                      child: widget.over(context, i, at),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            ),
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
                body: OwnPhoneBar(child: SafeArea(child: body)),
              )
            : Dialog(
                insetPadding: const EdgeInsets.all(24),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  width: (size.width * .85).clamp(560.0, 1000.0),
                  height: size.height * .92,
                  child: body,
                ),
              ),
      ),
    );
  }
}

/// A button that's on until something is done with it.
class EditorTool extends StatelessWidget {
  const EditorTool({
    super.key,
    required this.label,
    required this.icon,
    required this.on,
    required this.onPressed,
  });
  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    label: Text(label),
    avatar: Icon(icon, size: 16),
    showCheckmark: false,
    selected: on,
    onSelected: onPressed == null ? null : (_) => onPressed!(),
  );
}
