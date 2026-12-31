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
import 'marks.dart';
import 'page_scanner.dart';
import 'pdf_form.dart';
import 'pdf_pages.dart';
import 'pdf_reader.dart';
import 'pdf_tools.dart';
import 'pictures.dart';
import 'scan/clean_page.dart';
import 'scan/page_finder.dart';
import 'scan/scan_job.dart';
import 'sheet/sheet_job.dart';
import 'text/text_job.dart';
import 'text_reader.dart' show readsPictures;
import 'word/word_job.dart';

/// What the converter can do with files.
enum ConverterTool {
  scan('Scan documents', 'Cut out, straight and clear'),
  word('Word to PDF', 'Ready to send, no Word needed'),
  sheet('Excel to PDF', 'A table that prints neatly'),
  pages(
    'Merge or split PDFs',
    'Put files together, move, turn or take out pages',
  ),
  sign('Sign a PDF', 'Your signature, text, date, ticks'),
  fill('Fill in a PDF form', 'Answer its own fields'),
  stamp('Page numbers and stamps', '“Certified copy”, page 1 of 9'),
  cover('Black out details', 'Redact: hidden for good, on every page'),
  password('PDF password', 'Put one on, or take it off'),
  shrink('Compress a file', 'Smaller, under a portal’s limit'),
  text('Extract text', 'From PDFs, scans and photos'),
  toWord('PDF to Word', 'Text and tables you can change'),
  toPictures('PDF to JPG or PNG', 'A picture of each page'),
  picture('Resize a picture', 'Passport photo, exact size, JPG or PNG');

  const ConverterTool(this.label, this.detail);
  final String label;
  final String detail;

  /// What people come for most, first on the page; the rest come after.
  static const popular = [word, pages, sign, shrink, picture, scan];

  /// Every tool, the most used first.
  static final byUse = [
    ...popular,
    for (final t in values)
      if (!popular.contains(t)) t,
  ];

  /// Whether it works on this [kind] of file.
  bool takes(FileKind kind) => switch (this) {
    word => kind == FileKind.word,
    sheet => kind.table,
    pages || stamp || password =>
      kind == FileKind.pdf ||
          kind.picture ||
          kind == FileKind.word ||
          kind.table,
    text => kind == FileKind.pdf || kind.picture || kind == FileKind.word,
    shrink || sign || cover || toWord => kind == FileKind.pdf || kind.picture,
    fill || toPictures => kind == FileKind.pdf,
    scan || picture => kind.picture,
  };

  /// Whether it can do something with [item] as it is now.
  bool works(ConverterItem item) =>
      takes(item.kind) && !item.locked && (this != fill || item.notes.form);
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
    this.locked = false,
    this.opened = false,
    this.guarded = false,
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

  /// Its password is needed before anything can be done with it.
  final bool locked;

  /// [locked], but only against changes: anyone can open it to read.
  final bool guarded;

  /// It had a password, which was typed here.
  final bool opened;

  /// A Word file or table: its pages are only known once it's converted.
  bool get whole => kind == FileKind.word || kind.table;

  SourceFile get source => SourceFile(name, bytes, kind, path: path);
}

