// The converter's newer tools: passwords, stamps, tables, scans, forms,
// signing, blacking out, and getting the text. Everything here is made up.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:client_tracker/services/converter/converter_jobs.dart';
import 'package:client_tracker/services/converter/converter_problem.dart';
import 'package:client_tracker/services/converter/jpeg.dart';
import 'package:client_tracker/services/converter/marks.dart';
import 'package:client_tracker/services/converter/pdf_form.dart';
import 'package:client_tracker/services/converter/pdf_objects.dart';
import 'package:client_tracker/services/converter/pdf_pages.dart';
import 'package:client_tracker/services/converter/pdf_reader.dart';
import 'package:client_tracker/services/converter/pdf_tools.dart';
import 'package:client_tracker/services/converter/pictures.dart';
import 'package:client_tracker/services/converter/scan/clean_page.dart';
import 'package:client_tracker/services/converter/scan/page_finder.dart';
import 'package:client_tracker/services/converter/scan/scan_job.dart';
import 'package:client_tracker/services/converter/sheet/number_format.dart';
import 'package:client_tracker/services/converter/sheet/sheet_job.dart';
import 'package:client_tracker/services/converter/sheet/sheet_reader.dart';
import 'package:client_tracker/services/converter/text/page_layout.dart';
import 'package:client_tracker/services/converter/text/page_reader.dart';
import 'package:client_tracker/services/converter/text/text_job.dart';
import 'package:client_tracker/services/converter/text_line.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart' as kit;
import 'package:pdf/widgets.dart' as pw;

import 'converter_engine_test.dart' show source, textPdf;
import 'converter_fakes.dart';
import 'word_samples.dart' as word;

/// All the writing in a PDF, as the app itself reads it.
Future<String> said(Uint8List pdf) async {
  try {
    return (await TextJob([source('x.pdf', pdf)]).run(TestHost()))
            .single
            .text ??
        '';
  } on ConverterProblem {
    return '';
  }
}

/// A made-up application form, with every kind of field.
Future<Uint8List> formPdf() {
  final doc = pw.Document();
  pw.Widget line(String label, pw.Widget field) => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 14),
    child: pw.Row(
      children: [
        pw.SizedBox(width: 140, child: pw.Text(label)),
        field,
      ],
    ),
  );
  doc.addPage(
    pw.Page(
      pageFormat: kit.PdfPageFormat.a4,
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text('Application form'),
          line(
            'Full name',
            pw.TextField(name: 'Full name', width: 220, height: 18),
          ),
          line(
            'Country',
            pw.ChoiceField(
              name: 'Country',
              width: 160,
              height: 18,
              items: const ['Kenya', 'Uganda', 'Tanzania'],
            ),
          ),
          line('I agree', pw.Checkbox(name: 'Agree', value: false)),
          line(
            'Notes',
            pw.TextField(
              name: 'Notes',
              width: 260,
              height: 80,
              fieldFlags: const {kit.PdfFieldFlags.multiline},
            ),
          ),
        ],
      ),
    ),
  );
  return doc.save();
}

/// A made-up photo of a white page with lines of writing on a dark table,
/// its corners at [at] (0 to 1).
Pixels paperPhoto(int w, int h, List<(double, double)> at) {
  final d = Uint8List(w * h * 4);
  final p = [for (final (x, y) in at) (x * w, y * h)];
  final rnd = math.Random(4);
  // Where a dot is on the page: solved by halving, plenty for a picture.
  double cross((double, double) a, (double, double) b, double x, double y) =>
      (b.$1 - a.$1) * (y - a.$2) - (b.$2 - a.$2) * (x - a.$1);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final xx = x.toDouble(), yy = y.toDouble();
      final t = cross(p[0], p[1], xx, yy), r = cross(p[1], p[2], xx, yy);
      final b = cross(p[2], p[3], xx, yy), l = cross(p[3], p[0], xx, yy);
      final n = rnd.nextInt(7) - 3;
      final o = 4 * (y * w + x);
      if (t > 0 && r > 0 && b > 0 && l > 0) {
        final v = t / (t + b), u = l / (l + r);
        final ink =
            u > .12 &&
            u < .85 &&
            v > .1 &&
            v < .9 &&
            (v * 40) % 1 < .3 &&
            (u * 60) % 1 < .7;
        // A shadow over one side.
        final light = 215 - 70 * u;
        final c = (ink ? light * .25 : light) + n;
        d[o] = c.round().clamp(0, 255);
        d[o + 1] = (c * .99).round().clamp(0, 255);
        d[o + 2] = (c * .93).round().clamp(0, 255);
      } else {
        d[o] = (92 + n).clamp(0, 255);
        d[o + 1] = (62 + n).clamp(0, 255);
        d[o + 2] = (45 + n).clamp(0, 255);
      }
      d[o + 3] = 255;
    }
  }
  return Pixels(w, h, d);
}

