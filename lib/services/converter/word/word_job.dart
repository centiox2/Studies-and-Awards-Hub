import 'dart:typed_data';

import '../convert_host.dart';
import '../converter_jobs.dart';
import '../converter_problem.dart';
import 'word_fonts.dart';
import 'word_layout.dart';
import 'word_model.dart';
import 'word_ops.dart';
import 'word_pdf.dart';
import 'word_reader.dart';
import 'zip_parts.dart';

/// Word files (.docx) made into PDFs, each on its own.
class WordJob extends ConvertJob {
  const WordJob(this.files);

  final List<SourceFile> files;

  @override
  Future<List<ConvertedFile>> run(ConvertHost host) async => [
    for (final (i, f) in files.indexed)
      await _one(
        files.length == 1
            ? host
            : PartHost(host, i / files.length, (i + 1) / files.length, f.name),
        f,
      ),
  ];

  Future<ConvertedFile> _one(ConvertHost host, SourceFile f) async {
    host.progress(.02, 'Reading the document');
    final laid = await layWord(host, f.read());
    final writer = WordPdf(host, laid.zip);
    final name = f.baseName;
    final title = laid.doc.title;
    final bytes = await writer.write(
      laid.pages,
      title: title == null || title.isEmpty ? name : title,
    );
    final missing = laid.missing.toList()..sort();
    return ConvertedFile(
      '$name.pdf',
      bytes,
      pages: laid.pages.length,
      warnings: [
        ...laid.doc.warnings,
        if (missing.isNotEmpty)
          'Not on this device: the ${missing.length == 1 ? 'font' : 'fonts'} '
              '${_list(missing)}. One like it was used, so lines and pages '
              'may end in other places.',
        if (writer.unread > 0)
          writer.unread == 1
              ? 'A picture in it can’t be read here and shows as an empty box.'
              : '${writer.unread} pictures in it can’t be read here and show '
                    'as empty boxes.',
        if (laid.drawnWords)
          'Some letters (such as Arabic, Hindi or emoji) are pictures in the '
              'PDF: they can’t be searched or copied.',
      ],
    );
  }

  static String _list(List<String> names) => names.length > 4
      ? '${names.take(3).join(', ')} and ${names.length - 3} more'
      : names.length == 1
      ? names.single
      : '${names.take(names.length - 1).join(', ')} and ${names.last}';
}

typedef LaidWord = ({
  WordDocument doc,
  List<WordPage> pages,
  ZipParts zip,
  Set<String> missing,
  bool drawnWords,
});

/// Reads [bytes] and lays its pages out.
Future<LaidWord> layWord(ConvertHost host, Uint8List bytes) async {
  if (bytes.length > 4 && bytes[0] == 0xd0 && bytes[1] == 0xcf) {
    throw const ConverterProblem(
      'This Word file has a password. Open it in Word, remove the password '
      '(File › Info › Protect Document) and save a copy first.',
    );
  }
  if (bytes.length > ConverterLimits.wordBytes) {
    throw ConverterLimits.wordTooBig;
  }
  final zip = ZipParts(bytes);
  final doc = WordReader(zip).read();
  final fonts = WordFonts();
  WordLayout start() => WordLayout(
    doc,
    fonts,
    onProgress: (n) => host.progress(
      .15 + .55 * (1 - 1 / (1 + n / 40)),
      n == 1 ? 'Page 1' : 'Page $n',
    ),
  );
  // Only the fonts it uses are loaded.
  Future<void> loading(void Function() step) async {
    while (true) {
      try {
        return step();
      } on FontWanted catch (e) {
        fonts.loaded[e.name] = await host.font(e.name);
      }
    }
  }

  var layout = start();
  await loading(layout.collect);
  var asked = layout.shaper.pictures;
  for (var round = 0; ; round++) {
    if (asked.length > 4000) {
      throw const ConverterProblem(
        'This document is mostly in an alphabet that can’t be converted here.',
      );
    }
    for (final MapEntry(:key, :value) in asked.entries.toList()) {
      if (value != null) continue;
      host.progress(.12, 'Reading the letters');
      final bar = key.indexOf('|'), next = key.indexOf('|', bar + 1);
      final ink = int.parse(key.substring(bar + 1, next));
      final (px, w, up, down) = await host.words(
        key.substring(next + 1),
        bold: key.substring(0, bar).contains('b'),
        italic: key.substring(0, bar).contains('i'),
        color: ink,
      );
      asked[key] = WordPicture(px, ink, width: w, ascent: up, descent: down);
    }
    await loading(() {
      if (layout.pages.isNotEmpty) {
        layout = start()..shaper.pictures.addAll(asked);
      }
      layout.run();
    });
    // Page numbers and the like are only known now: with any that need
    // drawing too, once more.
    asked = layout.shaper.pictures;
    if (round == 3 || !asked.containsValue(null)) break;
  }
  return (
    doc: doc,
    pages: layout.pages,
    zip: zip,
    missing: layout.fonts.missing,
    drawnWords: asked.isNotEmpty,
  );
}
