import 'dart:async';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/app_diagnostic_log.dart';
import '../../services/converter/converter_files.dart';
import '../../services/converter/converter_problem.dart';
import '../../services/converter/converter_state.dart';
import '../../services/converter/pictures.dart';
import '../../services/photo_text.dart' show photoDropSupported;
import '../../widgets/app_layout.dart';
import '../../widgets/clarity.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/parts/parts.dart';
import 'converter_options.dart';
import 'converter_results.dart';
import 'more_options.dart';
import 'page_grid.dart';
import 'page_thumbs.dart';
import '../../l10n/words.dart';
import '../../widgets/motion.dart';

const _pictureEndings = [
  'jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'gif', 'bmp', //
];
const _wordEndings = ['docx', 'doc'];
const _tableEndings = ['xlsx', 'xlsm', 'xls', 'csv', 'tsv'];

/// Endings the file chooser offers.
const converterEndings = [
  ..._wordEndings,
  ..._tableEndings,
  'pdf',
  ..._pictureEndings,
];

/// Those [tool] works on.
List<String> endingsFor(ConverterTool? tool) => tool == null
    ? converterEndings
    : [
        if (tool.takes(FileKind.word)) ..._wordEndings,
        if (tool.takes(FileKind.sheet)) ..._tableEndings,
        if (tool.takes(FileKind.pdf)) 'pdf',
        if (tool.takes(FileKind.jpeg)) ..._pictureEndings,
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
        allowedExtensions: endingsFor(tool),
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

  /// Papers scanned with this device's camera.
  Future<void> _scan() async {
    if (_scanning) return;
    _scanning = true;
    try {
      final pages = await ref.read(converterToolsProvider).scan();
      if (!mounted || pages.isEmpty) return;
      await ref.read(converterProvider.notifier).addScans(pages);
    } on ConverterProblem catch (e) {
      _say(e.message);
      if (e.detail != null) {
        AppDiagnosticLog.noteHandled('converter', e.detail!, StackTrace.empty);
      }
    } catch (_) {
      _say('The scanner didn’t open. Try again.');
    } finally {
      _scanning = false;
    }
  }

  bool _scanning = false;

  bool get _scans => ref.read(converterToolsProvider).scans;

  /// A tool's card: the camera for scans where there is one, else files.
  void _start(ConverterTool tool) =>
      tool == ConverterTool.scan && _scans ? _scan() : _pick(tool);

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
      _messages.currentState?.showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _run() async {
    if (!(_form.currentState?.validate() ?? true)) {
      _say('One of the choices can’t be used. It says why.');
      return;
    }
    final s = ref.read(converterProvider);
    if (s.ready.isEmpty && s.taken.isNotEmpty) {
      // Nothing is signed, filled in or blacked out yet.
      await openPagesFor(context, s.tool!, s.taken.first);
      return;
    }
    final made = await ref.read(converterProvider.notifier).run();
    if (!mounted || !made) return;
    // One column: what was made is at the top.
    if (_scroll.hasClients && !_wide) {
      final time = Motion.of(context, Motion.slow);
      if (time == Duration.zero) {
        _scroll.jumpTo(0);
      } else {
        unawaited(_scroll.animateTo(0, duration: time, curve: Motion.curve));
      }
    }
  }

  bool _wide = false;

  /// Messages of this page, over the main button and not on it.
  final _messages = GlobalKey<ScaffoldMessengerState>();

  @override
  Widget build(BuildContext context) {
    if (ref.watch(scanAskedProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !ref.read(scanAskedProvider)) return;
        ref.read(scanAskedProvider.notifier).done();
        _start(ConverterTool.scan);
      });
    }
    final s = ref.watch(converterProvider);
    _thumbs.keepOnly({for (final i in s.items) i.id});
    final pad = clarityPagePadding(MediaQuery.sizeOf(context).width);
    final page = LayoutBuilder(
      builder: (context, box) {
        // Until something is made there's nothing to show beside it.
        final wide = _wide = box.maxWidth >= 1000 && s.results.isNotEmpty;
        final body = Form(
          key: _form,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            resizeToAvoidBottomInset: false,
            body: Scrollbar(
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
            bottomNavigationBar: s.tool != null && s.items.isNotEmpty
                ? _RunBar(
                    state: s,
                    left: pad.left,
                    right: wide ? Dt.gap : pad.right,
                    onRun: _run,
                  )
                : null,
          ),
        );
        if (!wide) return body;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: body),
            SizedBox(
              width: box.maxWidth >= 1300 ? 456 : 396,
              child: ListView(
                key: const ValueKey('converter-side'),
                padding: EdgeInsets.fromLTRB(Dt.gap, 4, pad.right, pad.bottom),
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
        child: ScaffoldMessenger(key: _messages, child: page),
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
        box(
          _Welcome(
            reading: s.reading > 0,
            onPick: _pick,
            onScan: _scans ? _scan : null,
          ),
        ),
        box(_Tools(onPick: _start)),
      ];
    }
    // Arranging pages: they are what was added, so a list of the files too
    // would only say it twice.
    final list = _listed(s);
    return [
      ...results,
      ...problems,
      if (s.tools.isNotEmpty) box(_ToolBar(state: s), gap: Dt.s16),
      if (list)
        box(
          _Files(
            state: s,
            thumbs: _thumbs,
            onAdd: _pick,
            onScan: _scans ? _scan : null,
          ),
          gap: Dt.s16,
        ),
      if (s.tool != null && s.tool != ConverterTool.word)
        box(
          ConverterOptionsCard(state: s, thumbs: _thumbs),
          gap: Dt.s16,
        ),
      if (s.tool == ConverterTool.pages)
        PageGrid(
          state: s,
          thumbs: _thumbs,
          more: list
              ? null
              : _MoreFiles(
                  state: s,
                  onAdd: _pick,
                  onScan: _scans ? _scan : null,
                ),
        ),
    ];
  }

  /// Whether each file has a row of its own: always, but where its pages
  /// say it all. (A password to type, something to know about a file, or a
  /// long one to take out whole.)
  static bool _listed(ConverterState s) =>
      s.tool != ConverterTool.pages ||
      s.items.any((i) => i.locked || i.notes.adobeOnly || i.notes.signed) ||
      (s.items.length > 1 && s.items.any((i) => i.pages.length > 1));
}