/// A small Excel file: a heading, money, dates, a merge and a hidden sheet.
Uint8List sheetFile() {
  Uint8List x(String s) => utf8.encode('<?xml version="1.0"?>$s');
  const ns =
      'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"';
  const rel =
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';
  const pack = 'http://schemas.openxmlformats.org/package/2006/relationships';
  const kind =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  return zipOf([
    (
      '[Content_Types].xml',
      x(
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>',
      ),
    ),
    (
      '_rels/.rels',
      x(
        '<Relationships xmlns="$pack"><Relationship Id="r1" '
        'Type="$kind/officeDocument" Target="xl/workbook.xml"/>'
        '</Relationships>',
      ),
    ),
    (
      'xl/workbook.xml',
      x(
        '<workbook $ns $rel><sheets>'
        '<sheet name="Fees" sheetId="1" r:id="r1"/>'
        '<sheet name="Private" sheetId="2" state="hidden" r:id="r2"/>'
        '</sheets></workbook>',
      ),
    ),
    (
      'xl/_rels/workbook.xml.rels',
      x(
        '<Relationships xmlns="$pack">'
        '<Relationship Id="r1" Type="$kind/worksheet" Target="worksheets/sheet1.xml"/>'
        '<Relationship Id="r2" Type="$kind/worksheet" Target="worksheets/sheet2.xml"/>'
        '<Relationship Id="r3" Type="$kind/styles" Target="styles.xml"/>'
        '<Relationship Id="r4" Type="$kind/sharedStrings" Target="sharedStrings.xml"/>'
        '</Relationships>',
      ),
    ),
    (
      'xl/styles.xml',
      x(
        '<styleSheet $ns><numFmts count="1">'
        '<numFmt numFmtId="164" formatCode="&quot;KSh&quot; #,##0"/></numFmts>'
        '<fonts count="2"><font><sz val="11"/></font>'
        '<font><b/><sz val="11"/></font></fonts>'
        '<fills count="1"><fill><patternFill/></fill></fills>'
        '<cellXfs count="4"><xf numFmtId="0" fontId="0" fillId="0"/>'
        '<xf numFmtId="0" fontId="1" fillId="0"/>'
        '<xf numFmtId="164" fontId="0" fillId="0"/>'
        '<xf numFmtId="14" fontId="0" fillId="0"/></cellXfs></styleSheet>',
      ),
    ),
    (
      'xl/sharedStrings.xml',
      x(
        '<sst $ns><si><t>Student</t></si><si><t>Fee</t></si>'
        '<si><t>Due</t></si><si><r><t>Tori </t></r><r><t>Sample</t></r></si>'
        '</sst>',
      ),
    ),
    (
      'xl/worksheets/sheet1.xml',
      x(
        '<worksheet $ns><sheetData>'
        '<row r="1"><c r="A1" s="1" t="s"><v>0</v></c>'
        '<c r="B1" s="1" t="s"><v>1</v></c><c r="C1" s="1" t="s"><v>2</v></c></row>'
        '<row r="2"><c r="A2" t="s"><v>3</v></c>'
        '<c r="B2" s="2"><v>125000</v></c><c r="C2" s="3"><v>46023</v></c></row>'
        '<row r="3" hidden="1"><c r="A3" t="inlineStr"><is><t>Secret</t></is></c></row>'
        '</sheetData></worksheet>',
      ),
    ),
    (
      'xl/worksheets/sheet2.xml',
      x(
        '<worksheet $ns><sheetData><row r="1">'
        '<c r="A1"><v>7</v></c></row></sheetData></worksheet>',
      ),
    ),
  ]);
}

