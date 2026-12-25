// The file converter's engine: reading and writing PDFs, putting pages
// together, shrinking, and pictures. Everything here is made up.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:client_tracker/services/converter/convert_runner_io.dart'
    as io_runner;
import 'package:client_tracker/services/converter/convert_runner_web.dart'
    as web_runner;
import 'package:client_tracker/services/converter/converter_files_io.dart'
    show withEnding;
import 'package:client_tracker/services/converter/converter_jobs.dart';
import 'package:client_tracker/services/converter/converter_problem.dart';
import 'package:client_tracker/services/converter/deflate_io.dart' as packed;
import 'package:client_tracker/services/converter/deflate_web.dart' as web;
import 'package:client_tracker/services/converter/jpeg.dart';
import 'package:client_tracker/services/converter/pdf_objects.dart';
import 'package:client_tracker/services/converter/pdf_pages.dart';
import 'package:client_tracker/services/converter/pdf_reader.dart';
import 'package:client_tracker/services/converter/pictures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart' as kit;
import 'package:pdf/widgets.dart' as pw;

import 'converter_fakes.dart';

/// A PDF of [pages] pages, each with a line of text naming it.
Future<Uint8List> textPdf(int pages, {String word = 'Page', Uint8List? photo}) {
  final doc = pw.Document(title: 'Made-up $word');
  for (var i = 1; i <= pages; i++) {
    doc.addPage(
      pw.Page(
        pageFormat: kit.PdfPageFormat.a4,
        build: (_) => pw.Column(
          children: [
            pw.Text('$word $i'),
            if (photo != null)
              pw.Image(pw.MemoryImage(photo), width: 400, height: 300),
          ],
        ),
      ),
    );
  }
  return doc.save();
}

/// The words on a page, from its drawing (built-in fonts only).
String textOf(PdfReader pdf, int page) {
  final c = pdf.resolve(pdf.pages[page].dict['Contents']);
  final b = StringBuffer();
  for (final s in c is List ? c : [c]) {
    final o = pdf.resolve(s);
    if (o is! PdfStreamObject) continue;
    final lexer = PdfLexer(pdf.unpack(o)!);
    while (true) {
      lexer.skipSpace();
      if (lexer.atEnd) break;
      final x = lexer.object();
      if (x is PdfText) b.write(x.text);
      if (x is List) {
        for (final p in x) {
          if (p is PdfText) b.write(p.text);
        }
      }
    }
  }
  return b.toString();
}

SourceFile source(String name, Uint8List bytes) =>
    SourceFile(name, bytes, kindOfFile(bytes, name));