/// Nothing added yet: where to drop, and the promise.
class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.reading,
    required this.onPick,
    required this.onScan,
  });
  final bool reading;
  final VoidCallback onPick;

  /// Where there's a camera to scan with.
  final VoidCallback? onScan;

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
            vertical: Dt.s24,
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
                    ? const Center(child: LogoLoading(size: 24))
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
                    ? 'Drop a file here to start'
                    : onScan != null
                    ? 'Scan documents or choose files'
                    : 'Choose a file to start',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                'Word, Excel, PDF or photos, one or many. Then say what to do '
                'with them.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: Dt.s20),
              Wrap(
                spacing: Dt.s12,
                runSpacing: Dt.s12,
                alignment: WrapAlignment.center,
                children: [
                  if (onScan != null) ...[
                    FilledButton.icon(
                      key: const ValueKey('converter-scan'),
                      onPressed: reading ? null : onScan,
                      icon: const Icon(
                        Icons.document_scanner_outlined,
                        size: 18,
                      ),
                      label: const Text('Scan'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('converter-pick'),
                      onPressed: reading ? null : onPick,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Choose files'),
                    ),
                  ] else
                    FilledButton.icon(
                      key: const ValueKey('converter-pick'),
                      onPressed: reading ? null : onPick,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Choose files'),
                    ),
                ],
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
  ConverterTool.scan => Icons.document_scanner_outlined,
  ConverterTool.word => Icons.description_outlined,
  ConverterTool.sheet => Icons.table_chart_outlined,
  ConverterTool.sign => Icons.draw_outlined,
  ConverterTool.fill => Icons.checklist_outlined,
  ConverterTool.stamp => Icons.approval_outlined,
  ConverterTool.cover => Icons.format_color_fill,
  ConverterTool.password => Icons.lock_outline,
  ConverterTool.text => Icons.text_snippet_outlined,
  ConverterTool.toWord => Icons.edit_document,
  ConverterTool.pages => Icons.auto_awesome_motion_outlined,
  ConverterTool.shrink => Icons.compress,
  ConverterTool.toPictures => Icons.photo_library_outlined,
  ConverterTool.picture => Icons.crop,
};

/// What a tool is called for the files that are here: one picture isn't
/// "merged", it's made into a PDF.
String _nameOf(ConverterTool t, List<ConverterItem> items) {
  final one = items.length == 1;
  final pictures = items.every((i) => i.kind.picture);
  return switch (t) {
    ConverterTool.pages when pictures => one ? 'Make a PDF' : 'Make one PDF',
    ConverterTool.pages when one => 'Arrange or split',
    ConverterTool.pages => 'Merge or split',
    ConverterTool.shrink => 'Compress',
    ConverterTool.picture => 'Resize',
    ConverterTool.scan => 'Clean up',
    ConverterTool.sign => 'Sign',
    ConverterTool.stamp => 'Numbers and stamps',
    ConverterTool.cover => 'Black out',
    ConverterTool.password => 'Password',
    _ => t.label,
  };
}

/// Those that work on [s]'s files, the likeliest first.
List<ConverterTool> _likely(ConverterState s) {
  final can = [
    for (final t in ConverterTool.byUse)
      if (s.tools.contains(t)) t,
  ];
  if (!s.items.every((i) => i.kind.picture)) return can;
  const first = [
    ConverterTool.pages,
    ConverterTool.shrink,
    ConverterTool.picture,
    ConverterTool.scan,
  ];
  return [
    for (final t in first)
      if (can.contains(t)) t,
    for (final t in can)
      if (!first.contains(t)) t,
  ];
}

/// A colour for each tool, so it's found again by eye.
Tone _toneOf(ConverterTool t) => switch (t) {
  ConverterTool.word || ConverterTool.toWord => Tone.blue,
  ConverterTool.sheet || ConverterTool.text => Tone.green,
  ConverterTool.pages ||
  ConverterTool.stamp ||
  ConverterTool.toPictures => Tone.red,
  ConverterTool.sign || ConverterTool.fill => Tone.purple,
  ConverterTool.shrink || ConverterTool.picture => Tone.amber,
  ConverterTool.scan ||
  ConverterTool.cover ||
  ConverterTool.password => Tone.neutral,
};

class _ToolIcon extends StatelessWidget {
  const _ToolIcon(this.tool, {this.size = 40});
  final ConverterTool tool;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tone = context.clarity.tone(_toneOf(tool));
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tone.bg,
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      child: Icon(converterToolIcon(tool), size: size / 2, color: tone.fg),
    );
  }
}

