import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/app_state.dart';
import '../app_diagnostic_log.dart';
import 'app_convert_host.dart';
import 'convert_runner.dart';
import 'converter_jobs.dart';
import 'converter_problem.dart';
import 'jpeg.dart';
import 'pdf_pages.dart';
import 'pdf_reader.dart';
import 'pictures.dart';
import 'word/word_job.dart';

/// What the converter can do with files.
enum ConverterTool {
  word('Word to PDF', 'Ready to send, no Word needed'),
  pages('Make or arrange a PDF', 'Merge, split, reorder and turn pages'),
  shrink('Make smaller', 'Under a portal’s size limit'),
  toPictures('PDF to pictures', 'A JPG or PNG of each page'),
  picture('Change pictures', 'JPG or PNG, exact size, passport photo');

  const ConverterTool(this.label, this.detail);
  final String label;
  final String detail;

  /// Whether it works on this [kind] of file.
  bool takes(FileKind kind) => switch (this) {
    word => kind == FileKind.word,
    pages || shrink => kind == FileKind.pdf || kind.picture,
    toPictures => kind == FileKind.pdf,
    picture => kind.picture,
  };
}

/// A file added to the page.
class ConverterItem {
  const ConverterItem({
    required this.id,
    required this.name,
    required this.bytes,
    required this.kind,
    this.path,
    this.pages = const [],
    this.width = 0,
    this.height = 0,
    this.notes = const PdfNotes(),
    this._size,
  });

  final int id;
  final String name;

  /// Empty for a Word file with a [path]: it's read when it's converted.
  final Uint8List bytes;
  final int? _size;
  int get size => _size ?? bytes.length;
  final FileKind kind;

  /// Where it is on this computer (never written over).
  final String? path;

  /// A PDF's pages: width and height as they're looked at, in points.
  final List<(double, double)> pages;

  /// A picture's pixels, the right way up.
  final int width;
  final int height;
  final PdfNotes notes;

  SourceFile get source => SourceFile(name, bytes, kind, path: path);
}

/// A page in the arrangement: a page of a PDF, or a picture.
class PageSlot {
  const PageSlot(this.id, this.item, {this.page, this.turn = 0});
  final int id;
  final int item;
  final int? page;
  final int turn;

  PageSlot turned(int by) =>
      PageSlot(id, item, page: page, turn: (turn + by + 360) % 360);
}

/// How arranged pages are saved.
enum SplitWay { one, each, parts }

/// How pictures are sized.
enum SizeWay { keep, longSide, exact }

/// The choices for every tool, kept together.
@immutable
class ConverterOptions {
  const ConverterOptions({
    this.name = '',
    this.paper = PagePaper.a4,
    this.margin = false,
    this.fullQuality = false,
    this.split = SplitWay.one,
    this.partPages = 5,
    this.limit = 2000000,
    this.flatten = true,
    this.png = false,
    this.dpi = 200,
    this.size = SizeWay.keep,
    this.longSide = 1600,
    this.width = 413,
    this.height = 531,
    this.photo = '35x45',
    this.whole = false,
    this.underLimit = false,
  });

  /// The new PDF's name (empty: from the first file).
  final String name;
  final PagePaper paper;
  final bool margin;
  final bool fullQuality;
  final SplitWay split;
  final int partPages;

  /// Bytes. 2 MB is 2,000,000 here, the stricter way portals count.
  final int limit;
  final bool flatten;
  final bool png;
  final int dpi;
  final SizeWay size;
  final int longSide;
  final int width;
  final int height;

  /// The [PhotoSize] chosen, or null for a size of their own.
  final String? photo;
  final bool whole;

  /// Changed pictures are kept under [limit] too.
  final bool underLimit;