void main() {
  final host = TestHost();

  group('packing', () {
    final rnd = math.Random(3);
    final samples = [
      Uint8List(0),
      Uint8List.fromList(utf8.encode('a')),
      Uint8List.fromList(utf8.encode('the same words again and again ' * 900)),
      Uint8List.fromList([for (var i = 0; i < 70000; i++) rnd.nextInt(256)]),
    ];
    test('both unpackers read what both packers write', () {
      for (final s in samples) {
        for (final raw in [false, true]) {
          for (final p in [
            packed.deflate(s, raw: raw),
            web.deflate(s, raw: raw),
          ]) {
            expect(packed.inflate(p, raw: raw), s);
            expect(web.inflate(p, raw: raw), s);
          }
        }
      }
    });
    test('a small file that unpacks to a huge one is stopped', () {
      final bomb = packed.deflate(Uint8List(60 * 1000 * 1000));
      expect(bomb.length, lessThan(100000));
      for (final f in [packed.inflate, web.inflate]) {
        expect(() => f(bomb, max: 1000000), throwsA(isA<ConverterProblem>()));
      }
    });
    test('cut-off data gives what there is', () {
      final p = packed.deflate(samples[2]);
      final half = Uint8List.sublistView(p, 0, p.length ~/ 2);
      for (final f in [packed.inflate(half), web.inflate(half)]) {
        expect(f, isNotEmpty);
        expect(f, samples[2].sublist(0, f.length));
      }
    });
  });

  group('reading PDFs', () {
    test('objects are read and written back the same', () {
      const text =
          '<</A 1/B -2.5/C(a \\(b\\) \\101)/D<48 69>/E[1 0 R true null/X#20y]>>';
      final o = PdfLexer(Uint8List.fromList(text.codeUnits)).object()! as Map;
      expect(o['A'], 1);
      expect(o['B'], -2.5);
      expect((o['C']! as PdfText).text, 'a (b) A');
      expect((o['D']! as PdfText).text, 'Hi');
      expect(o['E'], [const PdfRef(1), true, null, const PdfName('X y')]);
      expect(
        pdfDebug(o),
        '<</A 1/B -2.5/C (a \\(b\\) A)/D (Hi)/E [1 0 R true null /X#20y]>>',
      );
    });

    test('pages, their size and their words', () async {
      final pdf = PdfReader(await textPdf(3));
      expect(pdf.pages, hasLength(3));
      expect(pdf.pages.first.width, closeTo(595.3, .1));
      expect(textOf(pdf, 1), contains('Page2'));
    });

    test('a file with a broken table is read anyway', () async {
      final good = await textPdf(3);
      final text = latin1.decode(good);
      final at = text.lastIndexOf('startxref');
      final broken = Uint8List.fromList(
        latin1.encode('${text.substring(0, at)}startxref\n12\n%%EOF'),
      );
      expect(PdfReader(broken).pages, hasLength(3));
      // Cut off before the table.
      final cut = Uint8List.sublistView(good, 0, text.lastIndexOf('xref') - 9);
      final some = PdfReader(cut);
      expect(textOf(some, 2), contains('Page3'));
    });

    test('not a PDF, locked, or nonsense: said plainly', () async {
      expect(
        () => PdfReader(Uint8List.fromList(utf8.encode('hello'))),
        throwsA(isA<ConverterProblem>()),
      );
      final out = PdfDocumentWriter();
      final pages = out.reserve();
      final root = out.add({'Type': const PdfName('Catalog'), 'Pages': pages});
      out.set(pages, {'Type': const PdfName('Pages'), 'Kids': <Object?>[]});
      final locked = latin1
          .decode(out.save(root))
          .replaceFirst('/Root', '/Encrypt 9 0 R/Root');
      expect(
        () => PdfReader(Uint8List.fromList(latin1.encode(locked))),
        throwsA(isA<PdfLockedProblem>()),
      );
      // Never anything but a plain message, whatever is in the file.
      final good = await textPdf(2);
      final rnd = math.Random(8);
      for (var i = 0; i < 150; i++) {
        final bad = Uint8List.fromList(good);
        for (var k = 0; k < 40; k++) {
          bad[rnd.nextInt(bad.length)] = rnd.nextInt(256);
        }
        try {
          final pdf = PdfReader(bad);
          buildPdf([PdfPageSource(pdf, 0)]);
        } on ConverterProblem {
          // Said plainly.
        } on FormatException {
          // The runner says it plainly.
        } on TypeError {
          // The same.
        } on RangeError {
          // The same.
        }
      }
    });

    test('page trees that point at themselves end', () {
      final out = PdfDocumentWriter();
      final pages = out.reserve();
      final page = out.add({
        'Type': const PdfName('Page'),
        'Parent': pages,
        'MediaBox': [0, 0, 200, 100],
        'Rotate': 90,
      });
      out.set(pages, {
        'Type': const PdfName('Pages'),
        'Kids': [pages, page, pages],
      });
      final pdf = PdfReader(
        out.save(out.add({'Type': const PdfName('Catalog'), 'Pages': pages})),
      );
      expect(pdf.pages, hasLength(1));
      expect((pdf.pages.single.width, pdf.pages.single.height), (100, 200));
    });

    /// A PDF whose page tree is [kids] of one page, saying it has [count].
    Uint8List tree(int kids, int count, {PdfDictMap more = const {}}) {
      final out = PdfDocumentWriter();
      final pages = out.reserve();
      final page = out.add({
        'Type': const PdfName('Page'),
        'Parent': pages,
        'MediaBox': [0, 0, 200, 100],
        ...more,
      });
      out.set(pages, {
        'Type': const PdfName('Pages'),
        'Kids': [for (var i = 0; i < kids; i++) page],
        'Count': count,
      });
      return out.save(
        out.add({'Type': const PdfName('Catalog'), 'Pages': pages}),
      );
    }

    test('one page there twice is two pages', () {
      final pdf = PdfReader(tree(2, 2));
      expect(pdf.pages, hasLength(2));
      expect(pdf.notes.lost, 0);
    });

    test('pages that can’t be found are told about', () async {
      final f = source('Broken.pdf', tree(1, 3));
      expect(PdfReader(f.bytes).notes.lost, 2);
      final built = await BuildPdfJob(
        [f],
        const [
          ('New', [PageChoice(0, page: 0)]),
        ],
      ).run(host);
      expect(built.single.warnings, contains(lostPagesWarning));
      final pictures = await PdfToPicturesJob([f], dpi: 72).run(host);
      expect(pictures.single.warnings, contains(lostPagesWarning));
    });

    test('filled-in boxes a phone can’t draw: said, and never lost', () async {
      final boxes = {
        'Annots': [
          {
            'Subtype': const PdfName('Widget'),
            'Rect': [0, 0, 50, 20],
          },
        ],
      };
      final f = source('Form.pdf', tree(1, 1, more: boxes));
      expect(PdfReader(f.bytes).notes.drawnOver, isTrue);
      final links = {
        'Annots': [
          {
            'Subtype': const PdfName('Link'),
            'Rect': [0, 0, 50, 20],
          },
        ],
      };
      expect(PdfReader(tree(1, 1, more: links)).notes.drawnOver, isFalse);
      for (final (draws, said) in [(true, isEmpty), (false, isNotEmpty)]) {
        final made = await PdfToPicturesJob(
          [f],
          dpi: 72,
          drawsForms: draws,
        ).run(host);
        expect(made.single.warnings, said);
      }
      final small = (await ShrinkJob([f], 50, drawsForms: false).run(host))
          .single;
      expect(small.warnings.join(), contains('on a computer'));
      expect(small.warnings.join(), isNot(contains('text is a picture now')));
    });

    test('rebuilt from nothing, what was saved last wins', () {
      final first = latin1.decode(tree(1, 1));
      final body = first.substring(0, first.lastIndexOf('xref'));
      final number = RegExp(r'(\d+) 0 obj\s*<<[^>]*/MediaBox')
          .firstMatch(first)!
          .group(1);
      final both =
          '$body\n$number 0 obj\n<</Type/Page'
          '/MediaBox[0 0 500 400]>>\nendobj\n';
      final pdf = PdfReader(Uint8List.fromList(latin1.encode(both)));
      expect(pdf.pages.single.width, 500);
    });

    test('small numbers keep what they say', () {
      final out = pdfDebug({'M': 0.00048828, 'W': 123.456789, 'I': 5.0});
      expect(out, contains('0.00048828'));
      expect(out, contains('123.456789'));
      expect(out, contains('/I 5'));
    });
  });

  group('pages', () {
    test('merge, reorder, turn and leave out', () async {
      final a = PdfReader(await textPdf(3, word: 'Statement'));
      final b = PdfReader(await textPdf(2, word: 'Letter'));
      final made = PdfReader(
        buildPdf([
          PdfPageSource(b, 1),
          PdfPageSource(a, 2, turn: 90),
          PdfPageSource(a, 0),
        ]),
      );
      expect(made.pages, hasLength(3));
      expect(textOf(made, 0), contains('Letter2'));
      expect(textOf(made, 1), contains('Statement3'));
      expect(made.pages[1].rotate, 90);
      expect(textOf(made, 2), contains('Statement1'));
      // The pages left out aren't in the file.
      expect(made.data.length, lessThan(a.data.length + b.data.length));
    });

    test('the packed way of writing reads the same', () async {
      final a = PdfReader(await textPdf(4));
      final small = rewritePdf(a);
      final again = PdfReader(small);
      expect(again.pages, hasLength(4));
      expect(textOf(again, 3), contains('Page4'));
      // And rebuilt from nothing when its table is broken.
      final text = latin1.decode(small);
      final broken = Uint8List.fromList(
        latin1.encode(text.substring(0, text.lastIndexOf('startxref'))),
      );
      expect(PdfReader(broken).pages, hasLength(4));
    });

    test('links between pages come along; to pages left out they go', () {
      final out = PdfDocumentWriter();
      final pages = out.reserve();
      final one = out.reserve(), two = out.reserve(), three = out.reserve();
      PdfDictMap page(List<Object?> annots) => {
        'Type': const PdfName('Page'),
        'Parent': pages,
        'MediaBox': [0, 0, 200, 100],
        'Annots': annots,
      };
      PdfDictMap link(Object? to) => {
        'Subtype': const PdfName('Link'),
        'Rect': [0, 0, 9, 9],
        'Dest': to,
      };
      out
        ..set(
          one,
          page([
            link([two, const PdfName('Fit')]),
            link([three, const PdfName('Fit')]),
            link(PdfText.of('chapter')),
          ]),
        )
        ..set(two, page(const []))
        ..set(three, page(const []))
        ..set(pages, {
          'Type': const PdfName('Pages'),
          'Kids': [one, two, three],
        });
      final pdf = PdfReader(
        out.save(
          out.add({
            'Type': const PdfName('Catalog'),
            'Pages': pages,
            'Names': {
              'Dests': {
                'Names': [
                  PdfText.of('chapter'),
                  [two, const PdfName('Fit')],
                ],
              },
            },
          }),
        ),
      );
      final made = PdfReader(
        buildPdf([PdfPageSource(pdf, 1), PdfPageSource(pdf, 0)]),
      );
      final annots = made.resolve(made.pages[1].dict['Annots'])! as List;
      expect(annots, hasLength(2));
      for (final a in annots) {
        expect((made.dictOf(a)!['Dest']! as List).first, made.pages[0].ref);
      }
    });
  });

  group('pictures', () {
    test('a JPEG written here is read back close to the same', () async {
      for (final gray in [false, true]) {
        for (final q in [60, 95]) {
          final p = photo(301, 207, gray: gray);
          final jpeg = encodeJpeg(p, quality: q, gray: gray, dpi: 300);
          final facts = JpegFacts.read(jpeg)!;
          expect((facts.width, facts.height), (301, 207));
          expect(facts.channels, gray ? 1 : 3);
          final back = await host.decode(jpeg);
          expect((back.width, back.height), (301, 207));
          expect(difference(p, back), lessThan(q > 90 ? 3 : 7));
        }
      }
    });

    test('a PNG written here is read back exactly', () async {
      final p = photo(64, 41);
      final back = await host.decode(encodePng(p, dpi: 300));
      expect(back.rgba, p.rgba);
      final g = photo(64, 41, gray: true);
      expect((await host.decode(encodePng(g))).rgba, g.rgba);
      p.rgba[3] = 0;
      final clear = await host.decode(encodePng(p, alpha: true));
      expect(clear.rgba[3], 0);
      expect(clear.seeThrough, isTrue);
    });

    test('turning and resizing', () {
      final p = Pixels(
        3,
        2,
        Uint8List.fromList([
          for (var i = 0; i < 6; i++) ...[i * 40, 0, 0, 255], //
        ]),
      );
      List<int> reds(Pixels x) => [
        for (var i = 0; i < x.rgba.length; i += 4) x.rgba[i] ~/ 40,
      ];
      expect(reds(p.turned(90)), [3, 0, 4, 1, 5, 2]);
      expect(reds(p.turned(180)), [5, 4, 3, 2, 1, 0]);
      expect(reds(p.turned(270)), [2, 5, 1, 4, 0, 3]);
      final big = photo(400, 300);
      final small = big.resized(200, 150);
      expect((small.width, small.height), (200, 150));
      // One colour stays that colour, to the edges.
      final flat = Pixels(
        50,
        50,
        Uint8List(50 * 50 * 4)..fillRange(0, 10000, 90),
      )..onWhite();
      final same = flat.resized(33, 71);
      expect(same.rgba[0], flat.rgba[0]);
      expect(same.rgba[same.rgba.length - 2], flat.rgba[0]);
      // Outside the picture is white.
      final wide = flat.resized(100, 50, left: -25, fromW: 100);
      expect(wide.rgba[0], 255);
      expect(wide.rgba[50 * 4], flat.rgba[0]);
    });

    test('see-through stays see-through when resized', () {
      final d = Uint8List(40 * 40 * 4);
      for (var y = 0; y < 40; y++) {
        for (var x = 0; x < 40; x++) {
          final o = (y * 40 + x) * 4;
          // Red, and a hidden green where nothing shows.
          final solid = x < 20;
          d[o + (solid ? 0 : 1)] = 255;
          d[o + 3] = solid ? 255 : 0;
        }
      }
      final s = Pixels(40, 40, d).resizedClear(10, 10).rgba;
      expect(s.sublist(4, 8), [255, 0, 0, 255]);
      expect(s[9 * 4 + 3], 0);
      for (var i = 0; i < s.length; i += 4) {
        if (s[i + 3] > 0) expect(s[i + 1], 0, reason: 'green came through');
      }
    });

    test('how it was held is read, and the place it was taken goes', () async {
      final plain = encodeJpeg(photo(80, 60), quality: 90);
      final held = withExif(plain, orientation: 6, place: 'GPS-SECRET');
      expect(JpegFacts.read(held)!.turn, 90);
      expect(latin1.decode(held), contains('GPS-SECRET'));
      final clean = JpegFacts.stripped(held);
      expect(latin1.decode(clean), isNot(contains('GPS-SECRET')));
      expect((await host.decode(clean)).width, 80);
      // Reading it with the system turns it the right way up.
      final up = await host.decode(held);
      expect((up.width, up.height), (60, 80));
      // Something glued on after the picture goes too.
      final film = Uint8List.fromList([...held, ...utf8.encode('FILM')]);
      expect(JpegFacts.stripped(film), clean);
    });

    test('what a file is, from its insides', () {
      expect(kindOfFile(encodePng(photo(4, 4)), 'x.jpg'), FileKind.png);
      expect(
        kindOfFile(zipOf([('a.txt', Uint8List(3))]), 'letter.docx'),
        FileKind.word,
      );
      expect(
        kindOfFile(
          Uint8List.fromList([0xd0, 0xcf, 0x11, 0xe0, 0, 0]),
          'old.DOC',
        ),
        FileKind.oldWord,
      );
      expect(
        kindOfFile(Uint8List.fromList(utf8.encode('hello')), 'a.txt'),
        FileKind.other,
      );
    });
  });

  group('jobs', () {
    test('photos to one PDF', () async {
      final shot = withExif(
        encodeJpeg(photo(640, 480), quality: 85),
        orientation: 6,
      );
      for (final full in [true, false]) {
        final made = await BuildPdfJob(
          [source('a.jpg', shot), source('b.png', encodePng(photo(300, 200)))],
          const [
            ('Scans', [PageChoice(0), PageChoice(1), PageChoice(1, turn: 90)]),
          ],
          fullQuality: full,
          margin: 20,
        ).run(host);
        expect(made.single.name, 'Scans.pdf');
        final pdf = PdfReader(made.single.bytes);
        // Held upright: a portrait page. The wide picture: a wide page.
        expect(pdf.pages[0].height, greaterThan(pdf.pages[0].width));
        expect(pdf.pages[1].width, greaterThan(pdf.pages[1].height));
        expect(pdf.pages[2].height, greaterThan(pdf.pages[2].width));
        expect(latin1.decode(made.single.bytes), isNot(contains('Exif')));
      }
    });

    test('more than fits in memory is stopped, with what to do', () async {
      final pdf = source('Long.pdf', await textPdf(2));
      final shots = [
        for (final n in ['a', 'b'])
          source('$n.jpg', encodeJpeg(photo(300, 200))),
      ];
      for (final job in <ConvertJob>[
        BuildPdfJob(
          [pdf],
          const [
            ('One', [PageChoice(0, page: 0)]),
            ('Two', [PageChoice(0, page: 1)]),
          ],
          room: 900,
        ),
        PictureJob(shots, png: true, room: 900),
      ]) {
        await expectLater(
          job.run(host),
          throwsA(
            isA<ConverterProblem>().having(
              (e) => '$e',
              'words',
              contains('fits in memory'),
            ),
          ),
        );
      }
    });

    test('a photo already small enough is left alone', () async {
      final f = source('a.png', encodePng(photo(300, 200)));
      final made = (await ShrinkJob([f], 5000000).run(host)).single;
      expect(made.bytes, f.bytes);
      expect(made.notes.single, contains('nothing was changed'));
      // One from a phone: still the right way up, without the place.
      final plain = encodeJpeg(photo(90, 60));
      final held = source(
        'b.jpg',
        withExif(plain, orientation: 6, place: 'Home'),
      );
      final kept = (await ShrinkJob([held], 5000000).run(host)).single;
      expect(latin1.decode(kept.bytes), isNot(contains('Home')));
      expect(JpegFacts.read(kept.bytes)!.turn, 90);
      final up = await host.decode(kept.bytes);
      expect((up.width, up.height), (60, 90));
      expect((kept.width, kept.height), (60, 90));
      expect(JpegFacts.stripped(kept.bytes), JpegFacts.stripped(plain));
    });

    test('two files of one name in a ZIP are both kept', () {
      final one = Uint8List.fromList([1]);
      final zip = latin1.decode(
        zipOf([('Scan.jpg', one), ('scan.jpg', one), ('Scan.jpg', one)]),
      );
      expect(zip, contains('scan (2).jpg'));
      expect(zip, contains('Scan (3).jpg'));
    });

    test('a saved file always gets its ending', () {
      expect(withEnding(r'C:\x\Offer Mr. Ellis', 'pdf'), endsWith('Ellis.pdf'));
      expect(withEnding(r'C:\x\Offer.PDF', 'pdf'), endsWith('Offer.PDF'));
      expect(withEnding(r'C:\x\Offer 1.2', 'jpg'), endsWith('1.2.jpg'));
    });

    test('splitting gives a file for each part', () async {
      final f = source('Bank statement.pdf', await textPdf(5));
      final made = await BuildPdfJob(
        [f],
        const [
          ('First', [PageChoice(0, page: 0), PageChoice(0, page: 1)]),
          ('Rest', [PageChoice(0, page: 4)]),
        ],
      ).run(host);
      expect([for (final m in made) m.pages], [2, 1]);
      expect(textOf(PdfReader(made.last.bytes), 0), contains('Page5'));
    });

    test('a PDF full of photos is shrunk; its text stays text', () async {
      final f = source(
        'Bank statement.pdf',
        await textPdf(
          3,
          photo: encodeJpeg(photo(1600, 1200, noise: 30), quality: 95),
        ),
      );
      expect(f.bytes.length, greaterThan(400000));
      final limit = f.bytes.length ~/ 5;
      final made = (await ShrinkJob([f], limit).run(host)).single;
      expect(made.bytes.length, lessThanOrEqualTo(limit));
      expect(made.warnings, isEmpty);
      expect(made.notes.single, contains('Text is untouched'));
      expect(textOf(PdfReader(made.bytes), 2), contains('Page3'));
    });

    test('text only becomes a picture when nothing else is enough, and '
        'it says so', () async {
      // Different noise on each page, drawn as pictures of 2 colours, can't
      // be made smaller: only drawing the pages can.
      final f = source('Forms.pdf', stubbornPdf(3));
      final limit = f.bytes.length ~/ 3;
      final kept = (await ShrinkJob([f], limit, flatten: false).run(host))
          .single;
      expect(kept.warnings.single, contains('couldn’t be made smaller'));
      final made = (await ShrinkJob([f], limit).run(host)).single;
      expect(made.bytes.length, lessThanOrEqualTo(limit));
      expect(made.warnings.single, contains('text is a picture now'));
      expect(PdfReader(made.bytes).pages, hasLength(3));
      // Impossible: the smallest there is, and that it's too big.
      final no = (await ShrinkJob([f], 900).run(host)).single;
      expect(no.warnings.first, contains('over 900 B'));
    });

    test('photos are made to fit a limit', () async {
      final f = source(
        'IMG_1.jpg',
        encodeJpeg(photo(1800, 1200, noise: 40), quality: 96),
      );
      final made = (await ShrinkJob([f], 150000).run(host)).single;
      expect(made.bytes.length, lessThanOrEqualTo(150000));
      expect(made.bytes.length, greaterThan(90000));
      expect(made.name, 'IMG_1 (small).jpg');
      final small = (await ShrinkJob([
        source('a.jpg', withExif(encodeJpeg(photo(90, 60)), place: 'Home')),
      ], 150000).run(host)).single;
      expect(latin1.decode(small.bytes), isNot(contains('Home')));
    });

    test('PDF pages as pictures', () async {
      final f = source('Offer.pdf', await textPdf(12));
      final made = await PdfToPicturesJob([f], png: true, dpi: 72).run(host);
      expect(made, hasLength(12));
      expect(made.first.name, 'Offer - page 01.png');
      expect(made.first.width, 595);
      final some = await PdfToPicturesJob([f], only: const [3]).run(host);
      expect(some.single.name, 'Offer - page 04.jpg');
      expect(
        PdfToPicturesJob([f], png: true, room: 500).run(host),
        throwsA(isA<ConverterProblem>()),
      );
    });

    test('exact sizes for portals, cut or whole', () async {
      final f = source('me.jpg', encodeJpeg(photo(900, 1200), quality: 90));
      final passport = photoSizes.first;
      final made = (await PictureJob(
        [f],
        exact: (passport.width, passport.height),
        dpi: 300,
        limit: 60000,
      ).run(host)).single;
      expect((made.width, made.height), (413, 531));
      expect(made.bytes.length, lessThanOrEqualTo(60000));
      final back = await host.decode(made.bytes);
      expect((back.width, back.height), (413, 531));
      final whole = (await PictureJob(
        [f],
        exact: (600, 600),
        whole: true,
        png: true,
      ).run(host)).single;
      final w = await host.decode(whole.bytes);
      expect(w.rgba.sublist(0, 3), [255, 255, 255]);
      // The part kept follows the crop.
      expect(
        const PictureCrop(x: 0, y: 1, zoom: 2).part(1000, 1000, 100, 100),
        (0.0, 500.0, 500.0, 500.0),
      );
    });
  });

  group('running', () {
    final f = source('a.png', encodePng(photo(300, 200)));
    for (final (name, start) in [
      ('in an isolate', io_runner.startConvert),
      ('in turns', web_runner.startConvert),
    ]) {
      test('$name: progress and an answer', () async {
        final said = <double>[];
        final run = start(
          PictureJob([f, f], longSide: 100),
          host,
          onProgress: (d, _) => said.add(d),
        );
        final files = await (run as dynamic).result as List<ConvertedFile>;
        expect(files.map((f) => f.width), [100, 100]);
        expect(said, isNotEmpty);
      });
      test('$name: a damaged file is a message', () async {
        final bad = SourceFile('x.pdf', Uint8List(40), FileKind.pdf);
        final run = start(ShrinkJob([bad], 10), host);
        await expectLater(
          (run as dynamic).result as Future<List<ConvertedFile>>,
          throwsA(isA<ConverterProblem>()),
        );
      });
    }
    test('Cancel stops it', () async {
      final run = io_runner.startConvert(
        PictureJob([for (var i = 0; i < 50; i++) f]),
        host,
      );
      final ended = expectLater(
        run.result,
        throwsA(isA<io_runner.ConvertCancelled>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      run.cancel();
      await ended;
      final other = web_runner.startConvert(PictureJob([f, f, f]), host);
      final over = expectLater(
        other.result,
        throwsA(isA<web_runner.ConvertCancelled>()),
      );
      other.cancel();
      await over;
    });
  });
}
