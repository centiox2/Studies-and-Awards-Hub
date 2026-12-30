import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../widgets/app_dialog.dart';
import '../../design/app_theme.dart';
import '../../services/converter/converter_jobs.dart';
import '../../services/converter/converter_problem.dart';
import '../../services/converter/converter_state.dart';
import '../../services/converter/pictures.dart';
import '../../widgets/motion.dart';
import 'page_thumbs.dart';
import '../../widgets/parts/messages.dart';

/// A look at what was made, before it's saved or sent. Pages are drawn as
/// they're scrolled to, so a long PDF is fine on a phone.
Future<void> showConverterPreview(
  BuildContext context,
  ConvertedFile file, {
  required List<Widget> Function(BuildContext context) actions,
}) => showAppDialog<void>(
  context: context,
  page: true,
  builder: (_) => _Preview(file: file, actions: actions),
);

class _Preview extends ConsumerStatefulWidget {
  const _Preview({required this.file, required this.actions});
  final ConvertedFile file;
  final List<Widget> Function(BuildContext context) actions;

  @override
  ConsumerState<_Preview> createState() => _PreviewState();
}

class _PreviewState extends ConsumerState<_Preview> {
  late final _pages = PageThumbs(
    (pdf, page, dpi) =>
        ref.read(converterToolsProvider).drawPage(pdf, page, dpi),
    side: 1300,
    most: 3,
  );
  ConverterItem? _item;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _look();
  }

  Future<void> _look() async {
    if (widget.file.text != null && !widget.file.isPdf) return;
    try {
      final tools = ref.read(converterToolsProvider);
      final f = widget.file;
      final word = f.password;
      final item = await tools.look(
        0,
        f.name,
        word == null ? f.bytes : await tools.unlock(f.bytes, word),
      );
      if (mounted) setState(() => _item = item);
    } catch (_) {
      if (mounted) {
        setState(() => _problem = 'It can’t be shown here. Save it to look.');
      }
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final f = widget.file;
    final item = _item;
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
                      f.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(convertedFacts(f), style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('converter-preview-close'),
                tooltip: 'Close (Esc)',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: c.borderSubtle),
        Expanded(
          child: ColoredBox(
            color: c.chrome,
            child: f.text != null && !f.isPdf
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: SelectableText(
                      f.text!,
                      key: const ValueKey('converter-preview-text'),
                      style: theme.textTheme.bodyMedium,
                    ),
                  )
                : _problem != null
                ? Center(child: Text(_problem!))
                : item == null
                ? const AppLoading()
                : item.kind == FileKind.pdf
                ? _pdf(item)
                : item.whole
                ? const Center(child: Text('Save it to look at it.'))
                : InteractiveViewer(
                    maxScale: 8,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: ThumbView(
                        thumbs: _pages,
                        item: item,
                        key: const ValueKey('converter-preview-picture'),
                      ),
                    ),
                  ),
          ),
        ),
        Divider(height: 1, color: c.borderSubtle),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: widget.actions(context),
          ),
        ),
      ],
    );
    final size = MediaQuery.sizeOf(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: FocusScope(
        autofocus: true,
        child: size.width < 700
            ? Scaffold(
                key: const ValueKey('converter-preview'),
                body: OwnPhoneBar(child: SafeArea(child: body)),
              )
            : Dialog(
                key: const ValueKey('converter-preview'),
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

  Widget _pdf(ConverterItem item) => LayoutBuilder(
    builder: (context, box) {
      final width = (box.maxWidth - 32).clamp(200.0, 760.0);
      return ListView.builder(
        key: const ValueKey('converter-preview-pages'),
        padding: const EdgeInsets.symmetric(vertical: 16),
        itemCount: item.pages.length,
        itemBuilder: (context, i) {
          final (w, h) = item.pages[i];
          return Center(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: SizedBox(
                width: width,
                height: (width * h / w).clamp(20.0, 4000.0),
                child: ThumbView(thumbs: _pages, item: item, page: i),
              ),
            ),
          );
        },
      );
    },
  );
}

/// "4.8 MB → 1.9 MB · 6 pages".
String convertedFacts(ConvertedFile f) => [
  f.before > 0 && f.before != f.bytes.length
      ? '${sizeInWords(f.before)} → ${sizeInWords(f.bytes.length)}'
      : sizeInWords(f.bytes.length),
  if (f.pages case final n?) n == 1 ? '1 page' : '$n pages',
  if (f.width != null) '${f.width} × ${f.height}',
].join(' · ');
