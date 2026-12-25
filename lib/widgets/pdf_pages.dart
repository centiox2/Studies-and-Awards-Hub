import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

/// Draws pages of a PDF.
typedef PdfDraw = Stream<PdfRaster> Function(
  Uint8List document, {
  List<int>? pages,
  double dpi,
});

/// A PDF, page under page. Only the pages on the screen (and just beside
/// it) are drawn, one at a time, and let go once scrolled away: a long file
/// takes no more memory than a short one. All of them used to be drawn at
/// once: about 5 MB a page, and 100 MB for one scanned as big as a poster.
class PdfPages extends StatefulWidget {
  const PdfPages({
    super.key,
    required this.bytes,
    required this.empty,
    this.onPages,
  });

  final Uint8List bytes;

  /// Shown when no page can be drawn.
  final Widget empty;

  /// How many pages there are so far, and whether that's all.
  final void Function(int pages, bool all)? onPages;

  /// What draws them (replaced in tests).
  @visibleForTesting
  static PdfDraw draw = Printing.raster;

  /// How sharp: an A4 page is 909 pixels wide…
  static const dpi = 110.0;

  /// …but no page has more than this along its longer side.
  static const longest = 1800;

  /// Enough to tell the pages and their shapes.
  static const _outline = 12.0;

  /// How sharp a page is drawn whose longer side is [side] in the outline.
  static double dpiFor(int side) =>
      math.min(dpi, longest / math.max(side, 1) * _outline);

  @override
  State<PdfPages> createState() => _PdfPagesState();
}

class _PdfPagesState extends State<PdfPages> {
  /// The pages' sizes in the outline, as they come.
  final _sizes = <(int, int)>[];
  bool _all = false;
  StreamSubscription<PdfRaster>? _outline;

  /// One page is drawn at a time.
  Future<void> _line = Future.value();

  @override
  void initState() {
    super.initState();
    _outline = PdfPages.draw(widget.bytes, dpi: PdfPages._outline).listen(
      (page) {
        _sizes.add((math.max(page.width, 1), math.max(page.height, 1)));
        _tell();
      },
      onError: (_) => _done(),
      onDone: _done,
      cancelOnError: true,
    );
  }

  void _done() {
    if (_all) return;
    _all = true;
    _tell();
  }

  void _tell() {
    if (!mounted) return;
    setState(() {});
    widget.onPages?.call(_sizes.length, _all);
  }

  @override
  void dispose() {
    _outline?.cancel();
    super.dispose();
  }

  /// Page [i], unless it's no longer [wanted] when its turn comes.
  Future<ui.Image?> _page(int i, bool Function() wanted) {
    final (w, h) = _sizes[i];
    final turn = _line.then((_) async {
      if (!mounted || !wanted()) return null;
      ui.Image? image;
      await for (final page in PdfPages.draw(
        widget.bytes,
        pages: [i],
        dpi: PdfPages.dpiFor(math.max(w, h)),
      )) {
        image ??= await page.toImage();
      }
      return image;
    });
    _line = turn.then<void>((_) {}, onError: (_) {});
    return turn;
  }

  @override
  Widget build(BuildContext context) {
    if (_sizes.isEmpty) {
      return _all
          ? widget.empty
          : const Center(child: CircularProgressIndicator());
    }
    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: _sizes.length + (_all ? 0 : 1),
      separatorBuilder: (_, _) => const SizedBox(height: 16),
      itemBuilder: (context, i) {
        if (i == _sizes.length) {
          return const Center(child: CircularProgressIndicator());
        }
        final (w, h) = _sizes[i];
        return Center(
          child: ConstrainedBox(
            // No wider than it is at [PdfPages.dpi].
            constraints: BoxConstraints(
              maxWidth: math.min(
                860,
                w * PdfPages.dpiFor(math.max(w, h)) / PdfPages._outline,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .18),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: AspectRatio(
                aspectRatio: w / h,
                child: _PdfPage(
                  key: ValueKey('pdf-page-$i'),
                  number: i + 1,
                  load: (wanted) => _page(i, wanted),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PdfPage extends StatefulWidget {
  const _PdfPage({super.key, required this.number, required this.load});

  final int number;
  final Future<ui.Image?> Function(bool Function() wanted) load;

  @override
  State<_PdfPage> createState() => _PdfPageState();
}

class _PdfPageState extends State<_PdfPage> {
  ui.Image? _image;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    ui.Image? image;
    try {
      image = await widget.load(() => mounted);
    } catch (_) {
      // Said on the page.
    }
    if (!mounted) {
      image?.dispose();
      return;
    }
    setState(() {
      _image = image;
      _failed = image == null;
    });
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const Center(
        child: Text(
          'This page can’t be shown here.',
          // On white paper, in dark mode too.
          style: TextStyle(color: Color(0xFF66656E)),
        ),
      );
    }
    return Semantics(
      image: true,
      label: 'Page ${widget.number}',
      child: RawImage(
        image: _image,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}