void main() {
  final host = TestHost();

  group('passwords', () {
    test('put on, refused, opened and taken off', () async {
      final plain = await textPdf(3, word: 'Letter');
      final locked = (await PasswordJob([
        source('Letter.pdf', plain),
      ], 'Sámple 42').run(host)).single;
      expect(locked.name, 'Letter (locked).pdf');
      expect(locked.pages, 3);
      expect(() => PdfReader(locked.bytes), throwsA(isA<PdfLockedProblem>()));
      // Nothing of the writing is left to read in it.
      expect(latin1.decode(locked.bytes), isNot(contains('Letter 1')));
      expect(
        () => unlockPdf((locked.bytes, 'sámple 42')),
        throwsA(isA<PdfPasswordProblem>()),
      );
      expect(
        () => unlockPdf((locked.bytes, '')),
        throwsA(isA<PdfPasswordProblem>()),
      );
      final open = unlockPdf((locked.bytes, 'Sámple 42'));
      expect(
        await said(open),
        allOf(contains('Letter 1'), contains('Letter 3')),
      );
    });

    test('a photo and a Word file get one too', () async {
      final made = await PasswordJob([
        source('Card.jpg', encodeJpeg(photo(200, 120))),
        source('Note.docx', word.docx(word.p('Dear Sir or Madam,'))),
      ], 'open1').run(host);
      expect(made, hasLength(2));
      expect(
        await said(unlockPdf((made.last.bytes, 'open1'))),
        contains('Dear Sir'),
      );
    });
  });

  group('page numbers and stamps', () {
    test('are on the pages asked for, and the page stays as it was', () async {
      final made = (await StampJob(
        [source('Letter.pdf', await textPdf(3, word: 'Letter'))],
        numbers: NumberWay.page,
        from: 4,
        stamp: 'Certified copy',
        under: 'Made-up Office, 3 May 2027',
        firstOnly: true,
      ).run(host)).single;
      final text = await said(made.bytes);
      expect(text, contains('Letter 2'));
      expect(text, contains('Page 4 of 6'));
      expect(text, contains('Page 6 of 6'));
      expect('Made-up Office'.allMatches(text), hasLength(1));
    });

    test('are upright on a page that’s turned', () async {
      final pdf = PdfReader(await textPdf(1));
      final turned = buildPdf([PdfPageSource(pdf, 0, turn: 90)]);
      final made = (await StampJob(
        [source('Side.pdf', turned)],
        stamp: '',
        numbers: NumberWay.plain,
      ).run(host)).single;
      final page = PdfReader(made.bytes).pages.single;
      expect(page.width, greaterThan(page.height));
      expect(await said(made.bytes), contains('1'));
    });
  });

  group('tables', () {
    test('numbers and dates look as they do in Excel', () {
      expect(formatNumber(125000, '"KSh" #,##0'), 'KSh 125,000');
      expect(formatNumber(.256, '0.0%'), '25.6%');
      expect(formatNumber(-1234.5, '#,##0.00;(#,##0.00)'), '(1,234.50)');
      expect(formatNumber(46023, 'dd/mm/yyyy'), '01/01/2026');
      expect(formatNumber(.5, 'h:mm AM/PM'), '12:00 PM');
      expect(formatNumber(3, 'General'), '3');
      expect(formatNumber(.1 + .2, 'General'), '0.3');
    });

    test('an Excel file: its look, and what’s hidden stays hidden', () async {
      final bytes = sheetFile();
      expect(kindOfFile(bytes, 'Fees.xlsx'), FileKind.sheet);
      final read = readSheets(bytes);
      expect(read.tables.map((t) => t.name), ['Fees']);
      expect(read.skipped, ['Private']);
      final made = (await SheetJob([source('Fees.xlsx', bytes)]).run(host))
          .single;
      final text = await said(made.bytes);
      expect(text, contains('Tori Sample'));
      expect(text, contains('KSh 125,000'));
      expect(text, isNot(contains('Secret')));
      expect(made.notes.join(), contains('Private'));
    });

    test('a long .csv: headings on every page', () async {
      final rows = [
        'Name;Place',
        for (var i = 0; i < 150; i++) '"Person; $i";Nairobi',
      ].join('\r\n');
      final made = (await SheetJob([
        SourceFile('List.csv', utf8.encode(rows), FileKind.csv),
      ]).run(host)).single;
      expect(made.pages, greaterThan(1));
      final text = await said(made.bytes);
      expect(text, contains('Person; 149'));
      expect('Place'.allMatches(text).length, made.pages);
    });

    test('an empty one says so', () {
      expect(
        SheetJob([SourceFile('No.csv', Uint8List(1), FileKind.csv)]).run(host),
        throwsA(isA<ConverterProblem>()),
      );
    });
  });

  group('scans', () {
    const at = [(.16, .1), (.86, .14), (.9, .88), (.1, .92)];

    test('the page is found on the table', () {
      final found = findPage(paperPhoto(900, 1200, at));
      expect(found, isNotNull);
      for (final (i, (x, y)) in found!.points.indexed) {
        expect(x, closeTo(at[i].$1, .02), reason: 'corner $i');
        expect(y, closeTo(at[i].$2, .02), reason: 'corner $i');
      }
    });

    test('a picture with no page on it is left whole', () {
      expect(findPage(photo(900, 700)), isNull);
    });

    test('turning a photo turns its corners', () {
      const c = PageCorners(at);
      expect(c.turned.turned.turned.turned.points.first.$1, closeTo(.16, 1e-9));
      // The top left of the turned page was the bottom left.
      expect(c.turned.points.first, (1 - .92, .1));
    });

    test('a corner can’t be dragged over the other side', () {
      const c = PageCorners(at);
      expect(c.moved(0, .99, .99).points, c.points);
      expect(c.moved(0, .05, .05).points.first, (.05, .05));
    });

    test('paper comes out white, writing stays dark', () {
      final p = paperPhoto(900, 1200, at);
      final (w, h) = pageSize(900, 1200, const PageCorners(at));
      final flat = flatten(p, const PageCorners(at), w, h);
      for (final look in PageLook.values.skip(1)) {
        final out = cleaned(Pixels(w, h, Uint8List.fromList(flat.rgba)), look);
        var white = 0, dark = 0;
        for (var i = 0; i < out.rgba.length; i += 4) {
          if (out.rgba[i] > 240) white++;
          if (out.rgba[i] < 110) dark++;
        }
        final all = out.width * out.height;
        expect(white / all, greaterThan(.6), reason: look.name);
        expect(dark / all, greaterThan(.03), reason: look.name);
        if (look != PageLook.colour) expect(out.gray, isTrue);
      }
    });

    test('pages make one PDF, whose words can be searched', () async {
      final host = TestHost()
        ..written = const [
          [ReadLine('Certificate of Merit', .2, .1, .6, .03)],
        ];
      final photo = encodeJpeg(paperPhoto(900, 1200, at));
      final made = (await ScanJob([
        source('a.jpg', photo),
        source('b.jpg', photo),
      ], name: 'Certificate').run(host)).single;
      expect(made.name, 'Certificate.pdf');
      expect(made.pages, 2);
      expect(made.text, contains('Certificate of Merit'));
      expect(await said(made.bytes), contains('Certificate of Merit'));
      // Two sides of a card on one page.
      final card = (await ScanJob(
        [source('a.jpg', photo), source('b.jpg', photo)],
        name: 'ID card',
        twoSides: true,
        searchable: false,
      ).run(host)).single;
      expect(card.pages, 1);
    });
  });

  group('text', () {
    test('comes out in reading order, also from a Word file', () async {
      final made = await TextJob([
        source('Letter.pdf', await textPdf(2, word: 'Letter')),
        source(
          'Note.docx',
          word.docx('${word.p('First part.')}${word.p('Second part.')}'),
        ),
      ]).run(host);
      expect(made.first.name, 'Letter.txt');
      expect(made.first.text, matches(RegExp(r'Letter 1\s+Letter 2')));
      expect(made.last.text, matches(RegExp(r'First part\.\s+Second part\.')));
    });

    test('a photo is read by the device, and said to be', () async {
      final host = TestHost()
        ..written = const [
          [
            ReadLine('Republic of Sample', .1, .1, .5, .03),
            ReadLine('Passport No 000', .1, .2, .4, .03),
          ],
        ];
      final made = (await TextJob([
        source('Pass.jpg', encodeJpeg(photo(600, 400))),
      ]).run(host)).single;
      expect(made.text, contains('Passport No 000'));
      expect(made.warnings.join(), contains('Check'));
    });

    test('nothing to read is a clear no', () {
      expect(
        TextJob([source('Sky.jpg', encodeJpeg(photo(300, 200)))]).run(host),
        throwsA(isA<ConverterProblem>()),
      );
    });

    for (final e in word.wordSamples.entries) {
      test('to Word and back: ${e.key}', () async {
        final file = source('${e.key}.docx', e.value());
        final pdf = await asPdf(host, file);
        final before = await said(pdf.bytes);
        final made = (await TextJob([
          source('${e.key}.pdf', pdf.bytes),
        ], word: true).run(host)).single;
        final again = await said(
          (await asPdf(host, source(made.name, made.bytes))).bytes,
        );
        List<String> words(String s) => [
          for (final m in RegExp(r'[A-Za-z0-9]{3,}').allMatches(s)) m[0]!,
        ];
        final a = words(before), b = words(again);
        final left = {...a}.difference({...b});
        expect(
          left.length,
          lessThan(math.max(3, {...a}.length * .03)),
          reason: '$left',
        );
        expect(b.length, closeTo(a.length, math.max(4, a.length * .05)));
      });
    }
  });

  group('a page put together again', () {
    /// [text] a letter at a time, each half as wide as it's tall.
    void write(PageMarks page, String text, double x, double y) {
      for (final (i, c) in text.split('').indexed) {
        if (c != ' ') page.letters.add(Letter(c, x + i * 5, y, 5, 10, null, 0));
      }
    }

    void box(PageMarks page, double l, double t, double r, double b) {
      page.rules.addAll([
        Rule(l, t, r, t, 0),
        Rule(l, b, r, b, 0),
        Rule(l, t, l, b, 0),
        Rule(r, t, r, b, 0),
      ]);
    }

    List<Paragraph> paragraphs(PageMarks page) =>
        PageLayout(page).blocks().whereType<Paragraph>().toList();

    test('small boxes are ticks, not tables', () {
      final page = PageMarks(595, 842);
      box(page, 72, 92, 81, 101);
      write(page, 'yes', 90, 100);
      box(page, 150, 92, 159, 101);
      page.slants.add(const Rule(151, 93, 158, 100, 0));
      write(page, 'no', 168, 100);
      final blocks = PageLayout(page).blocks();
      expect(blocks.whereType<TableBlock>(), isEmpty);
      final text = textOf(blocks);
      expect(text.indexOf('☐'), lessThan(text.indexOf('y')));
      expect(text.indexOf('☒'), greaterThan(text.indexOf('s')));
      expect('☐'.allMatches(text), hasLength(1));
    });

    test('a narrow cell of a table isn’t one to tick', () {
      final page = PageMarks(595, 842);
      box(page, 72, 90, 88, 104);
      box(page, 88, 90, 300, 104);
      write(page, '1', 78, 100);
      write(page, 'Devon', 100, 100);
      final table = PageLayout(page).blocks().whereType<TableBlock>().single;
      expect(table.columns, 2);
      expect(textOf([table]), isNot(contains('☐')));
    });

    test('a date at the right edge ends there', () {
      final page = PageMarks(595, 842);
      write(page, 'Engineer', 72, 100);
      write(page, '2024 to now', 445, 100);
      write(page, 'x' * 85, 75, 130);
      expect(paragraphs(page).first.tabEnd, closeTo(500, 1));
    });

    test('lines beside something aren’t against the right', () {
      final page = PageMarks(595, 842);
      write(page, 'a' * 80, 72, 60);
      for (final (i, n) in [36, 35, 36, 30].indexed) {
        write(page, 'b' * n, 292, 100 + i * 14);
      }
      final beside = paragraphs(page).where((p) => p.text.contains('b'));
      expect(beside.map((p) => p.align), isNot(contains(Aligned.right)));
      // On its own it is.
      final alone = PageMarks(595, 842);
      write(alone, 'a' * 80, 72, 60);
      write(alone, 'b' * 20, 372, 100);
      expect(paragraphs(alone).last.align, Aligned.right);
    });

    test('a marker pen and a line through stay', () {
      final page = PageMarks(595, 842);
      write(page, 'plain marked struck', 72, 100);
      page.fills.add(const Rule(101, 90, 133, 103, 0xffff00));
      page.rules.add(const Rule(137, 97, 167, 97, 0));
      final spans = paragraphs(page).single.spans;
      expect(
        spans.where((s) => s.mark == 0xffff00).map((s) => s.text).join(),
        contains('m'),
      );
      expect(spans.where((s) => s.struck), isNotEmpty);
      expect(spans.first.struck, isFalse);
      expect(spans.first.mark, isNull);
    });
  });

  group('forms', () {
    late Uint8List form;
    setUpAll(() async => form = await formPdf());

    Map<int, String> answers(Uint8List pdf) {
      final f = {for (final x in readForm(PdfReader(pdf))) x.label: x};
      final tick = f['Agree']!;
      return {
        f['Full name']!.id: 'Tori Ńakato Sample',
        f['Country']!.id: 'Uganda',
        tick.id: tick.boxes.single.on!,
        f['Notes']!.id: 'First line\nSecond line',
      };
    }

    test('its fields are found, where they are', () {
      final f = readForm(PdfReader(form));
      expect(f.map((x) => x.label), ['Full name', 'Country', 'Agree', 'Notes']);
      expect(f.map((x) => x.kind), [
        FieldKind.text,
        FieldKind.choice,
        FieldKind.tick,
        FieldKind.text,
      ]);
      expect(f[1].choices.map((c) => c.$2), contains('Uganda'));
      expect(f.last.lines, isTrue);
      for (final x in f) {
        final b = x.boxes.single;
        expect(b.left, inInclusiveRange(0, 1));
        expect(b.top, inInclusiveRange(0, 1));
      }
      expect(f.last.boxes.single.top, greaterThan(f.first.boxes.single.top));
    });

    test('answers become part of the page', () async {
      final made = (await FillJob(
        [source('Form.pdf', form)],
        [answers(form)],
      ).run(host)).single;
      expect(readForm(PdfReader(made.bytes)), isEmpty);
      final text = await said(made.bytes);
      expect(text, contains('Tori Ńakato Sample'));
      expect(text, contains('Uganda'));
      expect(text, contains('Second line'));
      expect(made.warnings, isEmpty);
    });

    test('or stay open to change', () async {
      final made = (await FillJob(
        [source('Form.pdf', form)],
        [answers(form)],
        open: true,
      ).run(host)).single;
      final f = {
        for (final x in readForm(PdfReader(made.bytes))) x.label: x.value,
      };
      expect(f['Full name'], 'Tori Ńakato Sample');
      expect(f['Country'], 'Uganda');
      expect(f['Agree'], isNotEmpty);
    });

    test('more than fits is said', () async {
      final id = readForm(PdfReader(form)).last.id;
      final made = (await FillJob(
        [source('Form.pdf', form)],
        [
          {id: 'A long story. ' * 400},
        ],
      ).run(host)).single;
      expect(made.warnings.join(), contains('Notes'));
    });
  });

  group('signing', () {
    test('only the ink of a signature is kept', () {
      final paper = Pixels(400, 200, Uint8List(400 * 200 * 4));
      for (var y = 0; y < 200; y++) {
        for (var x = 0; x < 400; x++) {
          final o = 4 * (y * 400 + x);
          final ink =
              x > 80 && x < 320 && (y - 100 - 30 * math.sin(x / 20)).abs() < 3;
          final v = ink ? 40 : 210 - x ~/ 8;
          paper.rgba
            ..[o] = v
            ..[o + 1] = v
            ..[o + 2] = ink ? 120 : v
            ..[o + 3] = 255;
        }
      }
      final ink = inkOnly(paper)!;
      expect(ink.width, closeTo(246, 12));
      expect(ink.rgba[3], lessThan(20), reason: 'see-through beside it');
      final blank = Pixels(
        100,
        100,
        Uint8List(40000)..fillRange(0, 40000, 230),
      );
      expect(inkOnly(blank), isNull);
    });

    test('signature, text and ticks are put on their pages', () async {
      final sign = encodePng(
        Pixels(
          60,
          20,
          Uint8List.fromList([
            for (var i = 0; i < 1200; i++) ...[
              20,
              20,
              90,
              i % 60 < 30 ? 255 : 0,
            ],
          ]),
        ),
        alpha: true,
      );
      final made = (await MarkJob(
        [source('Letter.pdf', await textPdf(2, word: 'Letter'))],
        [
          [
            Mark(1, MarkKind.signature, 0, .5, .8, .25, .05, picture: sign),
            const Mark(
              2,
              MarkKind.text,
              1,
              .1,
              .5,
              .5,
              .04,
              text: 'Signed in\nNairobi',
            ),
            const Mark(3, MarkKind.tick, 1, .2, .2, .03, .02),
          ],
        ],
      ).run(host)).single;
      expect(made.name, 'Letter (signed).pdf');
      final text = await said(made.bytes);
      expect(text, contains('Letter 1'));
      expect(text, contains('Nairobi'));
      expect(made.notes.join(), contains('picture of a signature'));
    });
  });

  group('blacking out', () {
    test('nothing is left under a box, and other pages stay text', () async {
      final made = (await CoverJob(
        [source('Letter.pdf', await textPdf(3, word: 'Letter'))],
        [
          const [Cover(1, 1, .05, .02, .5, .2)],
        ],
      ).run(host)).single;
      expect(made.pages, 3);
      final raw = PdfReader(made.bytes);
      expect(raw.pages, hasLength(3));
      final text = await said(made.bytes);
      expect(text, contains('Letter 1'));
      expect(text, isNot(contains('Letter 2')));
      expect(text, contains('Letter 3'));
    });

    test('a filled-in answer under a box is gone too', () async {
      final form = await formPdf();
      final f = readForm(PdfReader(form)).first;
      final filled = (await FillJob(
        [source('Form.pdf', form)],
        [
          {f.id: 'Verysecretname'},
        ],
        open: true,
      ).run(host)).single;
      final b = f.boxes.single;
      final made = (await CoverJob(
        [source('Form.pdf', filled.bytes)],
        [
          [Cover(1, 0, b.left, b.top, b.width, b.height)],
        ],
      ).run(host)).single;
      expect(readForm(PdfReader(made.bytes)), isEmpty);
      expect(
        latin1.decode(unlockedBytes(made.bytes)),
        isNot(contains('Verysecret')),
      );
      expect(await said(made.bytes), isNot(contains('Verysecret')));
    });

    test('a photo: black where the box is', () async {
      final made = (await CoverJob(
        [source('Card.jpg', encodeJpeg(photo(400, 300)))],
        [
          const [Cover(1, 0, .25, .25, .5, .5)],
        ],
      ).run(host)).single;
      final px = await host.decode(made.bytes);
      final mid = 4 * (150 * 400 + 200);
      expect(px.rgba[mid], lessThan(8));
      expect(px.rgba[0], greaterThan(40));
    });
  });

  test('one PDF of Word, table, PDF and photo together', () async {
    final made = (await BuildPdfJob(
      [
        source('Note.docx', word.docx(word.p('Dear Sir or Madam,'))),
        SourceFile('List.csv', utf8.encode('Name,Fee\nTori,20'), FileKind.csv),
        source('Letter.pdf', await textPdf(2, word: 'Letter')),
        source('Card.jpg', encodeJpeg(photo(300, 200))),
      ],
      const [
        (
          'All',
          [PageChoice(0), PageChoice(1), PageChoice(2, page: 1), PageChoice(3)],
        ),
      ],
    ).run(host)).single;
    expect(made.pages, 4);
    final text = await said(made.bytes);
    expect(text.indexOf('Dear Sir'), lessThan(text.indexOf('Tori')));
    expect(text.indexOf('Tori'), lessThan(text.indexOf('Letter 2')));
    expect(text, isNot(contains('Letter 1')));
  });

  // Files for other programs to open (the Word look workflow).
  test('files for other readers', () async {
    final dir = Platform.environment['CONVERTER_LOOK']!;
    void keep(ConvertedFile f, String name) =>
        File('$dir/$name').writeAsBytesSync(f.bytes);
    Directory(dir).createSync(recursive: true);
    final letter = source('Letter.pdf', await textPdf(2, word: 'Letter'));
    keep(
      (await PasswordJob([letter], 'open me 1').run(host)).single,
      'locked.pdf',
    );
    keep(
      (await StampJob(
        [letter],
        numbers: NumberWay.page,
        stamp: 'Certified copy',
        under: 'Made-up Office, 3 May 2027',
      ).run(host)).single,
      'stamped.pdf',
    );
    keep(
      (await StampJob(
        [letter],
        stamp: 'Draft',
        place: InkPlace.across,
      ).run(host)).single,
      'draft.pdf',
    );
    keep(
      (await SheetJob([source('Fees.xlsx', sheetFile())]).run(host)).single,
      'fees.pdf',
    );
    final form = await formPdf();
    final f = readForm(PdfReader(form));
    final all = {
      f[0].id: 'Tori Sample',
      f[1].id: 'Uganda',
      f[2].id: f[2].boxes.single.on!,
      f[3].id: 'First line\nSecond line',
    };
    for (final open in [false, true]) {
      keep(
        (await FillJob([source('Form.pdf', form)], [all], open: open).run(host))
            .single,
        open ? 'form-open.pdf' : 'form.pdf',
      );
    }
    keep(
      (await CoverJob(
        [letter],
        [
          const [Cover(1, 1, .05, .02, .5, .2)],
        ],
      ).run(host)).single,
      'covered.pdf',
    );
    const at = [(.16, .1), (.86, .14), (.9, .88), (.1, .92)];
    final read = TestHost()
      ..written = const [
        [ReadLine('Certificate of Merit', .2, .1, .6, .03)],
      ];
    final page = encodeJpeg(paperPhoto(1800, 2400, at));
    File('$dir/scan-photo.jpg').writeAsBytesSync(page);
    for (final look in PageLook.values) {
      keep(
        (await ScanJob(
          [source('a.jpg', page)],
          name: 'scan',
          look: look,
        ).run(read)).single,
        'scan-${look.name}.pdf',
      );
    }
    for (final e in word.wordSamples.entries) {
      final pdf = await asPdf(host, source('${e.key}.docx', e.value()));
      File('$dir/word-${e.key}.pdf').writeAsBytesSync(pdf.bytes);
      keep(
        (await TextJob([
          source('${e.key}.pdf', pdf.bytes),
        ], word: true).run(host)).single,
        'word-${e.key}.docx',
      );
    }
  }, skip: Platform.environment['CONVERTER_LOOK'] == null);

  // Locked by another program (qpdf), in every way still about.
  test('PDFs locked elsewhere are opened', () async {
    final dir = Directory(Platform.environment['CONVERTER_LOCKED']!);
    final files = dir.listSync().whereType<File>().toList();
    expect(files, hasLength(greaterThan(3)));
    for (final f in files) {
      final bytes = f.readAsBytesSync();
      expect(
        () => PdfReader(bytes),
        throwsA(isA<PdfLockedProblem>()),
        reason: f.path,
      );
      expect(
        () => unlockPdf((bytes, 'wrong')),
        throwsA(isA<PdfPasswordProblem>()),
        reason: f.path,
      );
      expect(
        await said(unlockPdf((bytes, 'user1'))),
        contains('Letter 2'),
        reason: f.path,
      );
    }
  }, skip: Platform.environment['CONVERTER_LOCKED'] == null);
}

/// [pdf] with everything in it unpacked, to look through.
Uint8List unlockedBytes(Uint8List pdf) {
  final r = PdfReader(pdf);
  final out = BytesBuilder();
  for (var n = 0; n < 5000; n++) {
    try {
      final o = r.dictOf(PdfRef(n));
      if (o != null) out.add(utf8.encode('$o\n'));
      final s = r.resolve(PdfRef(n));
      if (s is PdfStreamObject) out.add(r.unpack(s) ?? s.raw);
    } catch (_) {
      // Not every number is used.
    }
  }
  return out.takeBytes();
}
