import 'dart:async';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/converter/converter_files.dart';
import '../../services/converter/converter_problem.dart';
import '../../services/converter/converter_state.dart';
import '../../services/converter/pictures.dart';
import '../../services/photo_text.dart' show photoDropSupported;
import '../../widgets/app_layout.dart';
import '../../widgets/clarity.dart';
import '../../widgets/kept_pages.dart';
import 'converter_options.dart';
import 'converter_results.dart';
import 'page_grid.dart';
import 'page_thumbs.dart';

/// Endings the file chooser offers.
const converterEndings = [
  'docx',
  'doc',
  'pdf',
  'jpg',
  'jpeg',
  'png',
  'webp',
  'heic',
  'heif',
  'gif',
  'bmp', //
];

/// File converter: PDFs and pictures changed on the device itself, so
/// nobody takes a client's passport to a converter site.
class ConverterScreen extends ConsumerStatefulWidget {
  const ConverterScreen({super.key});

  @override
  ConsumerState<ConverterScreen> createState() => _ConverterScreenState();
}

class _ConverterScreenState extends ConsumerState<ConverterScreen> {
  final _scroll = ScrollController();
  late final _thumbs = PageThumbs(
    (pdf, page, dpi) =>
        ref.read(converterToolsProvider).drawPage(pdf, page, dpi),
  );
  bool _dragging = false;

  /// The options' fields.
  final _form = GlobalKey<FormState>();

  /// The results move between the side and the list as the page's width
  /// changes: what's being saved or shown goes with them.
  final _results = GlobalKey();

  @override
  void dispose() {
    _scroll.dispose();
    _thumbs.dispose();
    super.dispose();
  }