  ConverterOptions copyWith({
    String? name,
    PagePaper? paper,
    bool? margin,
    bool? fullQuality,
    SplitWay? split,
    int? partPages,
    int? limit,
    bool? flatten,
    bool? png,
    int? dpi,
    SizeWay? size,
    int? longSide,
    int? width,
    int? height,
    String? Function()? photo,
    bool? whole,
    bool? underLimit,
  }) => ConverterOptions(
    name: name ?? this.name,
    paper: paper ?? this.paper,
    margin: margin ?? this.margin,
    fullQuality: fullQuality ?? this.fullQuality,
    split: split ?? this.split,
    partPages: partPages ?? this.partPages,
    limit: limit ?? this.limit,
    flatten: flatten ?? this.flatten,
    png: png ?? this.png,
    dpi: dpi ?? this.dpi,
    size: size ?? this.size,
    longSide: longSide ?? this.longSide,
    width: width ?? this.width,
    height: height ?? this.height,
    photo: photo == null ? this.photo : photo(),
    whole: whole ?? this.whole,
    underLimit: underLimit ?? this.underLimit,
  );

  Map<String, Object?> toJson() => {
    'paper': paper.name,
    'margin': margin,
    'full': fullQuality,
    'limit': limit,
    'flatten': flatten,
    'png': png,
    'dpi': dpi,
    'size': size.name,
    'long': longSide,
    'width': width,
    'height': height,
    'photo': photo,
    'whole': whole,
    'under': underLimit,
  };

  /// What was saved, over these; anything odd is left as it is here.
  ConverterOptions withJson(Map<String, Object?> j) {
    T? one<T extends Enum>(List<T> values, Object? name) =>
        values.where((v) => v.name == name).firstOrNull;
    int? number(String k, int from, int to) =>
        (j[k] as num?)?.toInt().clamp(from, to);
    return copyWith(
      paper: one(PagePaper.values, j['paper']),
      margin: j['margin'] as bool?,
      fullQuality: j['full'] as bool?,
      limit: number('limit', 10000, 100000000),
      flatten: j['flatten'] as bool?,
      png: j['png'] as bool?,
      dpi: number('dpi', 72, 600),
      size: one(SizeWay.values, j['size']),
      longSide: number('long', 16, 6000),
      width: number('width', 16, 6000),
      height: number('height', 16, 6000),
      photo: () => j['photo'] as String?,
      whole: j['whole'] as bool?,
      underLimit: j['under'] as bool?,
    );
  }
}

/// Choices saved under a name: "Portal upload: under 2 MB".
class ConverterPreset {
  const ConverterPreset(this.name, this.tool, this.choices);
  final String name;
  final ConverterTool tool;
  final Map<String, Object?> choices;
}

/// What came with the app; the person's own come after them.
final builtInPresets = [
  for (final (label, limit) in const [
    ('Portal upload: under 2 MB', 2000000),
    ('Under 5 MB', 5000000),
    ('Under 1 MB', 1000000),
    ('Under 500 KB', 500000),
  ])
    ConverterPreset(label, ConverterTool.shrink, {'limit': limit}),
];

/// Files made in one go.
class ConverterResult {
  const ConverterResult(this.id, this.files, this.originals);
  final int id;
  final List<ConvertedFile> files;
  final Set<String> originals;

  int get size => files.fold(0, (n, f) => n + f.bytes.length);
}

/// What the page shows.
@immutable
class ConverterState {
  const ConverterState({
    this.items = const [],
    this.slots = const [],
    this.tool,
    this.options = const ConverterOptions(),
    this.crops = const {},
    this.turns = const {},
    this.reading = 0,
    this.problems = const [],
    this.progress,
    this.doing = '',
    this.results = const [],
    this.gone = 0,
    this.presets = const [],
  });

  final List<ConverterItem> items;
  final List<PageSlot> slots;
  final ConverterTool? tool;
  final ConverterOptions options;

  /// Per picture (by [ConverterItem.id]).
  final Map<int, PictureCrop> crops;
  final Map<int, int> turns;

  /// Files still being read in.
  final int reading;

  /// What couldn't be added or done.
  final List<String> problems;

  /// 0 to 1 while converting, else null.
  final double? progress;
  final String doing;

  /// This session's, newest first. Gone when the app closes.
  final List<ConverterResult> results;