/// A page in the arrangement: a page of a PDF, a picture, or all of a Word
/// file or table.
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
    this.look = PageLook.colour,
    this.twoSides = false,
    this.searchable = true,
    this.scanPictures = false,
    this.sheetPaper = SheetPaper.auto,
    this.sheetLines = true,
    this.numbers = false,
    this.numberWay = NumberWay.of,
    this.numberPlace = InkPlace.bottomCentre,
    this.numberFrom = 1,
    this.stamp = 'Certified copy',
    this.under = '',
    this.stampPlace = InkPlace.topRight,
    this.stampColor = 0xb3261e,
    this.firstOnly = false,
    this.password = '',
    this.takeOff = false,
    this.open = false,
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

  /// Scans.
  final PageLook look;
  final bool twoSides;
  final bool searchable;
  final bool scanPictures;

  /// Tables.
  final SheetPaper sheetPaper;
  final bool sheetLines;

  /// Page numbers and stamps ([stamp] empty: none).
  final bool numbers;
  final NumberWay numberWay;
  final InkPlace numberPlace;
  final int numberFrom;
  final String stamp;

  /// Not kept for next time: there's often a date in it.
  final String under;
  final InkPlace stampPlace;
  final int stampColor;
  final bool firstOnly;

  /// Never kept anywhere: gone with the files.
  final String password;
  final bool takeOff;

  /// A filled-in form can still be changed.
  final bool open;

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
    PageLook? look,
    bool? twoSides,
    bool? searchable,
    bool? scanPictures,
    SheetPaper? sheetPaper,
    bool? sheetLines,
    bool? numbers,
    NumberWay? numberWay,
    InkPlace? numberPlace,
    int? numberFrom,
    String? stamp,
    String? under,
    InkPlace? stampPlace,
    int? stampColor,
    bool? firstOnly,
    String? password,
    bool? takeOff,
    bool? open,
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
    look: look ?? this.look,
    twoSides: twoSides ?? this.twoSides,
    searchable: searchable ?? this.searchable,
    scanPictures: scanPictures ?? this.scanPictures,
    sheetPaper: sheetPaper ?? this.sheetPaper,
    sheetLines: sheetLines ?? this.sheetLines,
    numbers: numbers ?? this.numbers,
    numberWay: numberWay ?? this.numberWay,
    numberPlace: numberPlace ?? this.numberPlace,
    numberFrom: numberFrom ?? this.numberFrom,
    stamp: stamp ?? this.stamp,
    under: under ?? this.under,
    stampPlace: stampPlace ?? this.stampPlace,
    stampColor: stampColor ?? this.stampColor,
    firstOnly: firstOnly ?? this.firstOnly,
    password: password ?? this.password,
    takeOff: takeOff ?? this.takeOff,
    open: open ?? this.open,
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
    'look': look.name,
    'searchable': searchable,
    'sheetPaper': sheetPaper.name,
    'sheetLines': sheetLines,
    'numbers': numbers,
    'numberWay': numberWay.name,
    'numberPlace': numberPlace.name,
    'stamp': stamp,
    'stampPlace': stampPlace.name,
    'stampColor': stampColor,
    'firstOnly': firstOnly,
    'open': open,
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
      look: one(PageLook.values, j['look']),
      searchable: j['searchable'] as bool?,
      sheetPaper: one(SheetPaper.values, j['sheetPaper']),
      sheetLines: j['sheetLines'] as bool?,
      numbers: j['numbers'] as bool?,
      numberWay: one(NumberWay.values, j['numberWay']),
      numberPlace: one(InkPlace.values, j['numberPlace']),
      stamp: j['stamp'] as String?,
      stampPlace: one(InkPlace.values, j['stampPlace']),
      stampColor: number('stampColor', 0, 0xffffff),
      firstOnly: j['firstOnly'] as bool?,
      open: j['open'] as bool?,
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
    this.corners = const {},
    this.finding = const {},
    this.marks = const {},
    this.covers = const {},
    this.answers = const {},
    this.signatures = const [],
  });

  final List<ConverterItem> items;
  final List<PageSlot> slots;
  final ConverterTool? tool;
  final ConverterOptions options;

  /// Per picture (by [ConverterItem.id]).
  final Map<int, PictureCrop> crops;
  final Map<int, int> turns;

  /// Where the page is in a photo of it, as it's turned; and the photos
  /// it's being looked for in.
  final Map<int, PageCorners> corners;
  final Set<int> finding;

  /// Per file: what's put on its pages, what's blacked out, and answers.
  final Map<int, List<Mark>> marks;
  final Map<int, List<Cover>> covers;
  final Map<int, Map<int, String>> answers;

  /// Drawn or added since the app was opened, newest first. Never kept.
  final List<Signature> signatures;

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

  /// Whether pages were moved, turned or taken out.
  bool get arranged {
    var n = 0;
    for (final i in items) {
      final whole = i.kind.picture || i.whole;
      if (!whole && i.kind != FileKind.pdf) continue;
      for (var p = 0; p < (whole ? 1 : i.pages.length); p++, n++) {
        if (n >= slots.length) return true;
        final x = slots[n];
        if (x.item != i.id || x.turn != 0 || (!whole && x.page != p)) {
          return true;
        }
      }
    }
    return n != slots.length;
  }

  bool get busy => progress != null;

  /// Whether passwords are taken off: only from files opened with theirs.
  bool get takesOff => options.takeOff && taken.any((i) => i.opened);

  /// Whether there's something to make now.
  bool get canRun =>
      reading == 0 &&
      ready.isNotEmpty &&
      switch (tool) {
        ConverterTool.pages => slots.isNotEmpty,
        ConverterTool.stamp =>
          options.numbers || options.stamp.trim().isNotEmpty,
        ConverterTool.password => takesOff || options.password.isNotEmpty,
        _ => true,
      };

  ConverterItem? item(int id) => items.where((i) => i.id == id).firstOrNull;

  /// The tools that can do something with the files here.
  List<ConverterTool> get tools => [
    for (final t in ConverterTool.values)
      if (items.any(t.works)) t,
  ];

  /// The files the chosen tool works on.
  List<ConverterItem> get taken => [
    for (final i in items)
      if (tool?.works(i) ?? false) i,
  ];

  /// Those of [taken] with something done to them, for the tools where
  /// that's done page by page.
  List<ConverterItem> get ready => switch (tool) {
    ConverterTool.sign => [
      for (final i in taken)
        if (marks[i.id]?.isNotEmpty ?? false) i,
    ],
    ConverterTool.cover => [
      for (final i in taken)
        if (covers[i.id]?.isNotEmpty ?? false) i,
    ],
    ConverterTool.fill => [
      for (final i in taken)
        if (answers[i.id]?.isNotEmpty ?? false) i,
    ],
    ConverterTool.password when takesOff => [
      for (final i in taken)
        if (i.opened) i,
    ],
    _ => taken,
  };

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
    Map<int, PageCorners>? corners,
    Set<int>? finding,
    Map<int, List<Mark>>? marks,
    Map<int, List<Cover>>? covers,
    Map<int, Map<int, String>>? answers,
    List<Signature>? signatures,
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
    corners: corners ?? this.corners,
    finding: finding ?? this.finding,
    marks: marks ?? this.marks,
    covers: covers ?? this.covers,
    answers: answers ?? this.answers,
    signatures: signatures ?? this.signatures,
  );
}

