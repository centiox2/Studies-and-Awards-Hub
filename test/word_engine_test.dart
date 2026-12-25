// The converter's own Word engine: made-up documents laid out page by page,
// where lines and pages end, what is warned about, and bad files refused.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:client_tracker/services/converter/convert_runner.dart';
import 'package:client_tracker/services/converter/converter_jobs.dart';
import 'package:client_tracker/services/converter/converter_problem.dart';
import 'package:client_tracker/services/converter/jpeg.dart';
import 'package:client_tracker/services/converter/pdf_objects.dart';
import 'package:client_tracker/services/converter/pdf_reader.dart';
import 'package:client_tracker/services/converter/pictures.dart';
import 'package:client_tracker/services/converter/word/word_fonts.dart';
import 'package:client_tracker/services/converter/word/word_job.dart';
import 'package:client_tracker/services/converter/word/word_model.dart';
import 'package:client_tracker/services/converter/word/word_ops.dart';
import 'package:client_tracker/services/converter/word/word_reader.dart';
import 'package:client_tracker/services/converter/word/word_text.dart';
import 'package:flutter_test/flutter_test.dart';

import 'converter_fakes.dart';
import 'word_samples.dart';

Future<LaidWord> lay(Uint8List docx) => layWord(TestHost(), docx);

Future<ConvertedFile> make(
  Uint8List docx, [
  String name = 'Letter.docx',
]) async =>
    (await WordJob([SourceFile(name, docx, FileKind.word)]).run(TestHost()))
        .single;

/// The lines of a page as they read: words on the same height, left to right.
List<({double x, double y, double right, String text})> lines(WordPage page) {
  final rows = <double, List<TextOp>>{};
  for (final o in page.all.whereType<TextOp>()) {
    final y = rows.keys.where((k) => (k - o.y).abs() < 1.5).firstOrNull ?? o.y;
    rows.putIfAbsent(y, () => []).add(o);
  }
  return [
    for (final y in rows.keys.toList()..sort())
      () {
        final ops = rows[y]!..sort((a, b) => a.x.compareTo(b.x));
        final b = StringBuffer();
        double? end;
        for (final o in ops) {
          if (end != null && o.x > end + o.size * .15) b.write(' ');
          b.write(o.text);
          end = o.x + o.width;
        }
        return (
          x: ops.first.x,
          y: y,
          right: end!,
          text: '$b'.replaceAll(RegExp(r'\s+'), ' ').trim(),
        );
      }(),
  ];
}

String textOf(WordPage page) => lines(page).map((l) => l.text).join('\n');

