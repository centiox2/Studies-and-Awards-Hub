import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../services/converter/converter_state.dart';
import '../../services/converter/jpeg.dart';
import '../../services/converter/pictures.dart';

/// Who asked for a page: whether they still want it, and where it goes.
typedef _Asked = (bool Function() wanted, Completer<ui.Image?> to);

/// Small pictures of PDF pages, drawn one at a time as they come into view
/// and kept while their file is on the page.
class PageThumbs {
  PageThumbs(this._draw, {this.side = 300, this.most = 60});

  final Future<Pixels> Function(Uint8List pdf, int page, double dpi) _draw;

  /// Newest use last; the oldest go when there are many.
  final _kept = <(int, int), ui.Image>{};
  final _waiting = <(int, int), (Uint8List, double, List<_Asked>)>{};
  bool _drawing = false;
  bool _closed = false;

  /// How many are kept.
  final int most;

  /// Pixels on a thumbnail's longer side.
  final double side;

  ui.Image? now(int item, int page) {
    final key = (item, page);
    final image = _kept.remove(key);
    if (image != null) _kept[key] = image;
    return image;
  }

  /// The picture of [page] of [item]; null when it can't be drawn, or is no
  /// longer [wanted] when its turn comes. What was asked for last is first.
  Future<ui.Image?> get(
    ConverterItem item,
    int page, {
    bool Function()? wanted,
  }) {
    final done = now(item.id, page);
    if (done != null) return Future.value(done);
    final (w, h) = item.pages[page];
    final c = Completer<ui.Image?>();
    final key = (item.id, page);
    final before = _waiting.remove(key)?.$3 ?? const [];
    _waiting[key] = (
      item.bytes,
      side / (w > h ? w : h) * 72,
      [...before, (wanted ?? () => true, c)],
    );
    unawaited(_work());
    return c.future;
  }

  Future<void> _work() async {
    if (_drawing) return;
    _drawing = true;
    while (_waiting.isNotEmpty && !_closed) {
      final key = _waiting.keys.last;
      final (pdf, dpi, asked) = _waiting.remove(key)!;
      // Scrolled away before its turn: not drawn.
      if (!asked.any((a) => a.$1())) {
        for (final (_, c) in asked) {
          c.complete(null);
        }
        continue;
      }
      ui.Image? image;
      try {
        final px = await _draw(pdf, key.$2, dpi);
        final made = Completer<ui.Image>();
        ui.decodeImageFromPixels(
          px.rgba,
          px.width,
          px.height,
          ui.PixelFormat.rgba8888,
          made.complete,
        );
        image = await made.future;
      } catch (_) {
        // Shown as a page that can't be seen here.
      }
      if (_closed) {
        image?.dispose();
        break;
      }
      if (image != null) {
        _kept[key] = image;
        while (_kept.length > most) {
          _kept.remove(_kept.keys.first)!.dispose();
        }
      }
      for (final (_, c) in asked) {
        c.complete(image);
      }
    }
    _drawing = false;
  }

  /// Forgets files that were taken out.
  void keepOnly(Set<int> items) {
    _kept.removeWhere((k, image) {
      if (items.contains(k.$1)) return false;
      image.dispose();
      return true;
    });
    _waiting.removeWhere((k, _) => !items.contains(k.$1));
  }

  void dispose() {
    _closed = true;
    keepOnly(const {});
  }
}

/// A page or picture on white, as big as fits, turned by [turn].
class ThumbView extends StatefulWidget {
  const ThumbView({
    super.key,
    required this.thumbs,
    required this.item,
    this.page,
    this.turn = 0,
    this.small = false,
  });

  final PageThumbs thumbs;
  final ConverterItem item;
  final int? page;
  final int turn;

  /// In a list row: no shadow, and an icon when there's nothing to see.
  final bool small;

  @override
  State<ThumbView> createState() => _ThumbViewState();
}

class _ThumbViewState extends State<ThumbView> {
  ui.Image? _image;
  bool _failed = false;

  bool get _pdf => widget.item.kind == FileKind.pdf;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ThumbView old) {
    super.didUpdateWidget(old);
    if (old.item.id != widget.item.id || old.page != widget.page) {
      _drop();
      _failed = false;
      _load();
    }
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  void _drop() {
    _image?.dispose();
    _image = null;
  }

  void _load() {
    final page = widget.page ?? 0;
    if (!_pdf || page >= widget.item.pages.length) return;
    final item = widget.item.id;
    final now = widget.thumbs.now(item, page);
    if (now != null) {
      _image = now.clone();
      return;
    }
    bool here() =>
        mounted && widget.item.id == item && (widget.page ?? 0) == page;
    widget.thumbs.get(widget.item, page, wanted: here).then((image) {
      if (!here()) return;
      setState(() {
        _image = image?.clone();
        _failed = image == null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final icon = widget.item.locked
        ? Icons.lock_outline
        : widget.item.kind == FileKind.word
        ? Icons.description_outlined
        : widget.item.kind.table
        ? Icons.table_chart_outlined
        : _pdf && widget.item.pages.isEmpty
        ? Icons.picture_as_pdf_outlined
        : null;
    if (icon != null) {
      return Icon(icon, size: widget.small ? 24 : 40, color: c.textSecondary);
    }
    final (w, h) = _pdf
        ? widget.item.pages[(widget.page ?? 0).clamp(
            0,
            widget.item.pages.length - 1,
          )]
        : (widget.item.width.toDouble(), widget.item.height.toDouble());
    final sideways = widget.turn % 180 != 0;
    final Widget picture;
    if (_pdf) {
      picture = _image != null
          ? RawImage(
              image: _image,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.medium,
            )
          : _failed && !widget.small
          ? Center(
              child: Icon(
                Icons.visibility_off_outlined,
                color: Clarity.light.textMuted,
              ),
            )
          : const SizedBox.expand();
    } else {
      picture = ItemPicture(widget.item, side: widget.thumbs.side.toInt());
    }
    return Center(
      child: AspectRatio(
        aspectRatio: sideways ? h / w : w / h,
        child: Container(
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: c.border),
          ),
          color: Colors.white,
          child: RotatedBox(quarterTurns: widget.turn ~/ 90, child: picture),
        ),
      ),
    );
  }
}

/// A picture that was added, no bigger than [side] pixels. Let go with the
/// widget: the cache of pictures would keep the whole file as well.
class ItemPicture extends StatefulWidget {
  const ItemPicture(this.item, {super.key, required this.side});
  final ConverterItem item;
  final int side;

  @override
  State<ItemPicture> createState() => _ItemPictureState();
}

class _ItemPictureState extends State<ItemPicture> {
  late ImageProvider _image = _make();

  ImageProvider _make() => ResizeImage(
    MemoryImage(widget.item.bytes),
    width: widget.side,
    height: widget.side,
    policy: ResizeImagePolicy.fit,
  );

  @override
  void didUpdateWidget(ItemPicture old) {
    super.didUpdateWidget(old);
    if (!identical(old.item.bytes, widget.item.bytes) ||
        old.side != widget.side) {
      _image.evict().ignore();
      _image = _make();
    }
  }

  @override
  void dispose() {
    _image.evict().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Image(
    image: _image,
    fit: BoxFit.fill,
    gaplessPlayback: true,
    filterQuality: FilterQuality.medium,
    errorBuilder: (_, _, _) =>
        Icon(Icons.image_outlined, size: 18, color: Clarity.light.textMuted),
  );
}