/// A signature: only its ink, as a see-through PNG.
class Signature {
  const Signature(this.png, this.width, this.height);
  final Uint8List png;
  final int width;
  final int height;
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

  /// Whether papers can be scanned with this device's camera, and doing it.
  bool get scans => scansPages;
  Future<List<Uint8List>> scan() => scanPages();

  /// A look inside a file before it's added.
  Future<ConverterItem> look(int id, String name, Uint8List bytes) =>
      lookInside(id, name, bytes);

  /// Where the page is in the photo [bytes], or null when it's all of it.
  Future<PageCorners?> findCorners(Uint8List bytes, int turn) async {
    var px = await decodePicture(bytes, maxSide: 1600);
    if (turn != 0) px = px.turned(turn);
    return kIsWeb ? findPage(px) : compute(findPage, px);
  }

  /// The fields in a PDF.
  Future<List<FormField>> fields(Uint8List pdf) => compute(_fields, pdf);

  /// A PDF without its password; [PdfPasswordProblem] when it's another.
  Future<Uint8List> unlock(Uint8List pdf, String password) =>
      compute(unlockPdf, (pdf, password));

  /// A photo of a signature as only its ink; null when there's none on it.
  Future<Signature?> signature(Uint8List picture) async {
    final px = await decodePicture(picture, maxSide: 2000);
    return kIsWeb ? signatureOf(px) : compute(signatureOf, px);
  }
}