  /// How many of the oldest were taken away to save memory.
  final int gone;
  final List<ConverterPreset> presets;

  bool get busy => progress != null;

  ConverterItem? item(int id) => items.where((i) => i.id == id).firstOrNull;

  /// The tools that can do something with the files here.
  List<ConverterTool> get tools => [
    for (final t in ConverterTool.values)
      if (items.any((i) => t.takes(i.kind))) t,
  ];

  /// The files the chosen tool works on.
  List<ConverterItem> get taken => [
    for (final i in items)
      if (tool?.takes(i.kind) ?? false) i,
  ];

  ConverterState copyWith({
    List<ConverterItem>? items,
    List<PageSlot>? slots,
    ConverterTool? Function()? tool,
    ConverterOptions? options,
    Map<int, PictureCrop>? crops,
    Map<int, int>? turns,
    int? reading,
    List<String>? problems,
    double? Function()? progress,
    String? doing,
    List<ConverterResult>? results,
    int? gone,
    List<ConverterPreset>? presets,
  }) => ConverterState(
    items: items ?? this.items,
    slots: slots ?? this.slots,
    tool: tool == null ? this.tool : tool(),
    options: options ?? this.options,
    crops: crops ?? this.crops,
    turns: turns ?? this.turns,
    reading: reading ?? this.reading,
    problems: problems ?? this.problems,
    progress: progress == null ? this.progress : progress(),
    doing: doing ?? this.doing,
    results: results ?? this.results,
    gone: gone ?? this.gone,
    presets: presets ?? this.presets,
  );
}

/// What the page needs from the device; tests put their own in.
class ConverterTools {
  const ConverterTools();

  ConvertRun start(
    ConvertJob job,
    void Function(double done, String doing) onProgress,
  ) => startConvert(job, AppConvertHost(), onProgress: onProgress);

  /// A page of a PDF for the screen.
  Future<Pixels> drawPage(Uint8List pdf, int page, double dpi) async {
    // The system copies what it's given several times over: of a big file
    // only the page itself.
    if (pdf.length < 4000000 || kIsWeb) return drawPdfPage(pdf, page, dpi);
    final one = await compute(_onePage, (pdf, page));
    if (one != null) return drawPdfPage(one, 0, dpi);
    if (pdf.length > 80000000) {
      throw const ConverterProblem('This page is too big to show here.');
    }
    return drawPdfPage(pdf, page, dpi);
  }

  /// A look inside a file before it's added.
  Future<ConverterItem> look(int id, String name, Uint8List bytes) =>
      lookInside(id, name, bytes);
}

final converterToolsProvider = Provider<ConverterTools>(
  (_) => const ConverterTools(),
);

/// Page [$2] of a PDF by itself, or null when that's no smaller.
Uint8List? _onePage((Uint8List, int) of) {
  try {
    final one = buildPdf([PdfPageSource(PdfReader(of.$1), of.$2)]);
    return one.length < of.$1.length ~/ 2 ? one : null;
  } catch (_) {
    return null;
  }
}

/// Reads what a file is, off the screen's thread; throws a
/// [ConverterProblem] when nothing can be done with it.
Future<ConverterItem> lookInside(
  int id,
  String name,
  Uint8List bytes, {
  String? path,
}) async {
  if (bytes.isEmpty) throw const ConverterProblem('the file is empty.');
  final kind = kindOfFile(bytes, name);
  if (kind == FileKind.pdf) {
    final (pages, notes) = await compute(_pdfFacts, bytes);
    return ConverterItem(
      id: id,
      name: name,
      bytes: bytes,
      kind: kind,
      path: path,
      pages: pages,
      notes: notes,
    );
  }
  if (kind == FileKind.word) {
    return ConverterItem(
      id: id,
      name: name,
      bytes: bytes,
      kind: kind,
      path: path,
    );
  }
  if (kind.picture) {
    final (now, w, h) = await pictureFacts(bytes);
    return ConverterItem(
      id: id,
      name: name,
      bytes: now,
      kind: identical(now, bytes) ? kind : FileKind.jpeg,
      path: path,
      width: w,
      height: h,
    );
  }
  throw ConverterProblem(switch (kind) {
    FileKind.oldWord =>
      'it’s an old Word file (.doc). Open it in Word and save it as .docx '
          'first.',
    _ => 'this kind of file can’t be converted here.',
  });
}