  Future<void> _pick([ConverterTool? tool]) async {
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: kIsWeb,
        type: FileType.custom,
        allowedExtensions: switch (tool) {
          ConverterTool.word => const ['docx', 'doc'],
          ConverterTool.toPictures => const ['pdf'],
          ConverterTool.picture =>
            converterEndings
                .where((e) => !const {'pdf', 'docx', 'doc'}.contains(e))
                .toList(),
          ConverterTool.pages || ConverterTool.shrink =>
            converterEndings
                .where((e) => !const {'docx', 'doc'}.contains(e))
                .toList(),
          _ => converterEndings,
        },
        dialogTitle: 'Choose files to convert',
      );
    } catch (_) {
      _say(
        'The file chooser didn’t open. Try again'
        '${photoDropSupported ? ', or drag the files here' : ''}.',
      );
      return;
    }
    if (picked == null) return;
    final copies = [
      if (picksCopies)
        for (final f in picked.files) ?f.path,
    ];
    if (!mounted) return forgetPicked(copies);
    await ref.read(converterProvider.notifier).add([
      for (final f in picked.files)
        (
          name: f.name,
          path: kIsWeb || picksCopies ? null : f.path,
          size: f.size,
          read: () async =>
              f.bytes ??
              (f.path == null
                  ? throw const ConverterProblem('it couldn’t be read.')
                  : await readFileAt(f.path!)),
        ),
    ], tool: tool);
    await forgetPicked(copies);
  }

  Future<void> _dropped(DropDoneDetails details) async {
    setState(() => _dragging = false);
    final files =
        <
          ({
            String name,
            String? path,
            int size,
            Future<Uint8List> Function() read,
          })
        >[];
    var folders = 0;
    for (final f in details.files) {
      if (f is DropItemDirectory) {
        folders++;
        continue;
      }
      var size = 0;
      try {
        size = await f.length();
      } catch (_) {
        // Said when it's read.
      }
      files.add((name: f.name, path: f.path, size: size, read: f.readAsBytes));
    }
    if (!mounted) return;
    if (files.isEmpty) {
      if (folders > 0) {
        _say('Folders can’t be converted: open it and drop the files in it.');
      }
      return;
    }
    await ref.read(converterProvider.notifier).add(files);
  }

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _run() async {
    if (!(_form.currentState?.validate() ?? true)) {
      _say('One of the numbers can’t be used. It says which ones can.');
      return;
    }
    final made = await ref.read(converterProvider.notifier).run();
    if (!mounted || !made) return;
    // One column: what was made is at the top.
    if (_scroll.hasClients && !_wide) {
      unawaited(
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  bool _wide = false;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(converterProvider);
    _thumbs.keepOnly({for (final i in s.items) i.id});
    final pad = clarityPagePadding(MediaQuery.sizeOf(context).width);
    final page = LayoutBuilder(
      builder: (context, box) {
        final wide = _wide = box.maxWidth >= 1000;
        final body = Form(
          key: _form,
          child: Column(
            children: [
              Expanded(
                child: Scrollbar(
                  controller: _scroll,
                  child: CustomScrollView(
                    key: const ValueKey('converter-scroll'),
                    controller: _scroll,
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          pad.left,
                          AppLayout.sidebar(context) ? 4 : pad.top,
                          wide ? Dt.gap : pad.right,
                          pad.bottom,
                        ),
                        sliver: SliverMainAxisGroup(
                          slivers: _sections(s, wide: wide),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (s.tool != null && s.items.isNotEmpty)
                _RunBar(
                  state: s,
                  left: pad.left,
                  right: wide ? Dt.gap : pad.right,
                  onRun: _run,
                ),
            ],
          ),
        );
        if (!wide) return body;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: body),
            SizedBox(
              width: box.maxWidth >= 1300 ? 440 : 380,
              child: ListView(
                key: const ValueKey('converter-side'),
                padding: EdgeInsets.fromLTRB(0, 4, pad.right, pad.bottom),
                children: [
                  ConverterResults(
                    key: _results,
                    results: s.results,
                    gone: s.gone,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
    final centred = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
        child: page,
      ),
    );
    if (!photoDropSupported) return centred;
    final c = context.clarity;
    return DropTarget(
      enable: PageActivity.takesDrops(context) && !s.busy,
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _dropped,
      child: Stack(
        fit: StackFit.expand,
        children: [
          centred,
          if (_dragging)
            IgnorePointer(
              child: Container(
                key: const ValueKey('converter-drop-here'),
                margin: const EdgeInsets.all(Dt.s12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: c.accentSoft.withValues(alpha: .92),
                  border: Border.all(color: c.accent, width: 1.5),
                  borderRadius: BorderRadius.circular(Dt.rLg),
                ),
                child: Text(
                  'Drop to add',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(color: c.accent),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _sections(ConverterState s, {required bool wide}) {
    Widget box(Widget child, {double gap = Dt.gap}) => SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.only(bottom: gap),
        child: child,
      ),
    );
    final problems = [
      if (s.problems.isNotEmpty)
        box(
          _Problems(
            s.problems,
            onClose: ref.read(converterProvider.notifier).clearProblems,
          ),
        ),
    ];
    final results = [
      if (!wide && s.results.isNotEmpty)
        box(ConverterResults(key: _results, results: s.results, gone: s.gone)),
    ];
    if (s.items.isEmpty) {
      return [
        ...results,
        ...problems,
        box(_Welcome(reading: s.reading > 0, onPick: _pick)),
        box(_WhatItDoes(onPick: _pick)),
      ];
    }
    return [
      ...results,
      ...problems,
      box(_Files(state: s, thumbs: _thumbs, onAdd: _pick)),
      if (s.tools.isNotEmpty) box(_ToolPicker(state: s)),
      if (s.tool != null && s.tool != ConverterTool.word)
        box(ConverterOptionsCard(state: s, thumbs: _thumbs)),
      if (s.tool == ConverterTool.pages) ...[
        PageGrid(state: s, thumbs: _thumbs),
      ],
    ];
  }
}

/// Nothing added yet: where to drop, and the promise.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.reading, required this.onPick});
  final bool reading;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: c.borderStrong),
        borderRadius: BorderRadius.circular(Dt.rLg),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('converter-welcome'),
        onTap: reading ? null : onPick,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Dt.s24,
            vertical: Dt.s40,
          ),
          child: Column(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: reading
                    ? const Padding(
                        padding: EdgeInsets.all(17),
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : Icon(
                        Icons.file_upload_outlined,
                        size: 26,
                        color: c.accent,
                      ),
              ),
              const SizedBox(height: Dt.s16),
              Text(
                reading
                    ? 'Reading your files'
                    : photoDropSupported
                    ? 'Drop files here'
                    : 'Choose files',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                'Word, PDF, JPG, PNG, WebP and iPhone HEIC photos. One or many.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: Dt.s20),
              FilledButton.icon(
                key: const ValueKey('converter-pick'),
                onPressed: reading ? null : onPick,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Choose files'),
              ),
              const SizedBox(height: Dt.s20),
              const _Promise(),
            ],
          ),
        ),
      ),
    );
  }
}

class _Promise extends StatelessWidget {
  const _Promise();

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(Icons.lock_outline, size: 14, color: c.positiveFg),
            ),
          ),
          const TextSpan(
            text:
                'Done on this device, also without internet. No file is sent '
                'to a website.',
          ),
        ],
      ),
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: c.textMuted),
    );
  }
}