/// Nothing added yet: what people come for most, large; the rest in a list
/// under it. Each opens the file chooser for it.
class _Tools extends StatelessWidget {
  const _Tools({required this.onPick});
  final void Function(ConverterTool tool) onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rest = ConverterTool.byUse.skip(ConverterTool.popular.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: Dt.s8, bottom: Dt.s12),
          child: Text(
            'Or start with what you want to do',
            style: theme.textTheme.titleMedium,
          ),
        ),
        _Cards(
          least: 2,
          most: 3,
          children: [
            for (final t in ConverterTool.popular)
              _ToolCard(
                key: ValueKey('converter-start-${t.name}'),
                tool: t,
                onTap: () => onPick(t),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: Dt.s24, bottom: Dt.s12),
          child: Text('More tools', style: theme.textTheme.titleMedium),
        ),
        ClarityCard(
          padding: const EdgeInsets.all(Dt.s8),
          child: LayoutBuilder(
            builder: (context, box) {
              final wide = MediaQuery.textScalerOf(context).scale(320);
              final cols = box.maxWidth >= wide * 2 ? 2 : 1;
              return Wrap(
                children: [
                  for (final t in rest)
                    SizedBox(
                      width: box.maxWidth / cols,
                      child: _ToolRow(
                        key: ValueKey('converter-start-${t.name}'),
                        tool: t,
                        onTap: () => onPick(t),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// One of the tools used less.
class _ToolRow extends StatelessWidget {
  const _ToolRow({super.key, required this.tool, required this.onTap});
  final ConverterTool tool;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: Padding(
        padding: const EdgeInsets.all(Dt.s8),
        child: Row(
          children: [
            _ToolIcon(tool, size: 32),
            const SizedBox(width: Dt.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tool.label, style: theme.textTheme.titleSmall),
                  Text(tool.detail, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Equal cards, as many beside each other as fit.
class _Cards extends StatelessWidget {
  const _Cards({required this.children, this.least = 1, this.most = 4});

  /// Beside each other even where it's narrow.
  final int least;
  final int most;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final few = math.min(least, children.length);
      final top = math.max<int>(few, math.min<int>(most, children.length));
      final n = (box.maxWidth / (190 * scale)).floor().clamp(few, top);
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
  const _ToolCard({super.key, required this.tool, required this.onTap});

  final ConverterTool tool;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    // A phone: the picture over the words, which need the width.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Semantics(
      button: true,
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: c.border),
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
                if (!narrow) ...[
                  _ToolIcon(tool),
                  const SizedBox(width: Dt.s12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (narrow) ...[
                        _ToolIcon(tool, size: 32),
                        const SizedBox(height: Dt.s8),
                      ],
                      Text(tool.label, style: theme.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text(tool.detail, style: theme.textTheme.bodySmall),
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

/// What can be done with the files here, in one line: the likeliest few, the
/// best guess chosen already, and the others in a menu.
class _ToolBar extends ConsumerWidget {
  const _ToolBar({required this.state});
  final ConverterState state;

  static const _few = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = state;
    final theme = Theme.of(context);
    final can = _likely(s);
    // One more shows itself, rather than a menu for it.
    var shown = can.length <= _few + 1 ? can : can.take(_few).toList();
    if (s.tool case final t? when !shown.contains(t)) shown = [...shown, t];
    final rest = [
      for (final t in can)
        if (!shown.contains(t)) t,
    ];
    final choose = ref.read(converterProvider.notifier).choose;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'What to do',
      child: Wrap(
        spacing: Dt.s8,
        runSpacing: Dt.s8,
        children: [
          for (final t in shown)
            _ToolChip(
              key: ValueKey('converter-tool-${t.name}'),
              icon: _iconOf(t, s.items),
              tone: _toneOf(t),
              label: _nameOf(t, s.items),
              tip: t.detail,
              chosen: t == s.tool,
              onTap: s.busy ? null : () => choose(t),
            ),
          if (rest.isNotEmpty)
            PopupMenuButton<ConverterTool>(
              key: const ValueKey('converter-more-tools'),
              tooltip: '',
              enabled: !s.busy,
              position: PopupMenuPosition.under,
              constraints: const BoxConstraints(minWidth: 280, maxWidth: 360),
              onSelected: choose,
              itemBuilder: (_) => [
                for (final t in rest)
                  PopupMenuItem(
                    key: ValueKey('converter-tool-${t.name}'),
                    value: t,
                    height: 56,
                    child: Row(
                      children: [
                        _ToolIcon(t, size: 32),
                        const SizedBox(width: Dt.s12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _nameOf(t, s.items),
                                style: theme.textTheme.titleSmall,
                              ),
                              Text(t.detail, style: theme.textTheme.bodySmall),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              child: const IgnorePointer(
                child: _ToolChip(
                  icon: Icons.more_horiz,
                  label: 'More',
                  chosen: false,
                  opens: true,
                  onTap: _nothing,
                ),
              ),
            ),
        ],
      ),
    );
  }

  static void _nothing() {}

  static IconData _iconOf(ConverterTool t, List<ConverterItem> items) =>
      t == ConverterTool.pages && items.every((i) => i.kind.picture)
      ? Icons.picture_as_pdf_outlined
      : converterToolIcon(t);
}

/// One thing to do: its icon and a word or two.
class _ToolChip extends StatelessWidget {
  const _ToolChip({
    super.key,
    required this.icon,
    required this.label,
    required this.chosen,
    required this.onTap,
    this.tone,
    this.tip,
    this.opens = false,
  });

  final IconData icon;
  final String label;
  final bool chosen;
  final VoidCallback? onTap;
  final Tone? tone;
  final String? tip;

  /// Opens a menu.
  final bool opens;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final color = chosen
        ? c.accent
        : tone == null
        ? c.textMuted
        : c.tone(tone!).fg;
    final chip = Semantics(
      button: true,
      selected: chosen,
      child: Material(
        color: chosen ? c.accentSoft : c.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: chosen ? c.accent : c.border),
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: context.sizes.isTouch ? 48 : 40,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Dt.s12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: Dt.s8),
                  Flexible(
                    child: Text(
                      label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: chosen ? c.accent : c.text,
                      ),
                    ),
                  ),
                  if (opens) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.expand_more, size: 18, color: c.textMuted),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return tip == null ? chip : Tooltip(message: tip, child: chip);
  }
}

/// Clear, scan more and add files: in the files' list, or over the pages
/// where those are all there is.
class _MoreFiles extends ConsumerWidget {
  const _MoreFiles({
    required this.state,
    required this.onAdd,
    required this.onScan,
  });

  final ConverterState state;
  final VoidCallback onAdd;
  final VoidCallback? onScan;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (state.reading > 0)
        const Padding(
          padding: EdgeInsets.only(right: 12),
          child: LogoLoading(),
        ),
      TextButton(
        key: const ValueKey('converter-clear'),
        onPressed: state.busy
            ? null
            : ref.read(converterProvider.notifier).startAgain,
        child: const TrText('Clear'),
      ),
      const SizedBox(width: 4),
      if (onScan != null) ...[
        IconButton.outlined(
          key: const ValueKey('converter-scan-more'),
          tooltip: 'Scan more pages',
          onPressed: state.busy ? null : onScan,
          icon: const Icon(Icons.document_scanner_outlined, size: 20),
        ),
        const SizedBox(width: 8),
      ],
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
  );
}

/// The files added, each with what it is and a cross.
class _Files extends ConsumerWidget {
  const _Files({
    required this.state,
    required this.thumbs,
    required this.onAdd,
    required this.onScan,
  });

  final ConverterState state;
  final PageThumbs thumbs;
  final VoidCallback onAdd;
  final VoidCallback? onScan;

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
                _MoreFiles(state: state, onAdd: onAdd, onScan: onScan),
              ],
            ),
          ),
          ConstrainedBox(
            // Many files: they scroll here, so the choices stay near.
            constraints: BoxConstraints(
              maxHeight: state.items.any((i) => i.locked) ? 360 : 268,
            ),
            child: ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: n,
              itemBuilder: (context, i) => _FileRow(
                item: state.items[i],
                used: state.tool?.works(state.items[i]) ?? true,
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
      if (item.kind == FileKind.sheet) 'Excel',
      if (item.kind == FileKind.csv) 'Table',
      if (item.locked)
        item.guarded ? 'locked against changes' : 'needs its password'
      else if (item.kind == FileKind.pdf)
        pages == 1 ? '1 page' : '$pages pages',
      if (item.kind.picture) '${item.width} × ${item.height}',
      if (item.opened) 'opened with its password',
      if (!used && !item.locked) 'not used here',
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
        opacity: used || item.locked ? 1 : .55,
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
                  if (item.locked) _Unlock(item),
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

/// A locked PDF's password, asked for in its row.
class _Unlock extends ConsumerStatefulWidget {
  const _Unlock(this.item);
  final ConverterItem item;

  @override
  ConsumerState<_Unlock> createState() => _UnlockState();
}

class _UnlockState extends ConsumerState<_Unlock> {
  final _text = TextEditingController();
  bool _busy = false;
  bool _hidden = true;
  String? _wrong;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_busy || _text.text.isEmpty) return;
    setState(() => _busy = true);
    final why = await ref
        .read(converterProvider.notifier)
        .unlock(widget.item.id, _text.text);
    if (mounted) {
      setState(() {
        _busy = false;
        _wrong = why;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6, right: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: TextField(
              key: ValueKey('converter-unlock-${widget.item.id}'),
              controller: _text,
              obscureText: _hidden,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                isDense: true,
                hintText: widget.item.guarded
                    ? 'Its maker’s password'
                    : 'Password',
                errorText: _wrong,
                errorMaxLines: 2,
                suffixIcon: IconButton(
                  tooltip: _hidden ? 'Show it' : 'Hide it',
                  onPressed: () => setState(() => _hidden = !_hidden),
                  icon: Icon(
                    _hidden
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                  ),
                ),
              ),
              onSubmitted: (_) => _open(),
            ),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          key: ValueKey('converter-unlock-go-${widget.item.id}'),
          onPressed: _busy ? null : _open,
          child: Text(_busy ? 'Opening' : 'Open'),
        ),
      ],
    ),
  );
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
      ConverterNotifier.splitOf(s),
      o.partPages,
    ).length;
    final pages = s.taken.fold(0, (a, i) => a + i.pages.length);
    String count(int n, String one, String many) =>
        n == 1 ? '1 $one' : '$n $many';
    final files = count(n, 'file', 'files');
    final made = s.ready.length;
    final todo = made == 0;
    final copies = count(made, 'file ready', 'files ready');
    final pdfs = n == 1 ? 'Make PDF' : 'Make $n PDFs';
    // Whole files among the pages: how many pages they have isn't known.
    final whole = s.slots.where((p) => s.item(p.item)?.whole ?? false).length;
    final (label, sub) = switch (s.tool!) {
      ConverterTool.scan => (
        o.scanPictures
            ? (n == 1 ? 'Make picture' : 'Make $n pictures')
            : 'Make PDF',
        count(n, 'page', 'pages'),
      ),
      ConverterTool.word => (pdfs, count(n, 'Word file', 'Word files')),
      ConverterTool.sheet => (pdfs, count(n, 'table', 'tables')),
      ConverterTool.pages => (
        parts <= 1 ? 'Make PDF' : 'Make $parts PDFs',
        s.slots.isEmpty
            ? 'No pages left'
            : whole == 0
            ? count(s.slots.length, 'page', 'pages')
            : [
                count(whole, 'whole file', 'whole files'),
                if (s.slots.length > whole)
                  count(s.slots.length - whole, 'page', 'pages'),
              ].join(' and '),
      ),
      ConverterTool.sign ||
      ConverterTool.fill ||
      ConverterTool.cover when todo => (
        editorVerb(s.tool!),
        'Opens ${n == 1 ? 'its pages' : 'the first file'}',
      ),
      ConverterTool.sign => ('Make signed copy', copies),
      ConverterTool.fill => ('Make filled-in copy', copies),
      ConverterTool.cover => ('Make blacked-out copy', copies),
      ConverterTool.stamp => (
        'Stamp',
        s.canRun ? files : 'Choose page numbers or a stamp',
      ),
      ConverterTool.password =>
        s.takesOff
            ? ('Take password off', count(made, 'file', 'files'))
            : (
                'Put password on',
                o.password.isEmpty ? 'Type a password' : files,
              ),
      ConverterTool.shrink => (
        'Compress',
        '$files, each under ${sizeInWords(o.limit)}',
      ),
      ConverterTool.text => ('Extract text', files),
      ConverterTool.toWord => (
        n == 1 ? 'Make Word file' : 'Make $n Word files',
        files,
      ),
      ConverterTool.toPictures => (
        'Make pictures',
        count(pages, 'page', 'pages'),
      ),
      ConverterTool.picture => (
        n == 1 ? 'Resize picture' : 'Resize $n pictures',
        o.size == SizeWay.exact ? '${o.width} × ${o.height} pixels' : '',
      ),
    };
    final ok = s.canRun || (todo && n > 0);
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
                        borderRadius: BorderRadius.circular(Dt.rMark),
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
                  child: const TrText('Cancel'),
                ),
              ],
            )
          : LayoutBuilder(
              builder: (context, box) => Row(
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
                  // Large letters on a small phone: two lines rather than
                  // off the side.
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * .72),
                    child: FilledButton(
                      key: const ValueKey('converter-run'),
                      onPressed: ok && s.reading == 0 ? onRun : null,
                      child: Text(label, textAlign: TextAlign.center),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