(List<(double, double)>, PdfNotes) _pdfFacts(Uint8List bytes) {
  try {
    final pdf = PdfReader(bytes);
    return ([for (final p in pdf.pages) (p.width, p.height)], pdf.notes);
  } on ConverterProblem {
    rethrow;
  } catch (_) {
    throw const ConverterProblem('This PDF is damaged and can’t be read.');
  }
}

/// The converter page. Nothing here is written to the device, and it's all
/// forgotten when the app closes or someone else signs in.
final converterProvider = NotifierProvider<ConverterNotifier, ConverterState>(
  ConverterNotifier.new,
);

class ConverterNotifier extends Notifier<ConverterState> {
  int _next = 1;
  ConvertRun? _run;
  Future<void> _adding = Future.value();

  /// Goes up as the files are cleared: those still being read stay out.
  int _cleared = 0;
  late String _key;

  @override
  ConverterState build() {
    final user = ref.watch(currentUserProvider.select((u) => u?.id));
    ref.watch(sessionProvider.select((role) => role == null));
    _key = 'converter.${user ?? 'local'}';
    ref.onDispose(() {
      _run?.cancel();
      _run = null;
    });
    var options = const ConverterOptions();
    final presets = <ConverterPreset>[];
    final saved = ref.read(uiPrefProvider).get(_key);
    if (saved != null) {
      try {
        final j = (jsonDecode(saved) as Map).cast<String, Object?>();
        if (j['last'] case final Map last) {
          options = options.withJson(last.cast());
        }
        for (final p in j['presets'] as List? ?? const []) {
          final m = (p as Map).cast<String, Object?>();
          final tool = ConverterTool.values
              .where((t) => t.name == m['tool'])
              .firstOrNull;
          if (tool == null) continue;
          presets.add(
            ConverterPreset(
              '${m['name']}',
              tool,
              (m['choices']! as Map).cast(),
            ),
          );
        }
      } catch (_) {
        // Written by a newer version, or damaged: the defaults.
      }
    }
    return ConverterState(options: options, presets: presets);
  }

  void _remember() => ref
      .read(uiPrefProvider)
      .set(
        _key,
        jsonEncode({
          'last': state.options.toJson(),
          'presets': [
            for (final p in state.presets)
              {'name': p.name, 'tool': p.tool.name, 'choices': p.choices},
          ],
        }),
      );

