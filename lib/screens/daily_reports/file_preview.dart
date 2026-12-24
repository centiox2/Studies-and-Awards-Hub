import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import '../../design/app_theme.dart';
import '../../services/photo_text_types.dart' show maxPhotoEdge;
import '../../state/app_state.dart';
import '../../widgets/motion.dart';

/// What a file can be looked at as, inside the app.
enum PreviewKind { image, pdf, text, none }

/// From its name: photos, PDFs and plain text show here; the rest open
/// in the computer's own app.
PreviewKind previewKindOf(String name) {
  final dot = name.lastIndexOf('.');
  final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'bmp' => PreviewKind.image,
    'pdf' => PreviewKind.pdf,
    'txt' || 'csv' || 'md' || 'log' || 'json' => PreviewKind.text,
    _ => PreviewKind.none,
  };
}

/// Shows [file] in a window: a photo (zoom with the wheel or a pinch), a
/// PDF page by page, or text. [load] fetches its bytes; [onOpen] and
/// [onSave] hand them on; [describe] says why they couldn't be fetched.
Future<void> showFilePreview(
  BuildContext context, {
  required ReportFile file,
  required Future<Uint8List> Function() load,
  required Future<void> Function(Uint8List bytes) onOpen,
  required Future<void> Function(Uint8List bytes) onSave,
  String Function(Object error)? describe,
}) => showAppDialog<void>(
  context: context,
  builder: (_) => _Preview(
    file: file,
    load: load,
    onOpen: onOpen,
    onSave: onSave,
    describe: describe,
  ),
);

class _Preview extends StatefulWidget {
  const _Preview({
    required this.file,
    required this.load,
    required this.onOpen,
    required this.onSave,
    this.describe,
  });

  final ReportFile file;
  final Future<Uint8List> Function() load;
  final Future<void> Function(Uint8List bytes) onOpen;
  final Future<void> Function(Uint8List bytes) onSave;
  final String Function(Object error)? describe;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  Uint8List? _bytes;
  Object? _error;

  /// A PDF's pages, drawn as they come.
  final _pages = <ImageProvider>[];

  /// A photo, decoded no bigger than [maxPhotoEdge] a side.
  ImageProvider? _photo;
  bool _pdfDone = false;

  final _zoom = TransformationController();

  /// Opening it or saving a copy didn't work.
  String? _said;

  /// Saving over a file that's open in Word, say, fails: said here.
  Future<void> _hand(
    Future<void> Function(Uint8List bytes) how,
    Uint8List bytes,
    String problem,
  ) async {
    if (_said != null) setState(() => _said = null);
    try {
      await how(bytes);
    } catch (_) {
      if (mounted) setState(() => _said = problem);
    }
  }