List<FormField> _fields(Uint8List pdf) => readForm(PdfReader(pdf));

Signature? signatureOf(Pixels px) {
  final ink = inkOnly(px);
  return ink == null
      ? null
      : Signature(encodePng(ink, alpha: true), ink.width, ink.height);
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
    final List<(double, double)> pages;
    final PdfNotes notes;
    try {
      (pages, notes) = await compute(_pdfFacts, bytes);
    } on PdfLockedProblem {
      return ConverterItem(
        id: id,
        name: name,
        bytes: bytes,
        kind: kind,
        path: path,
        locked: true,
        guarded: await compute(_opensAnyway, bytes),
      );
    }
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
  if (kind == FileKind.word || kind.table) {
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
    FileKind.oldSheet =>
      'it’s an old Excel file (.xls), or has a password. Open it in Excel '
          'and save it as .xlsx without one first.',
    _ => 'this kind of file can’t be converted here.',
  });
}

/// Whether a locked PDF can be read without a password.
bool _opensAnyway(Uint8List bytes) {
  try {
    PdfReader(bytes, password: '');
    return true;
  } catch (_) {
    return false;
  }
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

/// Whether the camera should open for papers as the converter shows (the
/// app icon's Scan).
final scanAskedProvider = NotifierProvider<ScanAsked, bool>(ScanAsked.new);

class ScanAsked extends Notifier<bool> {
  @override
  bool build() => false;

  void ask() => state = true;
  void done() => state = false;
}

class ConverterNotifier extends Notifier<ConverterState> {
  int _next = 1;
  ConvertRun? _run;
  Future<void> _adding = Future.value();

  /// Goes up as the files are cleared: those still being read stay out.
  int _cleared = 0;
  late String _key;

  /// What the files were chosen for, for when a locked one is opened.
  ConverterTool? _wanted;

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
          } else if (f.size > ConverterLimits.sheetBytes &&
              RegExp(
                r'\.(xls[xm]?|csv|tsv)$',
                caseSensitive: false,
              ).hasMatch(f.name)) {
            problem = ConverterLimits.sheetTooBig.message;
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
              locked: looked.locked,
              guarded: looked.guarded,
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
                    // None yet when it's locked.
                    for (var p = 0; p < made.pages.length; p++)
                      PageSlot(_next++, made.id, page: p)
                  else if (made.kind.picture || made.whole)
                    PageSlot(_next++, made.id),
                ],
        );
      }
      final tools = state.tools;
      if (tool != null) _wanted = tool;
      final wanted = tool ?? state.tool;
      state = state.copyWith(
        tool: () => tools.contains(wanted) ? wanted : _suggested(tools),
      );
      if (state.tool == ConverterTool.scan) unawaited(findPages());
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
    final kinds = {
      for (final i in state.items)
        i.kind.picture
            ? 'picture'
            : i.kind.table
            ? 'table'
            : i.kind.name,
    };
    final guess = switch (kinds.length == 1 ? kinds.single : '') {
      'word' => ConverterTool.word,
      'table' => ConverterTool.sheet,
      _ => ConverterTool.pages,
    };
    return tools.contains(guess) ? guess : tools.first;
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
      marks: {...state.marks}..remove(id),
      covers: {...state.covers}..remove(id),
      answers: {...state.answers}..remove(id),
      corners: {...state.corners}..remove(id),
      // A password goes with the last of the files.
      options: state.items.every((i) => i.id == id)
          ? state.options.copyWith(password: '', takeOff: false)
          : null,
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
    _wanted = null;
    state = state.copyWith(
      reading: 0,
      items: const [],
      slots: const [],
      crops: const {},
      turns: const {},
      corners: const {},
      finding: const {},
      marks: const {},
      covers: const {},
      answers: const {},
      tool: () => null,
      problems: const [],
      options: state.options.copyWith(
        name: '',
        password: '',
        takeOff: false,
        twoSides: false,
      ),
    );
  }

  void choose(ConverterTool tool) {
    if (!state.busy) {
      state = state.copyWith(tool: () => tool, problems: const []);
      if (tool == ConverterTool.scan) unawaited(findPages());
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
  void resetPages() => setSlots([for (final i in state.items) ..._pagesOf(i)]);

  List<PageSlot> _pagesOf(ConverterItem i) => [
    if (i.kind == FileKind.pdf)
      for (var p = 0; p < i.pages.length; p++) PageSlot(_next++, i.id, page: p)
    else if (i.kind.picture || i.whole)
      PageSlot(_next++, i.id),
  ];

  // ---- Pictures ----

  void setCrop(int item, PictureCrop crop) =>
      state = state.copyWith(crops: {...state.crops, item: crop});

  void turnPicture(int item) => state = state.copyWith(
    turns: {...state.turns, item: ((state.turns[item] ?? 0) + 90) % 360},
    crops: {...state.crops}..remove(item),
    corners: {
      ...state.corners,
      if (state.corners[item] case final c?) item: c.turned,
    },
  );

  // ---- Scans ----

  void setCorners(int item, PageCorners corners) =>
      state = state.copyWith(corners: {...state.corners, item: corners});

  /// Looks for the page in a photo once more.
  void findAgain(int item) {
    state = state.copyWith(corners: {...state.corners}..remove(item));
    unawaited(findPages());
  }

  bool _finding = false;

  /// Looks for the page in each photo that wasn't looked at yet, one after
  /// the other.
  Future<void> findPages() async {
    if (_finding) return;
    _finding = true;
    try {
      while (ref.mounted) {
        final next = state.items
            .where((i) => i.kind.picture && !state.corners.containsKey(i.id))
            .firstOrNull;
        if (next == null || state.tool != ConverterTool.scan) return;
        final turn = state.turns[next.id] ?? 0;
        state = state.copyWith(finding: {next.id});
        PageCorners? found;
        try {
          found = await ref
              .read(converterToolsProvider)
              .findCorners(next.bytes, turn);
        } catch (_) {
          // The whole picture then: its corners can be set by hand.
        }
        if (!ref.mounted) return;
        // Turned meanwhile: turned with it.
        var at = found ?? PageCorners.whole;
        for (
          var t = turn;
          t != (state.turns[next.id] ?? 0);
          t = (t + 90) % 360
        ) {
          at = at.turned;
        }
        state = state.copyWith(
          finding: const {},
          corners: state.item(next.id) == null
              ? null
              : {next.id: at, ...state.corners},
        );
      }
    } finally {
      _finding = false;
      if (ref.mounted && state.finding.isNotEmpty) {
        state = state.copyWith(finding: const {});
      }
    }
  }

  /// Moves a file one place earlier or later.
  void nudgeItem(int id, int by) {
    if (state.busy) return;
    final list = [...state.items];
    final i = list.indexWhere((x) => x.id == id), to = i + by;
    if (i < 0 || to < 0 || to >= list.length) return;
    list.insert(to, list.removeAt(i));
    state = state.copyWith(items: list);
    // Its pages go with it, as they were turned, left out and put in order.
    setSlots([
      for (final x in list)
        for (final s in state.slots)
          if (s.item == x.id) s,
    ]);
  }

  /// Pages from the phone's scanner: cut out and straight already.
  Future<void> addScans(List<Uint8List> pages) async {
    if (pages.isEmpty) return;
    final day = DateTime.now();
    String two(int n) => '$n'.padLeft(2, '0');
    final first = state.items.length;
    final name = 'Scan ${day.year}-${two(day.month)}-${two(day.day)}';
    final before = {for (final i in state.items) i.id};
    final adding = add([
      for (final (i, p) in pages.indexed)
        (
          name: '$name page ${first + i + 1}.jpg',
          path: null,
          size: p.length,
          read: () async => p,
        ),
    ]);
    await adding;
    if (!ref.mounted) return;
    final options = state.options;
    state = state.copyWith(
      corners: {
        ...state.corners,
        for (final i in state.items)
          if (!before.contains(i.id)) i.id: PageCorners.whole,
      },
      tool: state.items.every((i) => i.kind.picture)
          ? () => ConverterTool.scan
          : null,
      options: options.name.isEmpty ? options.copyWith(name: name) : null,
    );
  }

  // ---- On the pages ----

  void setMarks(int item, List<Mark> marks) =>
      state = state.copyWith(marks: {...state.marks, item: marks});

  void setCovers(int item, List<Cover> covers) =>
      state = state.copyWith(covers: {...state.covers, item: covers});

  void setAnswers(int item, Map<int, String> answers) =>
      state = state.copyWith(answers: {...state.answers, item: answers});

  void addSignature(Signature s) =>
      state = state.copyWith(signatures: [s, ...state.signatures.take(5)]);

  void removeSignature(Signature s) => state = state.copyWith(
    signatures: [
      for (final x in state.signatures)
        if (x != s) x,
    ],
  );

  /// Opens a locked PDF; why not, or null when it's open now.
  Future<String?> unlock(int id, String password) async {
    final item = state.item(id);
    if (item == null || !item.locked) return null;
    final tools = ref.read(converterToolsProvider);
    final ConverterItem looked;
    try {
      final open = await tools.unlock(item.bytes, password);
      looked = await tools.look(id, item.name, open);
    } on ConverterProblem catch (e) {
      return e.message;
    } catch (_) {
      return 'It couldn’t be opened.';
    }
    if (!ref.mounted || state.item(id)?.locked != true) return null;
    state = state.copyWith(
      items: [
        for (final i in state.items)
          if (i.id != id)
            i
          else
            ConverterItem(
              id: id,
              name: item.name,
              bytes: looked.bytes,
              kind: looked.kind,
              path: item.path,
              pages: looked.pages,
              notes: looked.notes,
              opened: true,
            ),
      ],
      options: state.options.copyWith(takeOff: true),
    );
    // Its pages come after those of the files before it; what was done with
    // the others stays.
    final before = {
      for (final i in state.items.takeWhile((i) => i.id != id)) i.id,
    };
    final others = [
      for (final s in state.slots)
        if (s.item != id) s,
    ];
    final at = others.lastIndexWhere((s) => before.contains(s.item)) + 1;
    setSlots([
      ...others.take(at),
      ..._pagesOf(state.item(id)!),
      ...others.skip(at),
    ]);
    if (state.tool == null) {
      final tools = state.tools;
      final next = tools.contains(_wanted) ? _wanted : _suggested(tools);
      if (next != null) choose(next);
    }
    return null;
  }

  /// Puts something that was made among the files, to go on with it.
  Future<void> goOn(ConvertedFile f) async {
    if (state.busy) return;
    startAgain();
    await add([
      (
        name: f.name,
        path: null,
        size: f.bytes.length,
        read: () async => f.bytes,
      ),
    ]);
  }

  // ---- Presets ----

  void usePreset(ConverterPreset p) => setOptions(
    state.options.withJson({...state.options.toJson(), ...p.choices}),
  );

  void savePreset(String name) {
    final tool = state.tool;
    final clean = name.trim();
    if (tool == null || clean.isEmpty) return;
    final all = state.options.toJson();
    final keep = _kept(tool);
    state = state.copyWith(
      presets: [
        for (final p in state.presets)
          if (p.tool != tool || p.name != clean) p,
        ConverterPreset(clean, tool, {for (final k in keep) k: all[k]}),
      ],
    );
    _remember();
  }

  /// Whether [tool] has choices worth keeping under a name.
  static bool saves(ConverterTool tool) => _kept(tool).isNotEmpty;

  static List<String> _kept(ConverterTool tool) => switch (tool) {
    ConverterTool.word => const <String>[],
    ConverterTool.pages => const ['paper', 'margin', 'full'],
    ConverterTool.shrink => const ['limit', 'flatten'],
    ConverterTool.toPictures => const ['png', 'dpi'],
    ConverterTool.picture => const [
      'png', 'size', 'long', 'width', 'height', 'photo', 'whole', //
      'under', 'limit',
    ],
    ConverterTool.scan => const ['look', 'searchable'],
    ConverterTool.sheet => const ['sheetPaper', 'sheetLines'],
    ConverterTool.stamp => const [
      'numbers', 'numberWay', 'numberPlace', 'stamp', //
      'stampPlace', 'stampColor', 'firstOnly',
    ],
    _ => const <String>[],
  };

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
    if (state.tool == ConverterTool.scan) {
      final one = state.taken.firstOrNull;
      return one == null ? 'Scan' : baseNameOf(one.name);
    }
    final used = {for (final s in state.slots) s.item};
    final first = state.items.where((i) => used.contains(i.id)).firstOrNull;
    if (first == null) return 'New PDF';
    final base = baseNameOf(first.name);
    // Not the original's own name, so it isn't saved over it.
    return first.kind == FileKind.pdf ? '$base (new)' : base;
  }

  /// How the pages of [s] are saved: a Word file or table in it can't be
  /// split, as its pages aren't known yet.
  static SplitWay splitOf(ConverterState s) =>
      s.slots.any((p) => s.item(p.item)?.whole ?? false)
      ? SplitWay.one
      : s.options.split;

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
    final items = s.ready;
    if (items.isEmpty) return null;
    final files = [for (final i in items) i.source];
    switch (s.tool!) {
      case ConverterTool.word:
        return WordJob(files);
      case ConverterTool.sheet:
        return SheetJob(files, paper: o.sheetPaper, lines: o.sheetLines);
      case ConverterTool.scan:
        return ScanJob(
          files,
          name: _cleanName(o.name.isEmpty ? suggestedName : o.name),
          corners: {for (final (n, i) in items.indexed) n: ?s.corners[i.id]},
          turns: {for (final (n, i) in items.indexed) n: ?s.turns[i.id]},
          look: o.look,
          pictures: o.scanPictures,
          twoSides: o.twoSides && items.length > 1,
          searchable: o.searchable && readsPictures,
          room: _most,
        );
      case ConverterTool.sign:
        return MarkJob(files, [for (final i in items) s.marks[i.id]!]);
      case ConverterTool.cover:
        return CoverJob(files, [for (final i in items) s.covers[i.id]!]);
      case ConverterTool.fill:
        return FillJob(files, [
          for (final i in items) s.answers[i.id]!,
        ], open: o.open);
      case ConverterTool.stamp:
        if (!o.numbers && o.stamp.trim().isEmpty) return null;
        return StampJob(
          files,
          numbers: o.numbers ? o.numberWay : null,
          numberPlace: o.numberPlace,
          from: o.numberFrom,
          stamp: o.stamp,
          under: o.under,
          color: o.stampColor,
          place: o.stampPlace,
          firstOnly: o.firstOnly,
        );
      case ConverterTool.password:
        if (!s.takesOff && o.password.isEmpty) return null;
        return PasswordJob(files, s.takesOff ? null : o.password);
      case ConverterTool.text:
        return TextJob(files);
      case ConverterTool.toWord:
        return TextJob(files, word: true);
      case ConverterTool.pages:
        if (s.slots.isEmpty) return null;
        final at = {for (final (n, i) in items.indexed) i.id: n};
        final name = _cleanName(o.name.isEmpty ? suggestedName : o.name);
        final split = splitOf(s);
        final parts = partsOf(s.slots.length, split, o.partPages);
        final digits = '${s.slots.length}'.length;
        String two(int n) => '$n'.padLeft(digits, '0');
        return BuildPdfJob(
          files,
          [
            for (final (from, to) in parts)
              (
                parts.length == 1 && split == SplitWay.one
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
    final originals = {for (final i in state.ready) ?i.path};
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