  /// Adds files, one after the other; each that can't be is said. [read]
  /// gets a file's contents, [size] is known first so a huge one is never
  /// read.
  Future<void> add(
    List<
      ({String name, String? path, int size, Future<Uint8List> Function() read})
    >
    files, {
    ConverterTool? tool,
  }) {
    if (files.isEmpty) return Future.value();
    state = state.copyWith(
      reading: state.reading + files.length,
      problems: const [],
    );
    final user = _key, turn = _cleared;
    return _adding = _adding.then((_) async {
      for (final f in files) {
        if (!ref.mounted || _key != user || _cleared != turn) return;
        ConverterItem? item;
        String? problem;
        try {
          final all = state.items.fold(0, (n, i) => n + i.size);
          if (f.size > ConverterLimits.fileBytes) {
            problem =
                'it’s ${sizeInWords(f.size)}, over the '
                '${sizeInWords(ConverterLimits.fileBytes)} this page takes.';
          } else if (f.size > ConverterLimits.wordBytes &&
              RegExp(
                r'\.do[ct][xm]?$',
                caseSensitive: false,
              ).hasMatch(f.name)) {
            problem = ConverterLimits.wordTooBig.message;
          } else if (all + f.size > ConverterLimits.allBytes) {
            problem =
                'together the files are over '
                '${sizeInWords(ConverterLimits.allBytes)}. Do some first.';
          } else {
            final bytes = await f.read();
            final looked = await ref
                .read(converterToolsProvider)
                .look(_next++, f.name, bytes);
            // Read again when it's converted: no need to keep it.
            final later = looked.kind == FileKind.word && f.path != null;
            item = ConverterItem(
              id: looked.id,
              name: looked.name,
              bytes: later ? Uint8List(0) : looked.bytes,
              size: looked.bytes.length,
              kind: looked.kind,
              path: f.path,
              pages: looked.pages,
              width: looked.width,
              height: looked.height,
              notes: looked.notes,
            );
          }
        } on ConverterProblem catch (e) {
          problem = e.message;
        } catch (_) {
          problem = 'it couldn’t be read.';
        }
        // Someone else signed in meanwhile, or the files were cleared.
        if (!ref.mounted || _key != user || _cleared != turn) return;
        final made = item;
        state = state.copyWith(
          reading: math.max(0, state.reading - 1),
          problems: problem == null
              ? null
              : [...state.problems, '${f.name}: $problem'],
          items: made == null ? null : [...state.items, made],
          slots: made == null
              ? null
              : [
                  ...state.slots,
                  if (made.kind == FileKind.pdf)
                    for (var p = 0; p < made.pages.length; p++)
                      PageSlot(_next++, made.id, page: p)
                  else if (made.kind.picture)
                    PageSlot(_next++, made.id),
                ],
        );
      }
      final tools = state.tools;
      final wanted = tool ?? state.tool;
      state = state.copyWith(
        tool: () => tools.contains(wanted) ? wanted : _suggested(tools),
      );
    });
  }

  ConverterTool? _suggested(List<ConverterTool> tools) {
    if (tools.isEmpty) return null;
    final only = state.items.length == 1 ? state.items.single : null;
    if (only != null &&
        only.kind == FileKind.pdf &&
        only.size > state.options.limit) {
      return ConverterTool.shrink;
    }
    return tools.first;
  }

  void remove(int id) {
    if (state.busy) return;
    state = state.copyWith(
      items: [
        for (final i in state.items)
          if (i.id != id) i,
      ],
      slots: [
        for (final s in state.slots)
          if (s.item != id) s,
      ],
      problems: const [],
    );
    if (!state.tools.contains(state.tool)) {
      final next = _suggested(state.tools);
      state = state.copyWith(tool: () => next);
    }
  }

  /// Takes the files away; the results stay.
  void startAgain() {
    if (state.busy) return;
    _cleared++;
    state = state.copyWith(
      reading: 0,
      items: const [],
      slots: const [],
      crops: const {},
      turns: const {},
      tool: () => null,
      problems: const [],
      options: state.options.copyWith(name: ''),
    );
  }

  void choose(ConverterTool tool) {
    if (!state.busy) {
      state = state.copyWith(tool: () => tool, problems: const []);
    }
  }

  void setOptions(ConverterOptions options) {
    state = state.copyWith(options: options);
    _remember();
  }

  void clearProblems() => state = state.copyWith(problems: const []);

  // ---- The page arrangement ----

  void setSlots(List<PageSlot> slots) {
    if (!state.busy) state = state.copyWith(slots: List.unmodifiable(slots));
  }

  void turnPages(Set<int> ids, int by) => setSlots([
    for (final s in state.slots) ids.contains(s.id) ? s.turned(by) : s,
  ]);

  void removePages(Set<int> ids) => setSlots([
    for (final s in state.slots)
      if (!ids.contains(s.id)) s,
  ]);

  /// Puts page [id] before the one at [index] now (or last).
  void movePage(int id, int index) {
    final from = state.slots.indexWhere((s) => s.id == id);
    if (from < 0) return;
    final list = [...state.slots];
    final slot = list.removeAt(from);
    list.insert((from < index ? index - 1 : index).clamp(0, list.length), slot);
    setSlots(list);
  }

