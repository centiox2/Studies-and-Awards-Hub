import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';

import '../../widgets/app_dialog.dart';
import '../../design/app_theme.dart';
import '../../services/export_actions.dart' show deliverFile;
import '../../services/grid_print.dart';
import '../../services/print_fonts.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/app_select.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import '../daily_reports/report_style.dart';
import '../../l10n/words.dart';
import '../../services/plain_error.dart';

/// Shows [job] as it will be printed, with the paper and the buttons. For
/// a record, [job] is asked for with or without its empty fields.
Future<void> showGridPrint(
  BuildContext context,
  GridPrintJob Function(bool empty) job,
) => showAppDialog<void>(
  context: context,
  page: true,
  builder: (_) => GridPrintDialog(job: job),
);

/// What the print page does with the PDF (replaced in tests).
class GridPrintOutput {
  const GridPrintOutput();

  Future<GridPrinted> make(GridPrintJob job, GridPrintLayout layout) async =>
      gridPrintPdf(job, layout, await PrintFonts.load());

  /// The first [pages] pages as pictures, one by one.
  Stream<Uint8List> preview(Uint8List pdf, int pages) => Printing.raster(
    pdf,
    pages: [for (var i = 0; i < pages; i++) i],
    dpi: 110,
  ).asyncMap((page) => page.toPng());

  Future<({bool print, bool share})> abilities() async {
    final info = await Printing.info();
    return (print: info.canPrint, share: info.canShare);
  }

  Future<void> print(Uint8List pdf, String name, GridPrintLayout layout) =>
      Printing.layoutPdf(
        onLayout: (_) async => pdf,
        name: name,
        format: layout.format,
        // The pages are made already, for this paper.
        dynamicLayout: false,
      );

  Future<void> share(Uint8List pdf, String fileName) =>
      Printing.sharePdf(bytes: pdf, filename: fileName);

  Future<void> save(BuildContext context, Uint8List pdf, String fileName) =>
      deliverFile(
        context,
        dialogTitle: 'Save as PDF',
        fileName: fileName,
        extension: 'pdf',
        bytes: pdf,
      );
}

final gridPrintOutputProvider = Provider<GridPrintOutput>(
  (_) => const GridPrintOutput(),
);

/// The pages on the left; the paper, what fits on it and the buttons on the
/// right (under each other on phones).
class GridPrintDialog extends ConsumerStatefulWidget {
  const GridPrintDialog({super.key, required this.job});
  final GridPrintJob Function(bool empty) job;

  @override
  ConsumerState<GridPrintDialog> createState() => _GridPrintDialogState();
}

class _GridPrintDialogState extends ConsumerState<GridPrintDialog> {
  /// Pages shown before printing.
  static const _seen = 8;

  bool _empty = false;
  late GridPrintJob _job = widget.job(false);

  /// As it was set last, for the next table; a record goes on upright paper.
  static GridPrintLayout _last = const GridPrintLayout();
  late GridPrintLayout _layout = _job.record
      ? _last.copyWith(landscape: false)
      : _last;

