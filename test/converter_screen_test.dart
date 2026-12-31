// The File converter page: adding files, choosing, converting, the results
// and where they can go. Everything here is made up.
import 'dart:math' as math;
import 'dart:async';

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/converter/converter_screen.dart';
import 'package:client_tracker/screens/converter/converter_send.dart';
import 'package:client_tracker/services/converter/convert_runner.dart';
import 'package:client_tracker/services/converter/converter_jobs.dart';
import 'package:client_tracker/services/converter/app_convert_host.dart'
    show decodePicture;
import 'package:client_tracker/services/converter/converter_problem.dart';
import 'package:client_tracker/services/converter/marks.dart';
import 'package:client_tracker/services/converter/pdf_form.dart' as pdf_form;
import 'package:client_tracker/services/converter/pdf_tools.dart';
import 'package:client_tracker/services/converter/scan/page_finder.dart';
import 'package:client_tracker/services/converter/scan/scan_job.dart';
import 'package:client_tracker/services/converter/text/text_job.dart';
import 'package:client_tracker/services/converter/word/word_job.dart';
import 'package:client_tracker/services/converter/converter_state.dart';
import 'package:client_tracker/services/converter/jpeg.dart';
import 'package:client_tracker/services/converter/pdf_reader.dart';
import 'package:client_tracker/services/converter/pictures.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/drive_service.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_fixtures.dart';
import 'converter_engine_test.dart' show textPdf;
import 'converter_fakes.dart';
import 'converter_tools_test.dart' show formPdf, paperPhoto;
import 'word_samples.dart' show docx, p;
import 'review_fonts.dart';
import 'test_helpers.dart';

/// Reads files at once and hands over each job, for the test to finish.
class FakeTools extends ConverterTools {
  FakeTools();

  ConvertJob? job;
  Completer<List<ConvertedFile>>? _run;
  void Function(double, String)? say;
  bool cancelled = false;

  @override
  ConvertRun start(ConvertJob j, void Function(double, String) onProgress) {
    job = j;
    say = onProgress;
    cancelled = false;
    final c = _run = Completer<List<ConvertedFile>>();
    return ConvertRun(c.future, () {
      cancelled = true;
      if (!c.isCompleted) c.completeError(const ConvertCancelled());
    });
  }

  void finish(List<ConvertedFile> files) => _run!.complete(files);
  void fail(String why) => _run!.completeError(ConverterProblem(why));

  @override
  Future<Pixels> drawPage(Uint8List pdf, int page, double dpi) async =>
      sheet(212, 300, page);

  /// What the phone's scanner gives; null: there's none.
  List<Uint8List>? camera;

  @override
  bool get scans => camera != null;

  @override
  Future<List<Uint8List>> scan() async => camera!;

  @override
  Future<PageCorners?> findCorners(Uint8List bytes, int turn) async =>
      const PageCorners([(.1, .1), (.9, .12), (.88, .9), (.12, .88)]);

  @override
  Future<List<pdf_form.FormField>> fields(Uint8List pdf) async =>
      pdf_form.readForm(PdfReader(pdf));

  @override
  Future<Uint8List> unlock(Uint8List pdf, String password) async =>
      unlockPdf((pdf, password));

  @override
  Future<Signature?> signature(Uint8List picture) async =>
      signatureOf(await decodePicture(picture));

  @override
  Future<ConverterItem> look(int id, String name, Uint8List bytes) async {
    final kind = kindOfFile(bytes, name);
    if (kind == FileKind.pdf) {
      final PdfReader pdf;
      try {
        pdf = PdfReader(bytes);
      } on PdfLockedProblem {
        return ConverterItem(
          id: id,
          name: name,
          bytes: bytes,
          kind: kind,
          locked: true,
        );
      }
      return ConverterItem(
        id: id,
        name: name,
        bytes: bytes,
        kind: kind,
        pages: [for (final p in pdf.pages) (p.width, p.height)],
        notes: pdf.notes,
      );
    }
    if (kind == FileKind.jpeg) {
      final f = JpegFacts.read(bytes)!;
      return ConverterItem(
        id: id,
        name: name,
        bytes: bytes,
        kind: kind,
        width: f.width,
        height: f.height,
      );
    }
    return lookInside(id, name, bytes);
  }
}

late Uint8List letter;
late Uint8List form;
late Uint8List portrait;
late Uint8List fields;
late Uint8List locked;
late Uint8List paper;
final wordFile = docx(p('Dear Sir or Madam,'));