  /// Moves [ids] one place earlier or later, keeping their order.
  void nudgePages(Set<int> ids, int by) {
    final list = [...state.slots];
    final order = by < 0
        ? List.generate(list.length, (i) => i)
        : List.generate(list.length, (i) => list.length - 1 - i);
    for (final i in order) {
      final to = i + by;
      if (!ids.contains(list[i].id) || to < 0 || to >= list.length) continue;
      if (ids.contains(list[to].id)) continue;
      final s = list[i];
      list[i] = list[to];
      list[to] = s;
    }
    setSlots(list);
  }

  /// Every page again, in the files' own order.
  void resetPages() => setSlots([
    for (final i in state.items)
      if (i.kind == FileKind.pdf)
        for (var p = 0; p < i.pages.length; p++)
          PageSlot(_next++, i.id, page: p)
      else if (i.kind.picture)
        PageSlot(_next++, i.id),
  ]);

  // ---- Pictures ----

  void setCrop(int item, PictureCrop crop) =>
      state = state.copyWith(crops: {...state.crops, item: crop});

  void turnPicture(int item) => state = state.copyWith(
    turns: {...state.turns, item: ((state.turns[item] ?? 0) + 90) % 360},
    crops: {...state.crops}..remove(item),
  );

  // ---- Presets ----

  void usePreset(ConverterPreset p) => setOptions(
    state.options.withJson({...state.options.toJson(), ...p.choices}),
  );

  void savePreset(String name) {
    final tool = state.tool;
    final clean = name.trim();
    if (tool == null || clean.isEmpty) return;
    final all = state.options.toJson();
    final keep = switch (tool) {
      ConverterTool.word => const <String>[],
      ConverterTool.pages => const ['paper', 'margin', 'full'],
      ConverterTool.shrink => const ['limit', 'flatten'],
      ConverterTool.toPictures => const ['png', 'dpi'],
      ConverterTool.picture => const [
        'png', 'size', 'long', 'width', 'height', 'photo', 'whole', //
        'under', 'limit',
      ],
    };
    state = state.copyWith(
      presets: [
        for (final p in state.presets)
          if (p.tool != tool || p.name != clean) p,
        ConverterPreset(clean, tool, {for (final k in keep) k: all[k]}),
      ],
    );
    _remember();
  }

  void removePreset(ConverterPreset preset) {
    state = state.copyWith(
      presets: [
        for (final p in state.presets)
          if (p != preset) p,
      ],
    );
    _remember();
  }

  // ---- Converting ----

  /// The name a new PDF gets when none is typed.
  String get suggestedName {
    final used = {for (final s in state.slots) s.item};
    final first = state.items.where((i) => used.contains(i.id)).firstOrNull;
    if (first == null) return 'New PDF';
    final base = baseNameOf(first.name);
    // Not the original's own name, so it isn't saved over it.
    return first.kind == FileKind.pdf ? '$base (new)' : base;
  }

  /// The parts pages are split into: each part's place in the arrangement.
  static List<(int, int)> partsOf(int pages, SplitWay way, int each) =>
      switch (way) {
        SplitWay.one => [(0, pages)],
        SplitWay.each => [for (var i = 0; i < pages; i++) (i, i + 1)],
        SplitWay.parts => [
          for (var i = 0; i < pages; i += math.max(1, each))
            (i, math.min(pages, i + math.max(1, each))),
        ],
      };

