import 'dart:convert';

import '../../widgets/parts/parts.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/app_theme.dart';
import '../../services/photo_text_types.dart' show maxPhotoEdge;
import '../../state/app_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/pdf_pages.dart';
import '../../l10n/words.dart';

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

  /// How many pages a PDF has, as they're counted.
  int _pages = 0;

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
    // Closed: its picture leaves memory now, not when the cache fills.
    _photo?.evict();
    super.dispose();
  }

  Future<void> _fetch() async {
    try {
      final bytes = await widget.load();
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        _error = null;
        if (_kind == PreviewKind.image) {
          _photo = ResizeImage(
            MemoryImage(bytes),
            width: maxPhotoEdge,
            height: maxPhotoEdge,
            policy: ResizeImagePolicy.fit,
          );
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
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
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          [
                            widget.file.sizeText,
                            if (widget.file.userName.isNotEmpty)
                              widget.file.userName,
                            if (_kind == PreviewKind.pdf && _pages > 0)
                              '$_pages page${_pages == 1 ? '' : 's'}'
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
                      label: const TrText('Save a copy'),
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
                      label: const TrText('Open in app'),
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

  /// The most of a text file that's laid out: a long list or log would hold
  /// the app up. All of it is in the file itself.
  static const _mostText = 200000;

  static String _beginning(Uint8List bytes) => bytes.length <= _mostText
      ? utf8.decode(bytes, allowMalformed: true)
      : '${utf8.decode(Uint8List.sublistView(bytes, 0, _mostText), allowMalformed: true)}'
            '…\n\n${tr('This is only the beginning. Use Open in app to see all of it.')}';

  Widget _body(ThemeData theme, Clarity c) {
    final bytes = _bytes;
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: bytes == null
              ? LoadFailed(
                  widget.describe?.call(_error!) ??
                      'The file couldn’t be read. Check the internet.',
                  key: const ValueKey('file-preview-error'),
                  centered: true,
                  onRetry: _fetch,
                )
              : TrText(
                  'This file can’t be shown here. Use Open in app instead.',
                  key: const ValueKey('file-preview-error'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: c.textMuted,
                  ),
                ),
        ),
      );
    }
    if (bytes == null) {
      return const AppLoading();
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
              errorBuilder: (_, _, _) => TrText(
                'This photo can’t be shown here. Use Open in app.',
                style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
              ),
            ),
          ),
        );
      case PreviewKind.pdf:
        return PdfPages(
          key: const ValueKey('file-preview-pdf'),
          bytes: bytes,
          onPages: (pages, all) => setState(() {
            _pages = pages;
            _pdfDone = all;
          }),
          // Read, but no pages came out of it.
          empty: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: TrText(
                'This PDF can’t be shown here. Use Open in app instead.',
                key: const ValueKey('file-preview-pdf-empty'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
              ),
            ),
          ),
        );
      case PreviewKind.text:
        return SingleChildScrollView(
          key: const ValueKey('file-preview-text'),
          padding: const EdgeInsets.all(20),
          child: SelectableText(
            _beginning(bytes),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontFamily: 'monospace',
              fontSize: AppText.cell.fontSize,
              height: 1.5,
            ),
          ),
        );
      case PreviewKind.none:
        return Center(
          child: TrText(
            'No preview for this kind of file. Use Open in app.',
            style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
          ),
        );
    }
  }
}