  PreviewKind get _kind => previewKindOf(widget.file.name);

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _zoom.dispose();
    // Closed: its pictures leave memory now, not when the cache fills.
    for (final page in _pages) {
      page.evict();
    }
    _photo?.evict();
    super.dispose();
  }

  Future<void> _fetch() async {
    try {
      final bytes = await widget.load();
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        if (_kind == PreviewKind.image) {
          _photo = ResizeImage(
            MemoryImage(bytes),
            width: maxPhotoEdge,
            height: maxPhotoEdge,
            policy: ResizeImagePolicy.fit,
          );
        }
      });
      if (_kind == PreviewKind.pdf) await _render(bytes);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _render(Uint8List bytes) async {
    try {
      await for (final page in Printing.raster(bytes, dpi: 110)) {
        final png = await page.toPng();
        if (!mounted) return;
        setState(() => _pages.add(MemoryImage(png)));
      }
    } catch (e) {
      if (mounted && _pages.isEmpty) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _pdfDone = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final size = MediaQuery.sizeOf(context);
    final bytes = _bytes;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Dialog(
        key: const ValueKey('file-preview'),
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: (size.width * .9).clamp(320.0, 1100.0),
          height: size.height * .88,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 8, 10),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final info = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          [
                            widget.file.sizeText,
                            if (widget.file.userName.isNotEmpty)
                              widget.file.userName,
                            if (_kind == PreviewKind.pdf && _pages.isNotEmpty)
                              '${_pages.length} page${_pages.length == 1 ? '' : 's'}'
                                  '${_pdfDone ? '' : '…'}',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ],
                    );
                    final save = TextButton.icon(
                      key: const ValueKey('file-preview-save'),
                      onPressed: bytes == null
                          ? null
                          : () => _hand(
                              widget.onSave,
                              bytes,
                              'The copy couldn’t be saved. If a file by '
                              'that name is open, close it or choose '
                              'another name.',
                            ),
                      icon: const Icon(Icons.download_outlined, size: 18),
                      label: const Text('Save a copy'),
                    );
                    final open = FilledButton.tonalIcon(
                      key: const ValueKey('file-preview-open'),
                      onPressed: bytes == null
                          ? null
                          : () => _hand(
                              widget.onOpen,
                              bytes,
                              'It couldn’t be opened. Try Save a copy.',
                            ),
                      icon: const Icon(Icons.open_in_new, size: 18),
                      label: const Text('Open in app'),
                    );
                    final close = IconButton(
                      key: const ValueKey('file-preview-close'),
                      tooltip: 'Close (Esc)',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    );
                    // On a phone the name gets its own line and the two
                    // buttons sit under it, so nothing is squeezed.
                    if (box.maxWidth < 520) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(child: info),
                              close,
                            ],
                          ),
                          const SizedBox(height: 6),
                          Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: Row(
                              children: [
                                Expanded(child: save),
                                const SizedBox(width: 8),
                                Expanded(child: open),
                              ],
                            ),
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: info),
                        save,
                        const SizedBox(width: 4),
                        open,
                        const SizedBox(width: 4),
                        close,
                      ],
                    );
                  },
                ),
              ),
              if (_said case final said?)
                Padding(
                  key: const ValueKey('file-preview-said'),
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                  child: Text(
                    said,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.negativeFg,
                    ),
                  ),
                ),
              Divider(height: 1, color: c.borderSubtle),
              Expanded(
                child: ColoredBox(color: c.chrome, child: _body(theme, c)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(ThemeData theme, Clarity c) {
    final bytes = _bytes;
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            bytes == null && widget.describe != null
                ? widget.describe!(_error!)
                : 'This file can’t be shown here. Use Open in app instead.',
            key: const ValueKey('file-preview-error'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
          ),
        ),
      );
    }
    if (bytes == null) {
      return const Center(child: CircularProgressIndicator());
    }
    switch (_kind) {
      case PreviewKind.image:
        return InteractiveViewer(
          key: const ValueKey('file-preview-image'),
          transformationController: _zoom,
          minScale: .5,
          maxScale: 8,
          child: Center(
            child: Image(
              image: _photo!,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => Text(
                'This photo can’t be shown here. Use Open in app.',
                style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
              ),
            ),
          ),
        );
      case PreviewKind.pdf:
        if (_pages.isEmpty && _pdfDone) {
          // Read, but no pages came out of it.
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'This PDF can’t be shown here. Use Open in app instead.',
                key: const ValueKey('file-preview-pdf-empty'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
              ),
            ),
          );
        }
        if (_pages.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView.separated(
          key: const ValueKey('file-preview-pdf'),
          padding: const EdgeInsets.all(20),
          itemCount: _pages.length + (_pdfDone ? 0 : 1),
          separatorBuilder: (_, _) => const SizedBox(height: 16),
          itemBuilder: (context, i) => i == _pages.length
              ? const Center(child: CircularProgressIndicator())
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 860),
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
                      child: Image(image: _pages[i]),
                    ),
                  ),
                ),
        );
      case PreviewKind.text:
        return SingleChildScrollView(
          key: const ValueKey('file-preview-text'),
          padding: const EdgeInsets.all(20),
          child: SelectableText(
            utf8.decode(bytes, allowMalformed: true),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontFamily: 'monospace',
              fontSize: 13,
              height: 1.5,
            ),
          ),
        );
      case PreviewKind.none:
        return Center(
          child: Text(
            'No preview for this kind of file. Use Open in app.',
            style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
          ),
        );
    }
  }
}