/// What went wrong with [docx], in the words people see.
Future<String> refusal(Uint8List docx) async {
  try {
    await make(docx);
  } on ConverterProblem catch (e) {
    return e.message;
  }
  fail('It was converted');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('samples', () async {
    final folder = Platform.environment['WORD_LOOK'];
    if (folder == null) return;
    Directory(folder).createSync(recursive: true);
    for (final MapEntry(key: name, value: sample) in wordSamples.entries) {
      final docx = sample();
      File('$folder/$name.docx').writeAsBytesSync(docx);
      final made = await make(docx, '$name.docx');
      File('$folder/$name.pdf').writeAsBytesSync(made.bytes);
    }
  });

  group('real documents', () {
    test('a statement of purpose: pages, lines and page numbers', () async {
      final laid = await lay(statementOfPurpose());
      expect(laid.pages, hasLength(2));
      expect(laid.doc.warnings, isEmpty);
      final one = lines(laid.pages[0]), two = lines(laid.pages[1]);
      expect(one.first.text, 'Statement of Purpose');
      // Centred between the margins.
      expect((one.first.x + one.first.right) / 2, closeTo(297.65, .6));
      expect(
        one[2].text,
        'The river that runs behind my grandmother’s house in Eastvale used '
        'to flood every second spring. As',
      );
      // Justified: from margin to margin.
      expect(one[2].x, closeTo(72, .1));
      expect(one[2].right, closeTo(523.3, .3));
      // Calibri 11 at 1.08 lines is 14.5 points.
      expect(one[3].y - one[2].y, closeTo(14.5, .1));
      expect(one.last.text, 'Page 1 of 2');
      expect(two.first.text, startsWith('Thank you for considering'));
      expect(two.last.text, 'Page 2 of 2');
    });

    test('a letter: letterhead, first lines, a signature, a link', () async {
      final laid = await lay(recommendationLetter());
      expect(laid.pages, hasLength(1));
      final all = lines(laid.pages.single);
      expect(all.first.text, startsWith('EASTVALE TECHNICAL COLLEGE'));
      final date = all.firstWhere((l) => l.text == '14 February 2026');
      expect(date.right, closeTo(523.3, .3));
      final first = all.firstWhere((l) => l.text.startsWith('It is a pleas'));
      expect(first.x, closeTo(108, .1));
      // Times New Roman 12, single: 13.8 points a line.
      final next = all[all.indexOf(first) + 1];
      expect(next.y - first.y, closeTo(13.8, .1));
      expect(laid.pages.single.all.whereType<PictureOp>(), hasLength(1));
      expect(
        laid.pages.single.all.whereType<LinkOp>().map((l) => l.to),
        contains('mailto:ellis@example.org'),
      );
    });

    test('a CV: columns, right-hand dates, bullets, a styled table', () async {
      final laid = await lay(curriculumVitae());
      final page = laid.pages.single;
      final all = lines(page);
      final job = all.firstWhere((l) => l.text.startsWith('Junior engineer'));
      expect(job.text, 'Junior engineer Sept 2024 – present');
      expect(job.right, closeTo(63.8 + 467.7, .5));
      expect(
        all.map((l) => l.text),
        contains('• Designed drainage for eleven schools and four clinics.'),
      );
      final photo = page.all.whereType<PictureOp>().single;
      expect(photo.x + photo.width, closeTo(531.5 - 5.4, 1));
      // The heading row's colour, and one band.
      final fills = page.all.whereType<FillOp>().map((f) => f.color).toSet();
      expect(fills, containsAll([0x4472c4, 0xd9e2f3]));
    });

    test('a form: merged cells, fixed heights, boxes and rules', () async {
      final laid = await lay(applicationForm());
      final page = laid.pages.single;
      final all = lines(page);
      double y(String t) => all.firstWhere((l) => l.text.contains(t)).y;
      // In the middle of its three rows.
      expect(y('Address'), closeTo(y('EASTVALE'), 1.6));
      expect(page.all.whereType<SignOp>().map((s) => s.sign), ['☐', '☒', '☑']);
      final sum = all.firstWhere((l) => l.text.contains('10,550.50'));
      expect(sum.right, closeTo(523 - 5.4, 1));
      // The last row is exactly 5 cm high.
      final cross = page.all.whereType<LineOp>().where((l) => l.dy.abs() < .1);
      final ys = {for (final l in cross) l.y.round()}.toList()..sort();
      final foot = ys.lastWhere((v) => v < y('I agree'));
      expect(foot - ys[ys.indexOf(foot) - 1], closeTo(141.75, 1.5));
    });

    test('a long report: contents, footnotes, a table over pages', () async {
      final laid = await lay(longReport());
      expect(laid.pages, hasLength(8));
      expect(laid.doc.warnings, isEmpty);
      expect(textOf(laid.pages[0]), isNot(contains('Devon & Jem\n')));
      expect(textOf(laid.pages[1]), contains('3 Measurements'));
      final three = lines(laid.pages[2]);
      expect(three[1].text, '1 Introduction');
      // The note stands at the foot of the page that mentions it.
      final note = three.firstWhere((l) => l.text.contains('Rain gauge 14'));
      expect(note.y, greaterThan(740));
      expect(
        lines(laid.pages[3]).any((l) => l.text.contains('Land prices')),
        isTrue,
      );
      // Its heading again on each page, and every row once.
      final rows = <String>[];
      for (final p in laid.pages.sublist(3, 6)) {
        expect(textOf(p), contains('Section Depth (m) Flow'));
        rows.addAll(
          RegExp(
            r'^XS-\d\d',
            multiLine: true,
          ).allMatches(textOf(p)).map((m) => m[0]!),
        );
      }
      expect(rows, [
        for (var i = 1; i <= 60; i++) 'XS-${'$i'.padLeft(2, '0')}',
      ]);
      expect(laid.pages[6].width, greaterThan(laid.pages[6].height));
      // Two columns that end about level.
      final last = laid.pages[7];
      final half = last.width / 2;
      final low = [
        for (final left in [true, false])
          last.all
              .whereType<TextOp>()
              .where((o) => o.x < half == left && o.y < 420 && o.y > 180)
              .map((o) => o.y)
              .reduce(math.max),
      ];
      expect((low[0] - low[1]).abs(), lessThan(16));
      expect(lines(last).last.text, '8 / 8');
    });

    test('hard parts are shown some way, and it says so', () async {
      final laid = await lay(hardParts());
      final all = laid.pages.map(textOf).join('\n');
      expect(laid.doc.warnings, {
        WordWarning.changes,
        WordWarning.maths,
        WordWarning.charts,
      });
      expect(all, contains('This sentence was well written.'));
      expect(all, isNot(contains('badly')));
      expect(all, contains('(a+b)/2'));
      expect(all, contains('Rain by month'));
      expect(all, contains('Jan 41, Feb 56'));
      expect(laid.drawnWords, isTrue);
      // The text goes round the picture.
      final page = laid.pages.first;
      final photo = page.all.whereType<PictureOp>().first;
      for (final o in page.all.whereType<TextOp>()) {
        final beside = o.y > photo.y + 12 && o.y < photo.y + photo.height;
        if (beside) expect(o.x + o.width, lessThanOrEqualTo(photo.x + .5));
      }
      final made = await make(hardParts());
      expect(made.warnings, contains(contains('are pictures in the PDF')));
    });
  });

  group('light on memory', () {
    test('about a hundred pages with photos', () async {
      String mb(int bytes) => '${(bytes / 1048576).round()} MB';
      final folder = Directory.systemTemp.createTempSync('word');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/Thick report.docx')
        ..writeAsBytesSync(thickReport());
      final size = file.lengthSync();
      await Future<void>.delayed(const Duration(seconds: 1));
      final before = ProcessInfo.currentRss;
      var top = before;
      final timer = Timer.periodic(const Duration(milliseconds: 10), (_) {
        top = math.max(top, ProcessInfo.currentRss);
      });
      final watch = Stopwatch()..start();
      // As the app runs it: in an isolate that ends with the job.
      final made = await startConvert(
        WordJob([
          SourceFile(
            'Thick report.docx',
            Uint8List(0),
            FileKind.word,
            path: file.path,
          ),
        ]),
        TestHost(),
      ).result;
      final took = watch.elapsed;
      timer.cancel();
      expect(made.single.pages, 101);
      await Future<void>.delayed(const Duration(seconds: 2));
      // Read in the job's own log.
      // ignore: avoid_print
      print(
        'WORD MEMORY: file ${mb(size)}, before ${mb(before)}, peak ${mb(top)}, '
        'after ${mb(ProcessInfo.currentRss)}, PDF '
        '${mb(made.single.bytes.length)}, ${took.inMilliseconds} ms',
      );
      expect(top - before, lessThan(500 * 1024 * 1024));
      expect(took, lessThan(const Duration(seconds: 60)));
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('only the fonts a document uses are loaded', () async {
      final host = _FontCounter();
      await layWord(host, recommendationLetter());
      // On Windows its own fonts are used.
      if (Platform.isWindows) return;
      expect(host.asked.toSet(), {
        'LiberationSerif-Regular',
        'LiberationSerif-Bold',
        'LiberationSerif-Italic',
      });
      expect(host.asked, hasLength(3));
    });

    test('far too much text is refused before it fills the memory', () async {
      final long = 'x' * (21 * 1024 * 1024);
      expect(await refusal(docx(p(long))), contains('too long'));
    });
  });

  group('the PDF', () {
    test('has the text to search, small fonts and a title', () async {
      final made = await make(statementOfPurpose(), 'Tori SOP.docx');
      expect(made.name, 'Tori SOP.pdf');
      expect(made.pages, 2);
      expect(made.bytes.length, lessThan(120000));
      final pdf = PdfReader(made.bytes);
      expect(pdf.pages, hasLength(2));
      expect(pdf.pages.first.width, closeTo(595.3, .1));
      final res = pdf.resolve(pdf.pages.first.dict['Resources'])! as PdfDictMap;
      final all = pdf.resolve(res['Font'])! as PdfDictMap;
      expect(all, hasLength(2));
      for (final f in all.values) {
        final font = pdf.resolve(f)! as PdfDictMap;
        final map = pdf.resolve(font['ToUnicode'])! as PdfStreamObject;
        expect(latin1.decode(pdf.unpack(map)!), contains('beginbfchar'));
      }
    });
  });

  group('small rules', () {
    test('styles are inherited and direct choices win', () async {
      final page = (await lay(
        docx(
          p('Big', '<w:pStyle w:val="Heading1"/>') +
              p(
                r('Small', '<w:sz w:val="12"/>'),
                '<w:pStyle w:val="Heading1"/>',
              ),
        ),
      )).pages.single;
      final ops = page.all.whereType<TextOp>().toList();
      expect(ops[0].size, 16);
      expect(ops[0].color, 0x2f5496);
      expect(ops[1].size, 6);
      expect(ops[1].color, 0x2f5496);
    });

    test('numbered lists count, restart and nest', () async {
      final page = (await lay(
        docx(
          [
            bullet('one', list: 2),
            bullet('in one', list: 2, level: 1),
            bullet('in one too', list: 2, level: 1),
            bullet('two', list: 2),
            bullet('in two', list: 2, level: 1),
            bullet('part', list: 3),
            bullet('of part', list: 3, level: 1),
          ].join(),
        ),
      )).pages.single;
      expect(lines(page).map((l) => l.text), [
        '1. one',
        'a. in one',
        'b. in one too',
        '2. two',
        'a. in two',
        '1 part',
        '1.1 of part',
      ]);
    });

    test(
      'a drawing written two ways for old and new Word shows once',
      () async {
        final page = (await lay(
          docx(
            p(
              '<w:r><mc:AlternateContent><mc:Choice Requires="wps">'
              '${textBox(150, 60, p('Only once'))}</mc:Choice><mc:Fallback>'
              '<w:pict><v:shape style="width:150pt;height:60pt"><v:textbox>'
              '<w:txbxContent>${p('Only once')}</w:txbxContent></v:textbox>'
              '</v:shape></w:pict></mc:Fallback></mc:AlternateContent></w:r>',
            ),
          ),
        )).pages.single;
        expect('Only once'.allMatches(textOf(page)), hasLength(1));
      },
    );

    test('a drawing only old Word knows shows its words too', () async {
      final page = (await lay(
        docx(
          p(
            '<w:r><w:pict><v:shape style="width:150pt;height:60pt">'
            '<v:textbox><w:txbxContent>${p('From old Word')}'
            '</w:txbxContent></v:textbox></v:shape></w:pict></w:r>',
          ),
        ),
      )).pages.single;
      expect(textOf(page), contains('From old Word'));
    });

    test('page breaks, and headings stay with what follows', () async {
      final body = [
        for (var i = 0; i < 30; i++) p('Line $i'),
        heading(1, 'Alone?'),
        p('Not alone.'),
        p('<w:r><w:br w:type="page"/></w:r>'),
        p('New page.'),
      ];
      final pages = (await lay(docx(body.join()))).pages;
      final all = [for (final p in pages) textOf(p)];
      expect(all.last, 'New page.');
      final at = all.indexWhere((t) => t.contains('Alone?'));
      expect(all[at], contains('Not alone.'));
    });

    test('no line of a paragraph is left alone on a page', () async {
      const long =
          'This paragraph is long enough to take three lines at this width, '
          'so that it can be cut between its lines when a page ends in the '
          'middle of it, which is what is looked at here: never one line by '
          'itself, at the top of a page or at its end.';
      for (var before = 24; before < 32; before++) {
        final pages = (await lay(
          docx([for (var i = 0; i < before; i++) p('x'), p(long)].join()),
        )).pages;
        final counts = [
          for (final p in pages) lines(p).where((l) => l.text != 'x').length,
        ];
        expect(counts, isNot(contains(1)), reason: '$before: $counts');
        expect(counts.reduce((a, b) => a + b), 3);
      }
    });

    test('a table row taller than a page goes on over the next', () async {
      final tall = [for (var i = 0; i < 70; i++) p('Row line $i')];
      final pages = (await lay(
        docx(
          table(
            [4500, 4500],
            [
              row([c(tall, 4500), c('Beside', 4500)]),
            ],
          ),
        ),
      )).pages;
      expect(pages.length, greaterThan(1));
      final all = pages.map(textOf).join('\n');
      for (var i = 0; i < 70; i++) {
        expect(RegExp('Row line $i(?!\\d)').allMatches(all), hasLength(1));
      }
    });

    test('links outside only go where links may go', () async {
      final made = await make(
        docx(
          p(
            '<w:hyperlink r:id="a">${r('good')}</w:hyperlink>'
            '<w:hyperlink r:id="b">${r('bad')}</w:hyperlink>',
          ),
          links: {
            'a': ('hyperlink', 'https://example.org/a b'),
            'b': ('hyperlink', 'http-not:run'),
          },
        ),
      );
      final pdf = PdfReader(made.bytes);
      final links = pdf.resolve(pdf.pages.single.dict['Annots'])! as List;
      expect(links, hasLength(1));
    });
  });

  group('found in a review', () {
    double y(WordPage page, String text) =>
        lines(page).firstWhere((l) => l.text.contains(text)).y;

    test('a picture or Tab too wide beside a number still ends', () async {
      final laid = await lay(
        docx(
          p(
                picture('pic', 440, 40),
                '<w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl '
                'w:val="0"/><w:numId w:val="2"/></w:numPr>',
              ) +
              table(
                [500, 8000],
                [
                  row([
                    c([
                      p(
                        [tab, r('x')],
                        '<w:numPr><w:ilvl w:val="0"/><w:numId w:val="2"/></w:numPr>',
                      ),
                    ], 500),
                    c('Beside', 8000),
                  ]),
                ],
              ) +
              p('After'),
          links: {'pic': ('image', 'media/a.png')},
          parts: {'media/a.png': encodePng(photo(44, 4))},
        ),
      );
      expect(laid.pages, hasLength(1));
      final page = laid.pages.single;
      expect(page.all.whereType<PictureOp>(), hasLength(1));
      expect(textOf(page), stringContainsInOrder(['1.', '2.', 'After']));
    });

    test('notes stay under the text of a section further down', () async {
      final notes = footnotes({1: 'The first note.', 2: 'The second note.'});
      for (final (columns, down) in [(1, 0), (1, 160), (1, 320), (2, 160)]) {
        final pages = (await lay(
          docx(
            p([
                  r('Above'),
                  noteMark(1),
                ], '<w:spacing w:before="$down"/><w:sectPr>$a4</w:sectPr>') +
                [for (var i = 0; i < 90; i++) p('Below $i')].join() +
                p([r('Last'), noteMark(2)]),
            section:
                '<w:type w:val="continuous"/>$a4<w:cols w:num="$columns" '
                'w:space="720"/>',
            links: notes.links,
            parts: notes.parts,
          ),
        )).pages;
        final first = y(pages.first, 'The first note');
        expect(first, greaterThan(740));
        final text = pages.first.all
            .whereType<TextOp>()
            .where((o) => o.text.startsWith('Below'))
            .map((o) => o.y)
            .reduce(math.max);
        expect(
          text,
          inInclusiveRange(600, first - 8),
          reason: '$columns $down',
        );
        final all = pages.map(textOf).join('\n');
        for (final t in ['first', 'second']) {
          expect('The $t note'.allMatches(all), hasLength(1));
        }
        expect(y(pages.last, 'The second note'), greaterThan(740));
      }
    });

    test('an old form’s list shows what was chosen', () async {
      String list(String chosen) =>
          '<w:r><w:fldChar w:fldCharType="begin"><w:ffData><w:ddList>$chosen'
          '<w:listEntry w:val="Spring"/><w:listEntry w:val="Autumn"/>'
          '</w:ddList></w:ffData></w:fldChar></w:r><w:r><w:instrText> '
          'FORMDROPDOWN </w:instrText></w:r><w:r><w:fldChar '
          'w:fldCharType="separate"/></w:r><w:r><w:fldChar '
          'w:fldCharType="end"/></w:r>';
      final page = (await lay(
        docx(
          p([r('A: '), list('<w:result w:val="1"/><w:default w:val="0"/>')]) +
              p([r('B: '), list('<w:default w:val="1"/>')]) +
              p([r('C: '), list('')]) +
              p([r('D: '), list('<w:result w:val="9"/>'), r('none')]),
        ),
      )).pages.single;
      expect(textOf(page), 'A: Autumn\nB: Autumn\nC: Spring\nD: none');
    });

    test('a paragraph whose end is deleted runs on, with no number', () async {
      const number =
          '<w:numPr><w:ilvl w:val="0"/><w:numId w:val="2"/></w:numPr>';
      const gone = '$number<w:rPr><w:del w:id="1" w:author="Jem"/></w:rPr>';
      final laid = await lay(
        docx(
          [
            p('One', number),
            p(
              '<w:del w:id="2" w:author="Jem"><w:r><w:delText>Away'
              '</w:delText></w:r></w:del>',
              gone,
            ),
            p('Two, ', gone),
            '<w:ins w:id="3" w:author="Jem">${p('still two', number)}</w:ins>',
            p('Three', number),
            p('At the end', gone),
          ].join(),
        ),
      );
      expect(
        textOf(laid.pages.single),
        '1. One\n2. Two, still two\n3. Three\nAt the end',
      );
      expect(laid.doc.warnings, {WordWarning.changes});
    });

    test('a word squeezed in keeps its last letter', () async {
      const text =
          'I am particularly interested in how low-cost sensors might improve '
          'flood warnings where there is no gauge at all, and in what a town '
          'can do with them.';
      // Many widths, so that some lines are squeezed.
      for (var right = 0; right < 1500; right += 150) {
        final page = (await lay(
          docx(p(text, '<w:ind w:right="$right"/><w:jc w:val="both"/>')),
        )).pages.single;
        expect(
          lines(page).map((l) => l.text).join(' ').replaceAll('- ', '-'),
          text,
          reason: '$right',
        );
      }
      // Its width added up another way may differ by a hair.
      final fonts = WordFonts();
      final style = RunStyle(const {'font': 'Liberation Sans', 'size': 11.0});
      while (true) {
        try {
          final word = Shaper(fonts).words('flood', style).single;
          expect(Shaper(fonts).cut(word, word.width - 1e-9), isNull);
          expect(Shaper(fonts).cut(word, word.width - 1), isNotNull);
          break;
        } on FontWanted catch (e) {
          fonts.loaded[e.name] = await TestHost().font(e.name);
        }
      }
    });

    test('an old group shows all its parts, in place', () async {
      String box(String at, String text) =>
          '<v:shape style="position:absolute;$at"><v:textbox><w:txbxContent>'
          '${p(text)}</w:txbxContent></v:textbox></v:shape>';
      final laid = await lay(
        docx(
          p(
            '<w:r><w:pict><v:group style="width:300pt;height:200pt" '
            'coordorigin="1000,2000" coordsize="6000,4000">'
            '${box('left:1000;top:2000;width:2400;height:1000', 'Left box')}'
            '<v:group style="left:4000;top:4000;width:3000;height:2000" '
            'coordsize="100,100">'
            '${box('left:0;top:0;width:100;height:50', 'Inner box')}</v:group>'
            '<v:line from="1000,6000" to="4000,4000"/></v:group></w:pict></w:r>',
          ),
        ),
      );
      final page = laid.pages.single;
      final all = page.all.whereType<TextOp>().toList();
      final a = all.firstWhere((o) => o.text.startsWith('Left'));
      final b = all.firstWhere((o) => o.text.startsWith('Inner'));
      // 3,000 and 2,000 units of 1/20 point apart.
      expect(b.x - a.x, closeTo(150, .1));
      expect(b.y - a.y, closeTo(100, .1));
      expect(laid.doc.warnings, {WordWarning.shapes});
    });

    test('a tall row low on a page after a new section moves on', () async {
      final tall = [for (var i = 0; i < 20; i++) p('Row line $i')];
      final pages = (await lay(
        docx(
          [
                for (var i = 0; i < 24; i++) p('Above $i'),
                p('End of it', '<w:sectPr>$a4</w:sectPr>'),
              ].join() +
              table(
                [9000],
                [
                  row([c(tall, 9000)], more: '<w:cantSplit/>'),
                ],
              ),
          section: '<w:type w:val="continuous"/>$a4',
        ),
      )).pages;
      expect(pages, hasLength(2));
      expect(textOf(pages[0]), isNot(contains('Row line')));
      expect(y(pages[1], 'Row line 0'), lessThan(100));
      expect(y(pages[1], 'Row line 19'), lessThan(842 - 72));
    });

    test('text round a picture as tall as the page goes to the next', () async {
      final pages = (await lay(
        docx(
          p([floatingPicture('pic', 451, 760, x: 0, y: 0), r('The words')]),
          links: {'pic': ('image', 'media/a.png')},
          parts: {'media/a.png': encodePng(photo(45, 76))},
        ),
      )).pages;
      expect(pages, hasLength(2));
      for (final page in pages) {
        for (final o in page.all.whereType<TextOp>()) {
          expect(o.y, lessThan(842 - 72));
        }
      }
      expect(textOf(pages[1]), 'The words');
      expect(pages[0].all.whereType<PictureOp>(), hasLength(1));
    });

    test('notes in a table with text round it are shown', () async {
      final notes = footnotes({1: 'From the table.'});
      final page = (await lay(
        docx(
          table(
                [3000],
                [
                  row([
                    c([
                      p([r('Cell'), noteMark(1)]),
                    ], 3000),
                  ]),
                ],
                more:
                    '<w:tblpPr w:leftFromText="180" w:rightFromText="180" '
                    'w:vertAnchor="text" w:horzAnchor="margin" w:tblpX="1" '
                    'w:tblpY="1"/>',
              ) +
              p('Beside it'),
          links: notes.links,
          parts: notes.parts,
        ),
      )).pages.single;
      expect(y(page, 'From the table.'), greaterThan(740));
    });

    test('lines read from the right keep their Tabs’ order', () async {
      final page = (await lay(
        docx(
          p(
            [r('one'), tab, r('שלום עולם'), tab, r('three')],
            '<w:bidi/><w:tabs><w:tab w:val="left" w:pos="2000"/>'
            '<w:tab w:val="left" w:pos="5000"/></w:tabs>',
          ),
        ),
      )).pages.single;
      final all = page.all.toList();
      final one = all.whereType<TextOp>().firstWhere((o) => o.text == 'one');
      final three = all.whereType<TextOp>().firstWhere(
        (o) => o.text == 'three',
      );
      final words = all.whereType<WordPictureOp>().toList();
      double at(String t) => words.firstWhere((o) => o.text == t).x;
      expect(one.x, greaterThan(at('שלום')));
      expect(at('שלום'), greaterThan(at('עולם')));
      expect(at('עולם'), greaterThan(three.x + three.width - .1));
      // The first starts at the right margin.
      expect(one.x + one.width, closeTo(523.3, .5));
    });

    test('a list’s Hindi label with a space is drawn', () async {
      const number =
          '<w:numPr><w:ilvl w:val="0"/><w:numId w:val="9"/></w:numPr>';
      const label = 'भाग - %1';
      final laid = await lay(
        docx(
          p('Text', number),
          parts: {
            'numbering.xml':
                '<w:numbering xmlns:w="http://schemas.openxmlformats.org/'
                'wordprocessingml/2006/main"><w:abstractNum '
                'w:abstractNumId="0"><w:lvl w:ilvl="0"><w:start w:val="1"/>'
                '<w:numFmt w:val="decimal"/><w:lvlText w:val="$label"/>'
                '</w:lvl></w:abstractNum><w:num w:numId="9"><w:abstractNumId '
                'w:val="0"/></w:num></w:numbering>',
          },
        ),
      );
      final op = laid.pages.single.all.whereType<WordPictureOp>().single;
      expect(op.text, 'भाग - 1');
      // Not the dot that stands in for it.
      expect(op.picture.down, greaterThan(1));
      expect(op.picture.width, greaterThan(1));
    });

    test('drawn words are kept small, in their colour', () {
      final d = Uint8List(200 * 100 * 4);
      for (var i = 0; i < d.length; i += 4) {
        d
          ..[i] = 0x1f
          ..[i + 1] = 0x38
          ..[i + 2] = 0x64
          ..[i + 3] = i % 800 < 400 ? 255 : 0;
      }
      WordPicture kept() => WordPicture(
        Pixels(200, 100, d),
        0x1f3864,
        width: 2,
        ascent: .9,
        descent: .3,
      );
      final one = kept();
      expect(one.colors, isNull);
      expect(one.ink, 0x1f3864);
      expect(one.alpha.length, lessThan(2000));
      expect((one.across, one.down), (200, 100));
      // An emoji has colours of its own.
      d[0] = 0xff;
      expect(kept().colors, isNotNull);
    });

    test('a letter no font has doesn’t keep the fonts looked in', () async {
      final fonts = WordFonts();
      final asked = <String>[];
      Future<Face?> having(int char) async {
        while (true) {
          try {
            return fonts.having(char, bold: true);
          } on FontWanted catch (e) {
            asked.add(e.name);
            fonts.loaded[e.name] = await TestHost().font(e.name);
          }
        }
      }

      expect(await having(0x10fffd), isNull);
      expect(asked, [
        'LiberationSans-Regular',
        'LiberationSerif-Regular',
        'Carlito-Regular',
      ]);
      expect(fonts.loaded, isEmpty);
      // One that has the letter comes in the style asked for.
      asked.clear();
      expect((await having(0x416))!.ttf.bold, isTrue);
      expect(asked, ['LiberationSans-Bold']);
    });
  });

  group('bad files', () {
    test('one with a password says what to do', () async {
      final locked = Uint8List.fromList([
        0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1, //
        ...List.filled(600, 0),
      ]);
      expect(kindOfFile(locked, 'Locked.docx'), FileKind.word);
      expect(await refusal(locked), contains('password'));
    });

    test('damaged files are refused in plain words', () async {
      final good = statementOfPurpose();
      expect(
        await refusal(Uint8List.sublistView(good, 0, good.length ~/ 2)),
        contains('damaged'),
      );
      expect(await refusal(zipOf([('a.txt', Uint8List(3))])), isNotEmpty);
      for (final body in ['<w:p><w:r>', '<w:p></w:r></w:p>', '<w:p a=b/>']) {
        expect(await refusal(docx(body)), isNotEmpty, reason: body);
      }
    });

    test('entities that grow without end are refused', () async {
      final parts = zipOf([
        (
          '_rels/.rels',
          utf8.encode(
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/'
            '2006/relationships"><Relationship Id="a" Type="http://schemas.'
            'openxmlformats.org/officeDocument/2006/relationships/'
            'officeDocument" Target="word/document.xml"/></Relationships>',
          ),
        ),
        (
          'word/document.xml',
          utf8.encode(
            '<?xml version="1.0"?><!DOCTYPE x [<!ENTITY a "aaaa">'
            '<!ENTITY b "&a;&a;">]><x>&b;</x>',
          ),
        ),
      ]);
      expect(await refusal(parts), isNotEmpty);
    });

    test('a file that unpacks to far too much is stopped', () async {
      // 1,200 MB of spaces: small when packed, by the real zlib.
      final zeros = Uint8List(4 * 1024 * 1024)..fillRange(0, 4194304, 32);
      final out = BytesBuilder();
      final sink = ZLibCodec(raw: true).encoder
          .startChunkedConversion(ByteConversionSink.withCallback(out.add));
      for (var i = 0; i < 300; i++) {
        sink.add(zeros);
      }
      sink.close();
      final packed = out.takeBytes();
      final watch = Stopwatch()..start();
      expect(await refusal(_zipOf('word/document.xml', packed)), isNotEmpty);
      expect(watch.elapsed, lessThan(const Duration(seconds: 30)));
    });

    test('things inside things inside things don’t hang it', () async {
      var body = p('deep');
      for (var i = 0; i < 60; i++) {
        body =
            table(
              [9000],
              [
                row([c(body, 9000)]),
              ],
            ) +
            p('');
      }
      final watch = Stopwatch()..start();
      try {
        await make(docx(body));
      } on ConverterProblem catch (e) {
        expect(e.message, isNotEmpty);
      }
      expect(watch.elapsed, lessThan(const Duration(seconds: 30)));
    });

    test('odd sizes don’t hang or crash it', () async {
      for (final section in [
        '<w:pgSz w:w="0" w:h="0"/>',
        '<w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="16000" '
            'w:right="9000" w:bottom="16000" w:left="9000" w:header="0" '
            'w:footer="0" w:gutter="0"/>',
        '<w:pgSz w:w="99999999" w:h="-5"/><w:cols w:num="900"/>',
      ]) {
        try {
          await make(
            docx(
              '${p(r('Words to set', '<w:sz w:val="3000"/>'))}'
              '${p('More words', '<w:ind w:left="99999"/>')}',
              section: section,
            ),
          );
        } on ConverterProblem catch (e) {
          expect(e.message, isNotEmpty);
        }
      }
    });
  });
}

class _FontCounter extends TestHost {
  final asked = <String>[];

  @override
  Future<Uint8List> font(String name) {
    asked.add(name);
    return super.font(name);
  }
}

/// A zip with one part that is already packed.
Uint8List _zipOf(String name, Uint8List packed) {
  final n = utf8.encode(name);
  final local = ByteData(30)
    ..setUint32(0, 0x04034b50, Endian.little)
    ..setUint16(8, 8, Endian.little)
    ..setUint32(18, packed.length, Endian.little)
    ..setUint16(26, n.length, Endian.little);
  final central = ByteData(46)
    ..setUint32(0, 0x02014b50, Endian.little)
    ..setUint16(10, 8, Endian.little)
    ..setUint32(20, packed.length, Endian.little)
    ..setUint16(28, n.length, Endian.little);
  final at = 30 + n.length + packed.length;
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, 1, Endian.little)
    ..setUint16(10, 1, Endian.little)
    ..setUint32(12, 46 + n.length, Endian.little)
    ..setUint32(16, at, Endian.little);
  return (BytesBuilder()
        ..add(local.buffer.asUint8List())
        ..add(n)
        ..add(packed)
        ..add(central.buffer.asUint8List())
        ..add(n)
        ..add(end.buffer.asUint8List()))
      .takeBytes();
}