  ConvertJob? _job() {
    final s = state, o = s.options;
    final items = s.taken;
    if (items.isEmpty) return null;
    final files = [for (final i in items) i.source];
    switch (s.tool!) {
      case ConverterTool.word:
        return WordJob(files);
      case ConverterTool.pages:
        if (s.slots.isEmpty) return null;
        final at = {for (final (n, i) in items.indexed) i.id: n};
        final name = _cleanName(o.name.isEmpty ? suggestedName : o.name);
        final parts = partsOf(s.slots.length, o.split, o.partPages);
        final digits = '${s.slots.length}'.length;
        String two(int n) => '$n'.padLeft(digits, '0');
        return BuildPdfJob(
          files,
          [
            for (final (from, to) in parts)
              (
                parts.length == 1 && o.split == SplitWay.one
                    ? name
                    : to - from == 1
                    ? '$name - page ${two(from + 1)}'
                    : '$name - pages ${two(from + 1)} to ${two(to)}',
                [
                  for (final p in s.slots.sublist(from, to))
                    PageChoice(at[p.item]!, page: p.page, turn: p.turn),
                ],
              ),
          ],
          paper: o.paper,
          margin: o.margin ? 28.35 : 0,
          fullQuality: o.fullQuality,
          room: _most,
        );
      case ConverterTool.shrink:
        return ShrinkJob(
          files,
          o.limit,
          flatten: o.flatten,
          drawsForms: !_phone,
        );
      case ConverterTool.toPictures:
        return PdfToPicturesJob(
          files,
          png: o.png,
          dpi: o.dpi,
          drawsForms: !_phone,
          room: _most,
        );
      case ConverterTool.picture:
        return PictureJob(
          files,
          png: o.png,
          longSide: o.size == SizeWay.longSide ? o.longSide : null,
          exact: o.size == SizeWay.exact ? (o.width, o.height) : null,
          whole: o.whole,
          crops: {for (final (n, i) in items.indexed) n: ?s.crops[i.id]},
          turns: {for (final (n, i) in items.indexed) n: ?s.turns[i.id]},
          limit: o.underLimit ? o.limit : null,
          dpi: o.size == SizeWay.exact ? 300 : null,
          room: _most,
        );
    }
  }

  /// How many bytes one go may make.
  static int get _most => _phone ? 120 * 1000 * 1000 : 400 * 1000 * 1000;

  static bool get _phone =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static String _cleanName(String s) {
    var clean = s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').trim();
    if (clean.toLowerCase().endsWith('.pdf')) {
      clean = clean.substring(0, clean.length - 4).trim();
    }
    if (clean.length > 120) clean = clean.substring(0, 120).trim();
    return clean.isEmpty ? 'New PDF' : clean;
  }

  /// How many bytes of results are kept at once.
  static int get _room => _phone ? 100 * 1000 * 1000 : 250 * 1000 * 1000;

  /// Starts what's chosen. True when it made something.
  Future<bool> run() async {
    if (state.busy) return false;
    final job = _job();
    if (job == null) return false;
    state = state.copyWith(
      progress: () => 0,
      doing: 'Starting',
      problems: const [],
    );
    final originals = {for (final i in state.taken) ?i.path};
    final run = _run = ref.read(converterToolsProvider).start(job, (d, what) {
      if (_run != null && state.busy) {
        state = state.copyWith(progress: () => d.clamp(0, 1), doing: what);
      }
    });
    try {
      final files = await run.result;
      if (_run != run) return false;
      var results = [
        ConverterResult(_next++, files, originals),
        ...state.results,
      ];
      // The oldest go when memory would run out.
      var size = results.fold(0, (n, r) => n + r.size);
      final all = results.length;
      while (results.length > 1 && (size > _room || results.length > 40)) {
        size -= results.last.size;
        results = results.sublist(0, results.length - 1);
      }
      state = state.copyWith(
        results: results,
        gone: state.gone + all - results.length,
      );
      return true;
    } on ConvertCancelled {
      return false;
    } on ConverterProblem catch (e) {
      if (e.detail != null) {
        AppDiagnosticLog.noteHandled('converter', e.detail!, StackTrace.empty);
      }
      if (_run != run) return false;
      state = state.copyWith(problems: [e.message]);
      return false;
    } finally {
      if (_run == run) {
        _run = null;
        state = state.copyWith(progress: () => null, doing: '');
      }
    }
  }

  void cancel() {
    final run = _run;
    _run = null;
    run?.cancel();
    state = state.copyWith(progress: () => null, doing: '');
  }

  void removeResult(int id) => state = state.copyWith(
    results: [
      for (final r in state.results)
        if (r.id != id) r,
    ],
  );
}