void main() {
  setUpAll(() async {
    await loadReviewFonts();
    letter = await textPdf(5, word: 'Letter');
    form = await textPdf(2, word: 'Form');
    portrait = encodeJpeg(photo(600, 800));
    fields = await formPdf();
    locked = (await PasswordJob([
      SourceFile('Bank.pdf', letter, FileKind.pdf),
    ], 'open1').run(TestHost())).single.bytes;
    paper = encodeJpeg(
      paperPhoto(600, 800, const [(.1, .1), (.9, .12), (.88, .9), (.12, .88)]),
    );
  });

  late FakeTools tools;

  Future<ProviderContainer> show(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    double ratio = 1,
    double text = 1,
    Brightness brightness = Brightness.light,
    List<Object> overrides = const [],
    ({bool task, bool client}) targets = (task: false, client: false),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    tools = FakeTools();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          converterToolsProvider.overrideWithValue(tools),
          converterTargetsProvider.overrideWithValue(targets),
          ...overrides.cast(),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: size.width / ratio < 900
              ? touchTargets(buildAppTheme(brightness))
              : buildAppTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: const Scaffold(body: ConverterScreen()),
        ),
      ),
    );
    await tester.pump();
    return ProviderScope.containerOf(
      tester.element(find.byType(ConverterScreen)),
    );
  }

  Future<void> add(
    WidgetTester tester,
    ProviderContainer c,
    List<(String, Uint8List)> files,
  ) async {
    await tester.runAsync(
      () => c.read(converterProvider.notifier).add([
        for (final (name, bytes) in files)
          (
            name: name,
            path:
                r'C:\Made up\'
                '$name',
            size: bytes.length,
            read: () async => bytes,
          ),
      ]),
    );
    await settle(tester);
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  /// Taps a tool's card, opening the list of all of them when it's there.
  Future<void> chooseTool(WidgetTester tester, Finder tool) async {
    if (tool.evaluate().isEmpty) {
      await tester.ensureVisible(key('converter-more-tools'));
      await tester.pump();
      await tester.tap(key('converter-more-tools'));
      await settle(tester);
      await tester.ensureVisible(tool);
      await tester.tap(tool);
      return settle(tester);
    }
    await tester.ensureVisible(tool);
    await tester.pump();
    await tester.tap(tool);
  }

  group('page', () {
    testWidgets('empty: what it does, and that nothing is sent', (
      tester,
    ) async {
      await show(tester);
      expect(find.textContaining('No file is sent'), findsOneWidget);
      for (final t in ConverterTool.values) {
        expect(key('converter-start-${t.name}'), findsOneWidget);
      }
    });

    testWidgets('files: what can be done with them, and those that can’t', (
      tester,
    ) async {
      final c = await show(tester);
      await add(tester, c, [
        ('Letter.pdf', letter),
        ('Notes.txt', Uint8List.fromList('hello'.codeUnits)),
      ]);
      // The pages themselves say what was added.
      expect(find.textContaining('5 pages'), findsWidgets);
      expect(find.textContaining('1 file  '), findsNothing);
      expect(find.textContaining('Notes.txt: this kind'), findsOneWidget);
      expect(key('converter-tool-picture'), findsNothing);
      // The likeliest first; the rest behind one button.
      expect(key('converter-tool-pages'), findsOneWidget);
      expect(key('converter-tool-toPictures'), findsNothing);
      await chooseTool(tester, key('converter-tool-toPictures'));
      await tester.pump();
      expect(c.read(converterProvider).tool, ConverterTool.toPictures);
      expect(
        find.text('1 file  ${sizeInWords(letter.length)}'),
        findsOneWidget,
      );
      await chooseTool(tester, key('converter-tool-pages'));
      await tester.pump();
      expect(find.text('5 pages'), findsOneWidget);
      // Turned: it can be undone.
      expect(key('converter-pages-reset'), findsNothing);
      await tester.tap(key('converter-pages-turn-all'));
      await tester.pump();
      expect(c.read(converterProvider).slots.first.turn, 90);
      await tester.tap(key('converter-pages-reset'));
      await tester.pump();
      expect(c.read(converterProvider).arranged, isFalse);
    });

    testWidgets('one picture: make a PDF, and little else to look at', (
      tester,
    ) async {
      final c = await show(tester);
      await add(tester, c, [('Passport.jpg', portrait)]);
      expect(find.text('Make a PDF'), findsOneWidget);
      expect(key('converter-name'), findsNothing);
      expect(key('converter-pages-turn-all'), findsNothing);
      expect(find.textContaining('One PDF · A4'), findsOneWidget);
      await tester.tap(key('converter-options'));
      await settle(tester);
      expect(key('converter-name'), findsOneWidget);
      expect(key('converter-margin'), findsOneWidget);
      await tester.tap(key('converter-options'));
      await settle(tester);
      await tester.tap(key('converter-run'));
      await tester.pump();
      expect(tools.job, isA<BuildPdfJob>());
      tools.finish(const []);
      await settle(tester);
      await tester.tap(key('converter-clear'));
      await settle(tester);
      expect(key('converter-welcome'), findsOneWidget);
    });

    testWidgets('a file that’s too big is refused without reading it', (
      tester,
    ) async {
      final c = await show(tester);
      var read = false;
      await tester.runAsync(
        () => c.read(converterProvider.notifier).add([
          (
            name: 'Huge.pdf',
            path: null,
            size: ConverterLimits.fileBytes + 1,
            read: () async {
              read = true;
              return letter;
            },
          ),
        ]),
      );
      await tester.pump();
      expect(read, isFalse);
      expect(find.textContaining('Huge.pdf: it’s'), findsOneWidget);
    });

    testWidgets('pages: turned, taken out, moved, then one PDF', (
      tester,
    ) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter), ('Form.pdf', form)]);
      expect(c.read(converterProvider).slots, hasLength(7));
      await tester.ensureVisible(key('converter-turn-1'));
      await tester.pump();
      await tester.tap(key('converter-turn-1'));
      await tester.pump();
      await tester.tap(key('converter-out-2'));
      await tester.pump();
      final first = c.read(converterProvider).slots.first;
      expect(first.turn, 90);
      expect(c.read(converterProvider).slots, hasLength(6));
      // Dragged onto the third place.
      final from = tester.getCenter(key('converter-page-${first.id}'));
      final third = c.read(converterProvider).slots[2].id;
      final g = await tester.startGesture(from);
      // Held first, as on a phone.
      await tester.pump(const Duration(milliseconds: 400));
      await g.moveBy(const Offset(20, 0));
      await tester.pump();
      await g.moveTo(tester.getCenter(key('converter-page-$third')));
      await tester.pump();
      await g.up();
      await settle(tester);
      expect(c.read(converterProvider).slots[2].id, first.id);
      await tester.ensureVisible(key('converter-options'));
      await tester.pump();
      await tester.tap(key('converter-options'));
      await settle(tester);
      await tester.enterText(key('converter-name'), 'All: papers.pdf');
      await tester.tap(key('converter-run'));
      await tester.pump();
      final job = tools.job! as BuildPdfJob;
      expect(job.parts.single.$1, 'All  papers');
      expect(job.parts.single.$2, hasLength(6));
      expect(job.parts.single.$2[2].turn, 90);
      expect(key('converter-cancel'), findsOneWidget);
      tools.say!(.5, 'Adding pages');
      await tester.pump();
      expect(find.text('Adding pages'), findsOneWidget);
      tools.finish([
        ConvertedFile('All papers.pdf', letter, before: 90000, pages: 6),
      ]);
      await settle(tester);
      expect(find.text('All papers.pdf'), findsOneWidget);
      expect(find.textContaining('90 KB →'), findsOneWidget);
    });

    testWidgets('selecting pages: keep only these', (tester) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      c.read(converterProvider.notifier).choose(ConverterTool.pages);
      await settle(tester);
      final slots = c.read(converterProvider).slots;
      await tester.tap(key('converter-page-${slots[1].id}'));
      await tester.tap(key('converter-page-${slots[3].id}'));
      await tester.pump();
      expect(find.textContaining('2 selected'), findsOneWidget);
      await tester.tap(key('converter-pages-only'));
      await tester.pump();
      expect(c.read(converterProvider).slots.map((s) => s.page), [1, 3]);
      await tester.tap(key('converter-pages-remove'));
      await settle(tester);
      expect(find.text('All pages are taken out'), findsOneWidget);
      await tester.tap(find.text('Put them back'));
      await settle(tester);
      expect(c.read(converterProvider).slots, hasLength(5));
    });

    testWidgets('Word files: made into PDFs, and not kept in memory', (
      tester,
    ) async {
      final c = await show(tester);
      await add(tester, c, [
        ('Letter.docx', wordFile),
        ('Statement.docx', wordFile),
        ('Letter.pdf', letter),
      ]);
      await chooseTool(tester, key('converter-tool-word'));
      await tester.pump();
      expect(find.textContaining('not used here'), findsOneWidget);
      expect(find.text('Make 2 PDFs'), findsOneWidget);
      final items = c.read(converterProvider).items;
      expect(items.first.size, wordFile.length);
      expect(items.first.bytes, isEmpty);
      await tester.tap(key('converter-run'));
      await tester.pump();
      final job = tools.job! as WordJob;
      expect(job.files.map((f) => f.name), ['Letter.docx', 'Statement.docx']);
      expect(job.files.first.path, isNotNull);
      tools.finish([
        ConvertedFile(
          'Letter.pdf',
          letter,
          pages: 5,
          warnings: const ['Its comments are left out.'],
        ),
      ]);
      await settle(tester);
      expect(find.textContaining('Its comments are left out'), findsOneWidget);
    });

    testWidgets('Cancel stops it and nothing is made', (tester) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      await tester.tap(key('converter-run'));
      await tester.pump();
      await tester.tap(key('converter-cancel'));
      await settle(tester);
      expect(tools.cancelled, isTrue);
      expect(c.read(converterProvider).results, isEmpty);
      expect(key('converter-run'), findsOneWidget);
    });

    testWidgets('a file that can’t be done says why', (tester) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      await tester.tap(key('converter-run'));
      await tester.pump();
      tools.fail('This PDF has a password.');
      await settle(tester);
      expect(find.text('This PDF has a password.'), findsOneWidget);
    });

    testWidgets('own choices are saved under a name and used again', (
      tester,
    ) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      await chooseTool(tester, key('converter-tool-shrink'));
      await tester.pump();
      await tester.tap(key('converter-preset-Under 500 KB'));
      await tester.pump();
      expect(c.read(converterProvider).options.limit, 500000);
      await tester.enterText(
        find.descendant(
          of: key('converter-limit'),
          matching: find.byType(TextField),
        ),
        '300',
      );
      await tester.tap(key('converter-save-preset'));
      await settle(tester);
      await tester.enterText(key('converter-preset-name'), 'Embassy');
      await tester.pump();
      await tester.tap(key('converter-preset-save'));
      await settle(tester);
      await tester.tap(key('converter-preset-Under 5 MB'));
      await tester.pump();
      await tester.tap(key('converter-preset-Embassy'));
      await tester.pump();
      expect(c.read(converterProvider).options.limit, 300000);
      await tester.tap(key('converter-run'));
      await tester.pump();
      expect((tools.job! as ShrinkJob).limit, 300000);
      tools.finish(const []);
      await settle(tester);
      // Kept for next time.
      c.invalidate(converterProvider);
      expect(c.read(converterProvider).presets.single.name, 'Embassy');
    });

    testWidgets('a number that can’t be used stops it, and says so', (
      tester,
    ) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      await chooseTool(tester, key('converter-tool-shrink'));
      await tester.pump();
      final field = find.descendant(
        of: key('converter-limit'),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '0');
      await tester.tap(key('converter-run'));
      await tester.pump();
      expect(tools.job, isNull);
      expect(find.textContaining('can’t be used'), findsOneWidget);
      await tester.enterText(field, '2');
      await tester.tap(key('converter-run'));
      await tester.pump();
      expect(tools.job, isNotNull);
      tools.finish(const []);
      await settle(tester);
    });

    testWidgets('files still being read when cleared stay out', (tester) async {
      final c = await show(tester);
      final wait = Completer<Uint8List>();
      final n = c.read(converterProvider.notifier);
      final adding = n.add([
        for (final name in ['Slow.pdf', 'Next.pdf'])
          (
            name: name,
            path: null,
            size: letter.length,
            read: () => wait.future,
          ),
      ]);
      await tester.pump();
      expect(c.read(converterProvider).reading, 2);
      n.startAgain();
      wait.complete(letter);
      await tester.runAsync(() => adding);
      await tester.pump();
      expect(c.read(converterProvider).items, isEmpty);
      expect(c.read(converterProvider).reading, 0);
      // And the next ones are read as ever.
      await add(tester, c, [('Letter.pdf', letter)]);
      expect(c.read(converterProvider).items, hasLength(1));
      expect(c.read(converterProvider).reading, 0);
    });

    testWidgets('older results that go to save memory are told about', (
      tester,
    ) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      for (var i = 0; i < 4; i++) {
        await tester.tap(key('converter-run'));
        await tester.pump();
        tools.finish([ConvertedFile('Big $i.pdf', Uint8List(90000000))]);
        await settle(tester);
      }
      final s = c.read(converterProvider);
      expect(s.gone, greaterThan(0));
      expect(s.results.length + s.gone, 4);
      expect(key('converter-results-gone'), findsOneWidget);
    });

    testWidgets('a small phone: everything fits', (tester) async {
      final c = await show(tester, size: const Size(320, 640), text: 1.3);
      await add(tester, c, [('Letter.pdf', letter), ('Photo.jpg', portrait)]);
      for (final t in ['shrink', 'picture', 'pages']) {
        final tool = key('converter-tool-$t');
        await chooseTool(tester, tool);
        await settle(tester);
        expect(tester.takeException(), isNull, reason: t);
      }
    });

    testWidgets('passport photo: dragged into place', (tester) async {
      final c = await show(tester);
      await add(tester, c, [('Photo.jpg', portrait)]);
      await chooseTool(tester, key('converter-tool-picture'));
      await tester.pump();
      final n = c.read(converterProvider.notifier);
      n.setOptions(
        c
            .read(converterProvider)
            .options
            .copyWith(size: SizeWay.exact, width: 600, height: 600),
      );
      await settle(tester);
      final id = c.read(converterProvider).items.single.id;
      await seen(tester, key('converter-drag-$id'));
      await tester.drag(key('converter-drag-$id'), const Offset(0, 400));
      await tester.pump();
      final crop = c.read(converterProvider).crops[id]!;
      // Down to the picture's top edge and no further.
      expect(crop.part(600, 800, 600, 600).$2, closeTo(0, .01));
      await tester.tap(key('converter-run'));
      await tester.pump();
      final job = tools.job! as PictureJob;
      expect(job.exact, (600, 600));
      expect(job.crops[0]!.y, crop.y);
      tools.finish(const []);
      await settle(tester);
    });

    testWidgets('a preview, and results can be taken away', (tester) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      await tester.tap(key('converter-run'));
      await tester.pump();
      tools.finish([ConvertedFile('New.pdf', form, pages: 2)]);
      await settle(tester);
      final id = c.read(converterProvider).results.single.id;
      await tester.tap(key('converter-preview-$id'));
      await settle(tester);
      expect(key('converter-preview-pages'), findsOneWidget);
      await tester.tap(key('converter-preview-close'));
      await settle(tester);
      await tester.tap(key('converter-result-remove-$id'));
      await tester.pump();
      expect(c.read(converterProvider).results, isEmpty);
    });
  });

  group('the newer tools', () {
    Future<void> tap(WidgetTester tester, String k) async {
      if (k.startsWith('converter-tool-')) {
        await chooseTool(tester, key(k));
        return settle(tester);
      }
      if (find
          .descendant(
            of: key('converter-scroll'),
            matching: key(k),
            skipOffstage: false,
          )
          .evaluate()
          .isNotEmpty) {
        await seen(tester, key(k));
      }
      await tester.tap(key(k));
      await settle(tester);
    }

    testWidgets('a locked PDF asks for its password, then the lock is off', (
      tester,
    ) async {
      final c = await show(tester);
      await add(tester, c, [('Bank.pdf', locked)]);
      final id = c.read(converterProvider).items.single.id;
      expect(find.textContaining('needs its password'), findsOneWidget);
      expect(key('converter-run'), findsNothing);
      await tester.enterText(key('converter-unlock-$id'), 'nope');
      await tester.runAsync(() => tester.tap(key('converter-unlock-go-$id')));
      await settle(tester);
      expect(find.textContaining('isn’t its password'), findsOneWidget);
      await tester.enterText(key('converter-unlock-$id'), 'open1');
      await tester.runAsync(() => tester.tap(key('converter-unlock-go-$id')));
      await settle(tester);
      expect(c.read(converterProvider).slots, hasLength(5));
      await tap(tester, 'converter-tool-password');
      expect(find.text('Take password off'), findsOneWidget);
      await tap(tester, 'converter-run');
      expect((tools.job! as PasswordJob).password, isNull);
      tools.finish(const []);
      await settle(tester);
    });

    testWidgets('a password: not too short, and never kept', (tester) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      await tap(tester, 'converter-tool-password');
      expect(
        tester.widget<FilledButton>(key('converter-run')).onPressed,
        isNull,
      );
      final field = find.descendant(
        of: key('converter-password'),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, 'abc');
      await tester.pump();
      await tap(tester, 'converter-run');
      expect(tools.job, isNull);
      expect(find.text('At least 4 letters'), findsOneWidget);
      // What's said is over the main button, not on it.
      expect(
        tester.getBottomLeft(find.byType(SnackBar)).dy,
        lessThanOrEqualTo(tester.getTopLeft(key('converter-run')).dy),
      );
      await tester.enterText(field, 'abcd');
      await tester.pump();
      await tap(tester, 'converter-run');
      expect((tools.job! as PasswordJob).password, 'abcd');
      tools.finish([
        ConvertedFile('Letter (locked).pdf', locked, password: 'open1'),
      ]);
      await settle(tester);
      // It can still be looked at here.
      final id = c.read(converterProvider).results.single.id;
      await tap(tester, 'converter-preview-$id');
      expect(key('converter-preview-pages'), findsOneWidget);
      await tap(tester, 'converter-preview-close');
      c.invalidate(converterProvider);
      expect(c.read(converterProvider).options.password, '');
    });

    testWidgets('numbers and a stamp', (tester) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      await tap(tester, 'converter-tool-stamp');
      await tap(tester, 'converter-numbers');
      await tap(tester, 'converter-stamp-Copy');
      await tap(tester, 'converter-stamp-office');
      await tap(tester, 'converter-run');
      final job = tools.job! as StampJob;
      expect(job.numbers, NumberWay.of);
      expect(job.stamp, 'Copy');
      expect(job.under, contains('Studies and Awards Limited, '));
      tools.finish(const []);
      await settle(tester);
      // A date isn't used again another day.
      c.invalidate(converterProvider);
      expect(c.read(converterProvider).options.stamp, 'Copy');
      expect(c.read(converterProvider).options.under, '');
    });

    testWidgets('scans: found, set by hand, named', (tester) async {
      final c = await show(tester);
      await add(tester, c, [('IMG_1.jpg', paper), ('IMG_2.jpg', paper)]);
      await tap(tester, 'converter-tool-scan');
      final ids = [for (final i in c.read(converterProvider).items) i.id];
      expect(c.read(converterProvider).corners, hasLength(2));
      await tap(tester, 'converter-corners-${ids.first}');
      expect(key('corner-editor'), findsOneWidget);
      await tester.drag(key('corner-0'), const Offset(-10, -10));
      await settle(tester);
      expect(
        c.read(converterProvider).corners[ids.first]!.points.first.$1,
        lessThan(.1),
      );
      await tap(tester, 'corners-whole');
      expect(c.read(converterProvider).corners[ids.first]!.isWhole, isTrue);
      await tap(tester, 'corners-find');
      expect(c.read(converterProvider).corners[ids.first]!.isWhole, isFalse);
      await tap(tester, 'corners-done');
      await tap(tester, 'converter-scan-later-${ids.first}');
      expect(c.read(converterProvider).items.first.id, ids.last);
      final name = find.descendant(
        of: key('converter-scan-name'),
        matching: find.byType(TextField),
      );
      await tester.enterText(name, 'Tori Sample');
      await tester.pump();
      await tap(tester, 'converter-scan-name-Passport');
      await tap(tester, 'converter-scan-name-ID card');
      await tap(tester, 'converter-two-sides');
      await tap(tester, 'converter-run');
      final job = tools.job! as ScanJob;
      expect(job.name, 'ID card – Tori Sample');
      expect(job.twoSides, isTrue);
      expect(job.corners, hasLength(2));
      tools.finish(const []);
      await settle(tester);
    });

    testWidgets('a phone: scanned with its camera, then more pages', (
      tester,
    ) async {
      final c = await show(tester, size: const Size(390, 844));
      tools.camera = [paper, paper];
      c.read(converterProvider.notifier).clearProblems();
      c.invalidate(converterProvider);
      await settle(tester);
      await tester.runAsync(() => tester.tap(key('converter-scan')));
      await settle(tester);
      final s = c.read(converterProvider);
      expect(s.tool, ConverterTool.scan);
      expect(s.items, hasLength(2));
      expect(s.items.last.name, contains('page 2'));
      expect(s.options.name, startsWith('Scan '));
      // Cut out already: not looked at again.
      expect(s.corners.values.every((x) => x.isWhole), isTrue);
      await tester.runAsync(() => tester.tap(key('converter-scan-more')));
      await settle(tester);
      expect(c.read(converterProvider).items, hasLength(4));
      expect(c.read(converterProvider).items.last.name, contains('page 4'));
    });

    testWidgets('signing: drawn, put on the page, moved', (tester) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      final id = c.read(converterProvider).items.single.id;
      final png = encodePng(
        Pixels(
          40,
          16,
          Uint8List.fromList([
            for (var i = 0; i < 640; i++) ...[0, 0, 0, i.isEven ? 255 : 0],
          ]),
        ),
        alpha: true,
      );
      c.read(converterProvider.notifier).addSignature(Signature(png, 40, 16));
      await tap(tester, 'converter-tool-sign');
      // Nothing on it yet: the main button opens the pages.
      await tap(tester, 'converter-run');
      expect(tools.job, isNull);
      expect(key('sign-editor'), findsOneWidget);
      await tap(tester, 'sign-signature');
      await tester.tapAt(
        tester.getTopLeft(key('sign-page-0')) + const Offset(300, 300),
      );
      await settle(tester);
      Mark mark() => c.read(converterProvider).marks[id]!.single;
      expect(mark().kind, MarkKind.signature);
      final before = mark().x;
      await tester.drag(key('sign-mark-${mark().id}'), const Offset(60, 0));
      await settle(tester);
      expect(mark().x, greaterThan(before));
      await tap(tester, 'sign-everywhere');
      expect(c.read(converterProvider).marks[id], hasLength(5));
      expect(find.text('It’s on every page now.'), findsOneWidget);
      await tap(tester, 'editor-done');
      expect(find.text('5 things added'), findsOneWidget);
      await tap(tester, 'converter-run');
      expect((tools.job! as MarkJob).marks.single, hasLength(5));
      tools.finish(const []);
      await settle(tester);
    });

    testWidgets('text and ticks', (tester) async {
      final c = await show(tester, size: const Size(390, 844));
      await add(tester, c, [('Letter.pdf', letter)]);
      final id = c.read(converterProvider).items.single.id;
      await tap(tester, 'converter-tool-sign');
      await tap(tester, 'converter-edit-$id');
      await tap(tester, 'sign-text');
      final page = tester.getTopLeft(key('sign-page-0'));
      await tester.tapAt(page + const Offset(60, 60));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, 'Agreed');
      await tester.pump();
      await tester.tap(find.byType(FilledButton).last);
      await settle(tester);
      await tap(tester, 'sign-tick');
      await tester.tapAt(page + const Offset(40, 160));
      await tester.pump();
      await tester.tapAt(page + const Offset(40, 200));
      await settle(tester);
      expect(c.read(converterProvider).marks[id]!.map((m) => m.kind), [
        MarkKind.text,
        MarkKind.tick,
        MarkKind.tick,
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a form is filled in, one field after the other', (
      tester,
    ) async {
      final c = await show(tester);
      await add(tester, c, [('Form.pdf', fields), ('Letter.pdf', letter)]);
      final id = c.read(converterProvider).items.first.id;
      await tap(tester, 'converter-tool-fill');
      // Only the one with fields.
      expect(key('converter-edit-$id'), findsOneWidget);
      expect(find.textContaining('not used here'), findsOneWidget);
      await tap(tester, 'converter-edit-$id');
      await tap(tester, 'fill-next');
      await tester.enterText(key('fill-answer'), 'Tori Sample');
      await tap(tester, 'fill-save-next');
      await tester.tap(find.text('Uganda'));
      await tester.pump();
      await tap(tester, 'fill-save-next');
      await tester.enterText(key('fill-answer'), 'Some notes');
      await tap(tester, 'fill-save-next');
      final form = pdf_form.readForm(PdfReader(fields));
      final tick = form.firstWhere((f) => f.kind == pdf_form.FieldKind.tick);
      await tap(tester, 'fill-${tick.id}-${tick.boxes.single.number}');
      expect(find.textContaining('4 of 4 filled in'), findsOneWidget);
      await tap(tester, 'editor-done');
      await tap(tester, 'converter-run');
      final answers = (tools.job! as pdf_form.FillJob).answers.single;
      expect(answers.values, containsAll(['Tori Sample', 'Some notes']));
      expect(answers[tick.id], tick.boxes.single.on);
      tools.finish(const []);
      await settle(tester);
    });

    testWidgets('black boxes are drawn, and taken off again', (tester) async {
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      final id = c.read(converterProvider).items.single.id;
      await tap(tester, 'converter-tool-cover');
      await tap(tester, 'converter-edit-$id');
      final from =
          tester.getTopLeft(key('cover-page-0')) + const Offset(80, 80);
      for (final down in [0.0, 60.0]) {
        await tester.dragFrom(from + Offset(0, down), const Offset(120, 30));
        await settle(tester);
      }
      expect(c.read(converterProvider).covers[id], hasLength(2));
      final box = c.read(converterProvider).covers[id]!.first;
      final size = tester.getSize(key('cover-page-0'));
      expect(box.width * size.width, closeTo(120, 1));
      await tap(tester, 'cover-undo');
      // Backwards works as well.
      await tester.dragFrom(
        from + const Offset(120, 200),
        const Offset(-100, -40),
      );
      await settle(tester);
      expect(c.read(converterProvider).covers[id], hasLength(2));
      await tap(tester, 'editor-done');
      await tap(tester, 'converter-run');
      expect((tools.job! as CoverJob).covers.single, hasLength(2));
      tools.finish(const []);
      await settle(tester);
    });

    testWidgets('text: shown, copied; a PDF is gone on with', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      final c = await show(tester);
      await add(tester, c, [('Letter.pdf', letter)]);
      await tap(tester, 'converter-tool-text');
      await tap(tester, 'converter-run');
      expect((tools.job! as TextJob).word, isFalse);
      tools.finish([
        ConvertedFile('Letter.txt', Uint8List(4), text: 'All the words'),
      ]);
      await settle(tester);
      var id = c.read(converterProvider).results.first.id;
      await tap(tester, 'converter-copy-$id');
      expect(copied, 'All the words');
      await tap(tester, 'converter-preview-$id');
      expect(key('converter-preview-text'), findsOneWidget);
      await tap(tester, 'converter-preview-close');
      await tap(tester, 'converter-tool-stamp');
      await tap(tester, 'converter-run');
      tools.finish([ConvertedFile('Letter (stamped).pdf', form, pages: 2)]);
      await settle(tester);
      id = c.read(converterProvider).results.first.id;
      await tester.runAsync(() => tester.tap(key('converter-go-on-$id')));
      await settle(tester);
      expect(
        c.read(converterProvider).items.single.name,
        'Letter (stamped).pdf',
      );
    });

    testWidgets('a Word file among the pages: one PDF, nothing split', (
      tester,
    ) async {
      final c = await show(tester);
      await add(tester, c, [('Note.docx', wordFile), ('Letter.pdf', letter)]);
      await tap(tester, 'converter-tool-pages');
      expect(c.read(converterProvider).slots, hasLength(6));
      expect(key('converter-split'), findsNothing);
      expect(find.text('1 whole file and 5 pages'), findsOneWidget);
      await tap(tester, 'converter-run');
      final job = tools.job! as BuildPdfJob;
      expect(job.parts.single.$2.first.page, isNull);
      tools.finish(const []);
      await settle(tester);
    });

    testWidgets('a small phone: every tool fits', (tester) async {
      final c = await show(tester, size: const Size(320, 640), text: 1.3);
      await add(tester, c, [('Form.pdf', fields), ('Photo.jpg', paper)]);
      for (final t in c.read(converterProvider).tools) {
        c.read(converterProvider.notifier).choose(t);
        await settle(tester);
        expect(tester.takeException(), isNull, reason: t.name);
      }
    });
  });

  group('adding results elsewhere', () {
    Future<(ProviderContainer, List<(String, Map<String, Object?>)>)> made(
      WidgetTester tester, {
      required bool drive,
      Uint8List? bytes,
      bool refuse = false,
    }) async {
      final calls = <(String, Map<String, Object?>)>[];
      final c = await show(
        tester,
        targets: (task: true, client: drive),
        overrides: [
          reportStartProvider.overrideWith(_Start.new),
          availableAppTabsProvider.overrideWithValue(AppTab.values),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              if (name == 'report_list') return <Object?>[];
              calls.add((name, p ?? const {}));
              if (refuse) throw Exception('no');
              return {
                'id': 1,
                'report_id': p?['p_report'],
                'name': p?['p_name'],
                'size': 1,
              };
            }),
          ),
          driveStatusProvider.overrideWith(
            (ref) async => DriveStatus(
              configured: drive,
              connected: drive,
              rootId: drive ? 'root' : null,
            ),
          ),
          driveProvider.overrideWithValue(
            DriveService((
              name,
              body, {
              Duration timeout = Duration.zero,
            }) async {
              final b = body.cast<String, Object?>();
              calls.add(('${b['action']}', b));
              return switch (b['action']) {
                'student' => {
                  'name': 'Tori Sample',
                  'folder': b['rec'] == 'rec2'
                      ? null
                      : {'id': 'f1', 'name': 'Tori Sample'},
                },
                _ => {
                  'file': {'id': 'x', 'name': '${b['name']}'},
                },
              };
            }),
          ),
        ],
      );
      await add(tester, c, [('Letter.pdf', letter)]);
      await tester.tap(key('converter-run'));
      await tester.pump();
      tools.finish([ConvertedFile('New.pdf', bytes ?? form, pages: 2)]);
      await settle(tester);
      final id = c.read(converterProvider).results.single.id;
      await tester.tap(key('converter-send-$id'));
      await settle(tester);
      return (c, calls);
    }

    testWidgets('to a task', (tester) async {
      final (_, calls) = await made(tester, drive: false);
      expect(find.text('Client’s Google Drive folder'), findsNothing);
      await tester.tap(find.text('Attach to a task'));
      await settle(tester);
      await tester.enterText(key('converter-send-search'), 'offer');
      await tester.pump();
      expect(key('converter-send-1'), findsNothing);
      await tester.tap(key('converter-send-2'));
      await settle(tester);
      expect(calls.single.$1, 'report_file_add');
      expect(calls.single.$2['p_report'], 2);
      expect(calls.single.$2['p_name'], 'New.pdf');
      expect(find.textContaining('New.pdf added to'), findsOneWidget);
    });

    testWidgets('to a task: too big is said and not sent', (tester) async {
      final big = Uint8List(11 * 1024 * 1024)..setAll(0, form);
      final (_, calls) = await made(tester, drive: false, bytes: big);
      await tester.tap(find.text('Attach to a task'));
      await settle(tester);
      await tester.tap(key('converter-send-1'));
      await settle(tester);
      expect(calls, isEmpty);
      expect(find.textContaining('New.pdf is over 10 MB'), findsOneWidget);
    });

    testWidgets('a refusal stays on screen', (tester) async {
      final (_, calls) = await made(tester, drive: false, refuse: true);
      await tester.tap(find.text('Attach to a task'));
      await settle(tester);
      await tester.tap(key('converter-send-1'));
      await settle(tester);
      expect(calls, hasLength(1));
      expect(key('converter-send-error'), findsOneWidget);
      expect(key('converter-send'), findsOneWidget);
    });

    testWidgets('to a client’s folder, or none there yet', (tester) async {
      final (c, calls) = await made(tester, drive: true);
      c
          .read(studentsCacheProvider.notifier)
          .put(
            StudentsData.fromJson({
              'columns': <Object?>[],
              'students': [
                {'id': 'rec1', 'n': 'Tori Sample'},
                {'id': 'rec2', 'n': 'Jem Sample'},
              ],
            }),
          );
      await tester.tap(find.text('Client’s Google Drive folder').last);
      await settle(tester);
      await tester.tap(key('converter-send-rec2'));
      await settle(tester);
      expect(find.textContaining('has no Drive folder yet'), findsOneWidget);
      await tester.tap(key('converter-send-rec1'));
      await settle(tester);
      expect(calls.last.$1, 'upload');
      expect(calls.last.$2['folder'], 'f1');
      expect(find.textContaining('New.pdf added to'), findsOneWidget);
    });
  });

  test('who is offered what', () {
    ProviderContainer box(List<AppTab> tabs, {bool drive = true}) {
      final c = ProviderContainer(
        overrides: [
          availableAppTabsProvider.overrideWithValue(tabs),
          reportStartProvider.overrideWith(_Start.new),
          driveStatusProvider.overrideWithValue(
            AsyncData(
              DriveStatus(configured: true, connected: drive, rootId: 'root'),
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    expect(box([AppTab.converter]).read(converterTargetsProvider), (
      task: false,
      client: false,
    ));
    expect(
      box([AppTab.dailyReports, AppTab.students])
          .read(converterTargetsProvider),
      (task: true, client: true),
    );
    expect(
      box([AppTab.students], drive: false).read(converterTargetsProvider),
      (task: false, client: false),
    );
  });

  group('pictures', () {
    for (final (mode, size, ratio, text, brightness) in [
      ('desktop', const Size(1440, 900), 1.0, 1.0, Brightness.light),
      ('desktop-dark', const Size(1440, 900), 1.0, 1.0, Brightness.dark),
      ('hires', const Size(3000, 2000), 2.0, 1.0, Brightness.light),
      ('tablet', const Size(720, 1152), 1.0, 1.15, Brightness.dark),
      ('phone', const Size(375, 812), 1.0, 1.0, Brightness.light),
      ('phone-dark', const Size(375, 812), 1.0, 1.0, Brightness.dark),
      ('phone-large', const Size(375, 812), 1.0, 1.5, Brightness.light),
    ]) {
      testWidgets('pictures: $mode', (tester) async {
        Future<void> shot(String name) async {
          await settle(tester);
          expect(tester.takeException(), isNull, reason: '$mode $name');
          if (!reviewCapture) return;
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('../tool/shots/review/$mode-$name.png'),
          );
        }

        final c = await show(
          tester,
          size: size,
          ratio: ratio,
          text: text,
          brightness: brightness,
          targets: (task: true, client: true),
        );
        final n = c.read(converterProvider.notifier);
        await shot('1-empty');
        await add(tester, c, [('Passport page.jpg', portrait)]);
        await shot('1b-picture');
        await tester.tap(key('converter-options'));
        await shot('1c-options');
        n.startAgain();
        await settle(tester);
        await add(tester, c, [
          ('Tori Sample transcript.pdf', letter),
          ('Passport page.jpg', portrait),
          ('Application form.pdf', form),
          ('Old notes.doc', oldDoc),
        ]);
        await shot('2-pages');
        final slots = c.read(converterProvider).slots;
        await seen(tester, key('converter-page-${slots.first.id}'));
        await tester.pump();
        await tester.tap(key('converter-page-${slots.first.id}'));
        await shot('3-selected');
        n
          ..clearProblems()
          ..choose(ConverterTool.shrink);
        await tester.pump();
        await tester.tap(key('converter-run'));
        await tester.pump();
        tools.say!(.4, 'Tori Sample transcript.pdf: Making pictures smaller');
        await shot('4-working');
        tools.finish([
          ConvertedFile(
            'Tori Sample transcript (small).pdf',
            letter,
            before: 4800000,
            pages: 5,
            notes: const [
              'The pictures in it were made smaller. Text is untouched.',
            ],
          ),
          ConvertedFile(
            'Application form (small).pdf',
            form,
            before: 9100000,
            pages: 2,
            warnings: const [
              'Its text is a picture now: it can’t be searched, selected or '
                  'filled in. Check that small print can still be read.',
            ],
          ),
        ]);
        await shot('5-made');
        n.choose(ConverterTool.picture);
        n.setOptions(
          c.read(converterProvider).options.copyWith(size: SizeWay.exact),
        );
        await tester.pump();
        await tester.tap(key('converter-run'));
        await tester.pump();
        tools.finish([
          ConvertedFile(
            'Passport page (new).jpg',
            portrait,
            before: 2400000,
            width: 413,
            height: 531,
            notes: const ['Place and camera details were taken out.'],
          ),
        ]);
        await settle(tester);
        await shot('6-passport');
        await seen(tester, key('converter-crops'));
        await shot('7-crop');
        final id = c.read(converterProvider).results.first.id;
        await seen(tester, key('converter-preview-$id'));
        await tester.pump();
        await tester.tap(key('converter-preview-$id'));
        await shot('8-preview');
        await tester.tap(key('converter-preview-close'));
        await settle(tester);
        for (final i in c.read(converterProvider).items) {
          n.remove(i.id);
        }
        await add(tester, c, [
          ('Statement of purpose.docx', wordFile),
          ('Recommendation letter.docx', wordFile),
          ('Tori Sample transcript.pdf', letter),
        ]);
        n.choose(ConverterTool.word);
        await shot('9-word');
        for (final i in [...c.read(converterProvider).items]) {
          n.remove(i.id);
        }
        for (final r in [...c.read(converterProvider).results]) {
          n.removeResult(r.id);
        }
        await add(tester, c, [
          ('Application form.pdf', fields),
          ('IMG_2041.jpg', paper),
          ('IMG_2042.jpg', paper),
          ('Bank statement.pdf', locked),
        ]);
        final papers = c.read(converterProvider).items.first;
        n.choose(ConverterTool.scan);
        n.setOptions(
          c
              .read(converterProvider)
              .options
              .copyWith(name: 'Transcript – Tori Sample'),
        );
        await shot('10-scan');
        await seen(tester, key('converter-scans'));
        await shot('11-scan-options');
        final photo1 = c.read(converterProvider).items[1].id;
        await tester.tap(key('converter-corners-$photo1'));
        await settle(tester);
        final hold = await tester.startGesture(
          tester.getCenter(key('corner-0')),
        );
        await hold.moveBy(const Offset(6, 6));
        await shot('12-corners');
        await hold.up();
        await tester.pump();
        await tester.tap(key('corners-done'));
        await settle(tester);
        n.choose(ConverterTool.stamp);
        n.setOptions(
          c
              .read(converterProvider)
              .options
              .copyWith(
                numbers: true,
                under: 'Studies and Awards Limited, 3 May 2027',
              ),
        );
        await settle(tester);
        await seen(tester, key('converter-numbers'));
        await shot('13-stamp');
        n.choose(ConverterTool.password);
        await settle(tester);
        await seen(tester, key('converter-password'));
        await shot('14-password');
        final pen = Uint8List(240 * 80 * 4);
        for (var x = 6; x < 234; x++) {
          final y = 40 + 26 * math.sin(x / 11) * math.cos(x / 40);
          for (var k = -2; k <= 2; k++) {
            pen.setAll(4 * ((y + k).round().clamp(0, 79) * 240 + x), const [
              26,
              26,
              90,
              255,
            ]);
          }
        }
        n
          ..addSignature(
            Signature(encodePng(Pixels(240, 80, pen), alpha: true), 240, 80),
          )
          ..setMarks(papers.id, [
            Mark(
              1,
              MarkKind.signature,
              0,
              .3,
              .4,
              .28,
              .07,
              picture: c.read(converterProvider).signatures.first.png,
            ),
            const Mark(
              2,
              MarkKind.text,
              0,
              .1,
              .5,
              .3,
              .016,
              text: 'Signed in Nairobi',
            ),
            const Mark(3, MarkKind.tick, 0, .1, .55, .025, .018),
          ])
          ..choose(ConverterTool.sign);
        await settle(tester);
        await seen(tester, key('converter-edit-${papers.id}'));
        await shot('15-sign');
        await tester.tap(key('converter-edit-${papers.id}'));
        await settle(tester);
        await tester.tap(key('sign-mark-1'));
        await shot('16-sign-page');
        await tester.tap(key('editor-done'));
        await settle(tester);
        n.choose(ConverterTool.fill);
        await settle(tester);
        await seen(tester, key('converter-edit-${papers.id}'));
        await tester.tap(key('converter-edit-${papers.id}'));
        await settle(tester);
        await tester.tap(key('fill-next'));
        await settle(tester);
        await tester.enterText(key('fill-answer'), 'Tori Sample');
        await shot('17-fill-answer');
        await tester.tap(key('fill-save'));
        await shot('18-fill-page');
        await tester.tap(key('editor-done'));
        await settle(tester);
        n.setCovers(papers.id, const [Cover(1, 0, .3, .1, .4, .03)]);
        n.choose(ConverterTool.cover);
        await settle(tester);
        await seen(tester, key('converter-edit-${papers.id}'));
        await tester.tap(key('converter-edit-${papers.id}'));
        await shot('19-cover-page');
        await tester.tap(key('editor-done'));
        await settle(tester);
      });
    }
  });
}

/// How a file of Word 97 to 2003 starts.
final oldDoc = Uint8List.fromList([
  ...[0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1],
  ...List.filled(600, 0),
]);

class _Start extends ReportStartNotifier {
  @override
  ReportsStart? build() => sampleReportsStart();
}

/// Scrolls the page until [what] is there to press.
Future<void> seen(WidgetTester tester, Finder what) async {
  final page = find
      .descendant(
        of: find.byKey(const ValueKey('converter-scroll')),
        matching: find.byType(Scrollable),
      )
      .first;
  final place = tester.state<ScrollableState>(page).position..jumpTo(0);
  await tester.pump();
  while (what.evaluate().isEmpty && place.pixels < place.maxScrollExtent) {
    place.jumpTo(math.min(place.maxScrollExtent, place.pixels + 200));
    await tester.pump();
  }
  await tester.ensureVisible(what);
  await tester.pump();
}

/// Lets pictures be decoded for real, then the screen catch up.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 12)),
    );
    await tester.pump(const Duration(milliseconds: 120));
  }
}