IconData converterToolIcon(ConverterTool t) => switch (t) {
  ConverterTool.word => Icons.description_outlined,
  ConverterTool.pages => Icons.auto_awesome_motion_outlined,
  ConverterTool.shrink => Icons.compress,
  ConverterTool.toPictures => Icons.photo_library_outlined,
  ConverterTool.picture => Icons.crop,
};

/// What can be done, each opening the file chooser for it.
class _WhatItDoes extends StatelessWidget {
  const _WhatItDoes({required this.onPick});
  final void Function(ConverterTool tool) onPick;

  @override
  Widget build(BuildContext context) => _Cards(
    children: [
      for (final t in ConverterTool.values)
        _ToolCard(
          key: ValueKey('converter-start-${t.name}'),
          tool: t,
          chosen: false,
          onTap: () => onPick(t),
        ),
    ],
  );
}

/// Equal cards, as many beside each other as fit.
class _Cards extends StatelessWidget {
  const _Cards({required this.children, this.least = 1});

  /// Beside each other even where it's narrow.
  final int least;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final few = math.min(least, children.length);
      final n = (box.maxWidth / (190 * scale)).floor().clamp(
        few,
        children.length,
      );
      // Not one alone on the last line.
      final per = children.length % n == 1 && n > 2 ? n - 1 : n;
      return Column(
        children: [
          for (var i = 0; i < children.length; i += per) ...[
            if (i > 0) const SizedBox(height: Dt.s12),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var k = i; k < i + per; k++) ...[
                    if (k > i) const SizedBox(width: Dt.s12),
                    Expanded(
                      child: k < children.length
                          ? children[k]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _ToolCard extends StatelessWidget {
  const _ToolCard({
    super.key,
    required this.tool,
    required this.chosen,
    required this.onTap,
    this.brief = false,
  });

  final ConverterTool tool;
  final bool brief;
  final bool chosen;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Semantics(
      button: true,
      selected: chosen,
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: chosen ? c.accent : c.border,
            width: chosen ? 1.5 : 1,
          ),
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    converterToolIcon(tool),
                    size: 20,
                    color: chosen ? c.accent : c.textSecondary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tool.label, style: theme.textTheme.titleSmall),
                      if (!brief) ...[
                        const SizedBox(height: 2),
                        Text(tool.detail, style: theme.textTheme.bodySmall),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the files here can become; the best guess is chosen already.
class _ToolPicker extends ConsumerWidget {
  const _ToolPicker({required this.state});
  final ConverterState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _Cards(
    least: 2,
    children: [
      for (final t in state.tools)
        _ToolCard(
          key: ValueKey('converter-tool-${t.name}'),
          tool: t,
          chosen: t == state.tool,
          // A phone: the names are enough, the choices are what's next.
          brief: MediaQuery.sizeOf(context).width < 600,
          onTap: state.busy
              ? null
              : () => ref.read(converterProvider.notifier).choose(t),
        ),
    ],
  );
}

/// The files added, each with what it is and a cross.
class _Files extends ConsumerWidget {
  const _Files({
    required this.state,
    required this.thumbs,
    required this.onAdd,
  });

  final ConverterState state;
  final PageThumbs thumbs;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final n = state.items.length;
    final size = state.items.fold(0, (a, i) => a + i.size);
    final notifier = ref.read(converterProvider.notifier);
    return ClarityCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      text: n == 1 ? '1 file' : '$n files',
                      children: [
                        TextSpan(
                          text: '  ${sizeInWords(size)}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (state.reading > 0)
                  const Padding(
                    padding: EdgeInsets.only(right: 12),
                    child: SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                TextButton(
                  key: const ValueKey('converter-clear'),
                  onPressed: state.busy ? null : notifier.startAgain,
                  child: const Text('Clear'),
                ),
                const SizedBox(width: 4),
                if (MediaQuery.sizeOf(context).width < 600)
                  IconButton.outlined(
                    key: const ValueKey('converter-add'),
                    tooltip: 'Add files',
                    onPressed: state.busy ? null : onAdd,
                    icon: const Icon(Icons.add, size: 20),
                  )
                else
                  OutlinedButton.icon(
                    key: const ValueKey('converter-add'),
                    onPressed: state.busy ? null : onAdd,
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add files'),
                  ),
              ],
            ),
          ),
          ConstrainedBox(
            // Many files: they scroll here, so the choices stay near.
            constraints: const BoxConstraints(maxHeight: 268),
            child: ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: n,
              itemBuilder: (context, i) => _FileRow(
                item: state.items[i],
                used: state.tool?.takes(state.items[i].kind) ?? true,
                thumbs: thumbs,
                onRemove: state.busy
                    ? null
                    : () => notifier.remove(state.items[i].id),
                line: c.borderSubtle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.item,
    required this.used,
    required this.thumbs,
    required this.onRemove,
    required this.line,
  });

  final ConverterItem item;
  final bool used;
  final PageThumbs thumbs;
  final VoidCallback? onRemove;
  final Color line;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final pages = item.pages.length;
    final facts = [
      sizeInWords(item.size),
      if (item.kind == FileKind.word) 'Word',
      if (item.kind == FileKind.pdf) pages == 1 ? '1 page' : '$pages pages',
      if (item.kind.picture) '${item.width} × ${item.height}',
      if (!used) 'not used here',
    ].join(' · ');
    final caution = item.notes.adobeOnly
        ? 'Adobe form: it only shows in full in Adobe Reader. Print it to a '
              'PDF there first.'
        : item.notes.signed
        ? 'Digitally signed: a changed copy loses the signature.'
        : null;
    return Container(
      key: ValueKey('converter-file-${item.id}'),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: line)),
      ),
      child: Opacity(
        opacity: used ? 1 : .55,
        child: Row(
          children: [
            SizedBox(
              width: 34,
              height: 40,
              child: ThumbView(
                thumbs: thumbs,
                item: item,
                page: 0,
                small: true,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(facts, style: Dt.tab(theme.textTheme.bodySmall!)),
                  if (caution != null)
                    Text(
                      caution,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.warningFg,
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              key: ValueKey('converter-remove-${item.id}'),
              tooltip: 'Take ${item.name} out',
              onPressed: onRemove,
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}

/// What couldn't be added or converted, until it's closed.
class _Problems extends StatelessWidget {
  const _Problems(this.problems, {required this.onClose});
  final List<String> problems;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Container(
      key: const ValueKey('converter-problems'),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: c.negativeFg.withValues(alpha: .08),
        border: Border.all(color: c.negativeFg.withValues(alpha: .35)),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 18, color: c.negativeFg),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              problems.length <= 5
                  ? problems.join('\n')
                  : '${problems.take(4).join('\n')}\n'
                        'and ${problems.length - 4} more',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: onClose,
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
    );
  }
}

/// The one main button, always in reach; progress and Cancel while busy.
class _RunBar extends ConsumerWidget {
  const _RunBar({
    required this.state,
    required this.left,
    required this.right,
    required this.onRun,
  });

  final ConverterState state;
  final double left;
  final double right;
  final VoidCallback onRun;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final s = state;
    final o = s.options;
    final n = s.taken.length;
    final parts = ConverterNotifier.partsOf(
      s.slots.length,
      o.split,
      o.partPages,
    ).length;
    final pages = s.taken.fold(0, (a, i) => a + i.pages.length);
    final (label, sub, ok) = switch (s.tool!) {
      ConverterTool.word => (
        n == 1 ? 'Make PDF' : 'Make $n PDFs',
        n == 1 ? '1 Word file' : '$n Word files',
        true,
      ),
      ConverterTool.pages => (
        parts == 1 ? 'Make PDF' : 'Make $parts PDFs',
        s.slots.isEmpty
            ? 'No pages left'
            : s.slots.length == 1
            ? '1 page'
            : '${s.slots.length} pages',
        s.slots.isNotEmpty,
      ),
      ConverterTool.shrink => (
        'Make smaller',
        '${n == 1 ? '1 file' : '$n files'}, each under '
            '${sizeInWords(o.limit)}',
        true,
      ),
      ConverterTool.toPictures => (
        'Make pictures',
        pages == 1 ? '1 page' : '$pages pages',
        true,
      ),
      ConverterTool.picture => (
        n == 1 ? 'Change picture' : 'Change $n pictures',
        o.size == SizeWay.exact ? '${o.width} × ${o.height} pixels' : '',
        true,
      ),
    };
    return Container(
      decoration: BoxDecoration(
        color: c.bg,
        border: Border(top: BorderSide(color: c.border)),
      ),
      padding: EdgeInsets.fromLTRB(left, 10, right, 10),
      child: s.busy
          ? Row(
              key: const ValueKey('converter-progress'),
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        s.doing,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          minHeight: 6,
                          value: s.progress == 0 ? null : s.progress,
                          backgroundColor: c.track,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                OutlinedButton(
                  key: const ValueKey('converter-cancel'),
                  onPressed: ref.read(converterProvider.notifier).cancel,
                  child: const Text('Cancel'),
                ),
              ],
            )
          : Row(
              children: [
                Expanded(
                  child: Text(
                    sub,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Dt.tab(theme.textTheme.bodySmall!),
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  key: const ValueKey('converter-run'),
                  onPressed: ok && s.reading == 0 ? onRun : null,
                  child: Text(label),
                ),
              ],
            ),
    );
  }
}