  Uint8List? _pdf;
  int _pages = 0;
  List<Uint8List> _pictures = const [];
  bool _previewFailed = false;
  String? _error;
  bool _busy = false;
  ({bool print, bool share}) _can = (print: true, share: false);
  StreamSubscription<Uint8List>? _drawing;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    ref.read(gridPrintOutputProvider).abilities().then((can) {
      if (mounted) setState(() => _can = can);
    }, onError: (_) {}).ignore();
    unawaited(_make());
  }

  @override
  void dispose() {
    _drawing?.cancel();
    super.dispose();
  }

  Future<void> _make() async {
    final run = ++_run;
    final output = ref.read(gridPrintOutputProvider);
    unawaited(_drawing?.cancel());
    setState(() {
      _pdf = null;
      _pictures = const [];
      _previewFailed = false;
      _error = null;
    });
    try {
      final made = await output.make(_job, _layout);
      if (!mounted || run != _run) return;
      final bytes = Uint8List.fromList(made.bytes);
      setState(() {
        _pdf = bytes;
        _pages = made.pages;
      });
      void failed([Object? _]) {
        if (mounted && run == _run && _pictures.isEmpty) {
          setState(() => _previewFailed = true);
        }
      }

      _drawing = output
          .preview(bytes, math.min(_seen, made.pages))
          .listen(
            (png) {
              if (mounted && run == _run) {
                setState(() => _pictures = [..._pictures, png]);
              }
            },
            onError: failed,
            onDone: failed,
            cancelOnError: true,
          );
    } catch (e) {
      if (mounted && run == _run) {
        setState(
          () => _error =
              'Couldn’t make the pages. ${plainError('grid print dialog', e)}',
        );
      }
    }
  }

  void _set(GridPrintLayout layout) {
    _layout = layout;
    // A record's upright page isn't what tables go on.
    _last = layout.copyWith(landscape: _job.record ? _last.landscape : null);
    unawaited(_make());
  }

  Future<void> _do(Future<void> Function(Uint8List pdf) act) async {
    final pdf = _pdf;
    if (pdf == null || _busy) return;
    setState(() => _busy = true);
    try {
      await act(pdf);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Couldn’t finish that. ${plainError('grid print dialog', e)}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final size = MediaQuery.sizeOf(context);
    final page = !AppLayout.sidebar(context);
    return ReportTheme(
      child: OwnPhoneBar(
        child: Dialog(
          key: const ValueKey('grid-print'),
          clipBehavior: Clip.antiAlias,
          insetPadding: page ? EdgeInsets.zero : const EdgeInsets.all(24),
          child: SizedBox(
            width: page ? double.infinity : math.min(1180, size.width - 48),
            height: page ? double.infinity : math.min(860, size.height * .92),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    page ? 4 : 24,
                    page ? 4 : 16,
                    12,
                    12,
                  ),
                  child: Row(
                    children: [
                      if (page) ...[
                        const PhoneBackButton(),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Print or save as PDF',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${_job.table} · ${_job.view}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: c.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!page)
                        IconButton(
                          key: const ValueKey('grid-print-close'),
                          tooltip: 'Close',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close, size: 20),
                        ),
                    ],
                  ),
                ),
                Divider(height: 1, color: c.border),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      if (box.maxWidth < 700) {
                        return ListView(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                          children: [
                            _controls(theme, c),
                            const SizedBox(height: 18),
                            ..._sheets(theme, c),
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: ColoredBox(
                              color: c.chrome,
                              child: ListView(
                                key: const ValueKey('grid-print-pages'),
                                padding: const EdgeInsets.all(24),
                                children: _sheets(theme, c),
                              ),
                            ),
                          ),
                          VerticalDivider(width: 1, color: c.border),
                          SizedBox(
                            width: math.min(
                              MediaQuery.textScalerOf(context).scale(310),
                              box.maxWidth * .45,
                            ),
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(
                                20,
                                18,
                                20,
                                24,
                              ),
                              child: _controls(theme, c),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The pages as they'll be, on white paper whatever the theme.
  List<Widget> _sheets(ThemeData theme, Clarity c) {
    if (_error case final error?) {
      return [
        EmptyState(
          key: const ValueKey('grid-print-error'),
          icon: Icons.print_disabled_outlined,
          title: 'No pages',
          message: error,
          actionLabel: 'Try again',
          onAction: () => unawaited(_make()),
        ),
      ];
    }
    final f = _layout.format;
    Widget sheet(Widget child) => Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: _layout.landscape ? 820 : 620),
        child: AspectRatio(
          aspectRatio: f.width / f.height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: c.border),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x1F000000),
                  blurRadius: 18,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: child,
          ),
        ),
      ),
    );
    const grey = Color(0xFF66656E);
    if (_pictures.isEmpty) {
      return [
        sheet(
          Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_previewFailed)
                    const Icon(
                      Icons.picture_as_pdf_outlined,
                      size: 28,
                      color: grey,
                    )
                  else
                    const LogoLoading(size: 20),
                  const SizedBox(height: 10),
                  Text(
                    _previewFailed
                        ? 'The pages can’t be shown on this device. Printing '
                              'and saving still work.'
                        : 'Making the pages…',
                    key: const ValueKey('grid-print-waiting'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(color: grey),
                  ),
                ],
              ),
            ),
          ),
        ),
      ];
    }
    final shown = math.min(_seen, _pages);
    return [
      for (final (i, png) in _pictures.indexed) ...[
        sheet(
          Image.memory(
            png,
            key: ValueKey('grid-print-page-$i'),
            semanticLabel: 'Page ${i + 1}',
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
          ),
        ),
        const SizedBox(height: 18),
      ],
      if (_pages > shown && _pictures.length == shown)
        Text(
          'And ${_pages - shown} more ${_pages - shown == 1 ? 'page' : 'pages'}',
          key: const ValueKey('grid-print-more'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
        ),
    ];
  }

  Widget _controls(ThemeData theme, Clarity c) {
    final output = ref.read(gridPrintOutputProvider);
    final ready = _pdf != null && !_busy;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: c.textSecondary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    Widget turn(
      String key,
      String title,
      String? about,
      bool on,
      void Function(bool) set,
    ) => SwitchListTile(
      key: ValueKey(key),
      dense: true,
      contentPadding: EdgeInsets.zero,
      value: on,
      onChanged: set,
      title: Text(title),
      subtitle: about == null ? null : Text(about, style: muted),
    );
    final cut = _job.rows.where((r) => r.cells != null).length < _job.records;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        label('Paper'),
        AppSelect<GridPrintPaper>(
          key: const ValueKey('grid-print-paper'),
          value: _layout.paper,
          isExpanded: true,
          isDense: true,
          items: [
            for (final p in GridPrintPaper.values)
              DropdownMenuItem(value: p, child: Text(p.label)),
          ],
          onChanged: (p) => _set(_layout.copyWith(paper: p)),
        ),
        const SizedBox(height: 10),
        SoftSegments<bool>(
          expand: true,
          options: const [
            (false, 'Portrait', ValueKey('grid-print-portrait')),
            (true, 'Landscape', ValueKey('grid-print-landscape')),
          ],
          selected: _layout.landscape,
          onChanged: (v) => _set(_layout.copyWith(landscape: v)),
        ),
        const SizedBox(height: 10),
        if (_job.record)
          turn('grid-print-empty', 'Empty fields too', null, _empty, (v) {
            _empty = v;
            _job = widget.job(v);
            unawaited(_make());
          })
        else ...[
          turn(
            'grid-print-fit',
            'Fit all columns on the page',
            'Off: they go on to more pages, each with the names again.',
            _layout.fit,
            (v) => _set(_layout.copyWith(fit: v)),
          ),
          turn(
            'grid-print-whole',
            'Long text in full',
            null,
            _layout.whole,
            (v) => _set(_layout.copyWith(whole: v)),
          ),
        ],
        for (final (key, text) in [
          if (cut)
            (
              'grid-print-cut',
              'Only the first $gridPrintMost records are printed. Filter the '
                  'table for the ones you need.',
            ),
          if (_unprintable)
            (
              'grid-print-letters',
              'Some of it is in letters or symbols that can’t be printed. '
                  'They show as boxes.',
            ),
        ])
          Container(
            key: ValueKey(key),
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: c.warningBg,
              borderRadius: BorderRadius.circular(Dt.rSm),
            ),
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(color: c.warningFg),
            ),
          ),
        const SizedBox(height: 16),
        if (_can.print)
          FilledButton.icon(
            key: const ValueKey('grid-print-print'),
            onPressed: ready
                ? () => _do((pdf) => output.print(pdf, _job.fileName, _layout))
                : null,
            icon: const Icon(Icons.print_outlined, size: 18),
            label: const TrText('Print'),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (_can.share) ...[
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('grid-print-share'),
                  style: quietOutline(theme),
                  onPressed: ready
                      ? () => _do((pdf) => output.share(pdf, _job.fileName))
                      : null,
                  icon: const Icon(Icons.ios_share, size: 18),
                  label: const TrText('Share'),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('grid-print-save'),
                style: quietOutline(theme),
                onPressed: ready
                    ? () =>
                          _do((pdf) => output.save(context, pdf, _job.fileName))
                    : null,
                icon: const Icon(Icons.download_outlined, size: 18),
                label: const Text('Save PDF'),
              ),
            ),
          ],
        ),
        if (_pdf != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              '$_pages ${_pages == 1 ? 'page' : 'pages'}',
              key: const ValueKey('grid-print-count'),
              style: muted,
            ),
          ),
      ],
    );
  }

  /// Looked at once for each set of words.
  bool get _unprintable => _letters?.$1 == _job
      ? _letters!.$2
      : (_letters = (_job, _job.unprintable)).$2;
  (GridPrintJob, bool)? _letters;
}
