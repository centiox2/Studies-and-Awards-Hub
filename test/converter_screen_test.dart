// The File converter page: adding files, choosing, converting, the results
// and where they can go. Everything here is made up.
import 'dart:math' as math;
import 'dart:async';
import 'dart:typed_data';

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/converter/converter_screen.dart';
import 'package:client_tracker/screens/converter/converter_send.dart';
import 'package:client_tracker/services/converter/convert_runner.dart';
import 'package:client_tracker/services/converter/converter_jobs.dart';
import 'package:client_tracker/services/converter/converter_problem.dart';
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
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_fixtures.dart';
import 'converter_engine_test.dart' show textPdf;
import 'converter_fakes.dart';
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

  @override
  Future<ConverterItem> look(int id, String name, Uint8List bytes) async {
    final kind = kindOfFile(bytes, name);
    if (kind == FileKind.pdf) {
      final pdf = PdfReader(bytes);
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
final wordFile = docx(p('Dear Sir or Madam,'));

void main() {
  setUpAll(() async {
    await loadReviewFonts();
    letter = await textPdf(5, word: 'Letter');
    form = await textPdf(2, word: 'Form');
    portrait = encodeJpeg(photo(600, 800));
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
      expect(
        find.text('1 file  ${sizeInWords(letter.length)}'),
        findsOneWidget,
      );
      expect(find.textContaining('Notes.txt: this kind'), findsOneWidget);
      expect(key('converter-tool-picture'), findsNothing);
      expect(key('converter-tool-toPictures'), findsOneWidget);
      expect(find.text('5 pages'), findsOneWidget);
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
      await tester.tap(key('converter-tool-word'));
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
      await tester.tap(key('converter-tool-shrink'));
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
      await tester.tap(key('converter-tool-shrink'));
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
        if (tool.evaluate().isEmpty) continue;
        await seen(tester, tool);
        await tester.tap(tool);
        await settle(tester);
        expect(tester.takeException(), isNull, reason: t);
      }
    });

    testWidgets('passport photo: dragged into place', (tester) async {
      final c = await show(tester);
      await add(tester, c, [('Photo.jpg', portrait)]);
      await tester.tap(key('converter-tool-picture'));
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
