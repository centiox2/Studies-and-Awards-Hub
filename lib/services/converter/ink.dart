import 'dart:math' as math;

import 'convert_host.dart';
import 'converter_problem.dart';
import 'word/word_fonts.dart';
import 'word/word_model.dart';
import 'word/word_ops.dart';
import 'word/word_text.dart';

/// A line of writing: how it looks, and how wide it came out.
class InkLine {
  const InkLine(this.chunks, this.width);
  final List<Chunk> chunks;
  final double width;

  /// Written with its foot on [y], from [x].
  List<Op> at(double x, double y, {int color = 0}) {
    final out = <Op>[];
    for (final c in chunks) {
      if (c.picture case final p?) {
        out.add(WordPictureOp(x, y, p, c.size, c.text));
      } else if (c.sign case final s?) {
        out.add(SignOp(x, y, s, c.size, color));
      } else if (c.face case final f?) {
        out.add(TextOp(x, y, f, c.size, c.glyphs, c.widths, c.text, color));
      }
      x += c.width;
    }
    return out;
  }
}

/// Writes text on pages outside a Word document: numbers, stamps, answers
/// on a form, cells of a sheet.
class Ink {
  Ink(this.host);

  final ConvertHost host;
  final fonts = WordFonts();
  late final _shaper = Shaper(fonts);

  /// Runs [draw] until every font and letter it needs is here. It may run a
  /// few times, so it has to start from nothing each time.
  Future<T> ready<T>(T Function() draw) async {
    for (var round = 0; round < 60; round++) {
      final T made;
      try {
        made = draw();
      } on FontWanted catch (e) {
        fonts.loaded[e.name] = await host.font(e.name);
        continue;
      }
      final asked = [
        for (final MapEntry(:key, :value) in _shaper.pictures.entries)
          if (value == null) key,
      ];
      if (asked.isEmpty) return made;
      if (_shaper.pictures.length > 4000) {
        throw const ConverterProblem(
          'This is mostly in an alphabet that can’t be written here.',
        );
      }
      for (final key in asked) {
        final bar = key.indexOf('|'), next = key.indexOf('|', bar + 1);
        final ink = int.parse(key.substring(bar + 1, next));
        final (px, w, up, down) = await host.words(
          key.substring(next + 1),
          bold: key.substring(0, bar).contains('b'),
          italic: key.substring(0, bar).contains('i'),
          color: ink,
        );
        _shaper.pictures[key] = WordPicture(
          px,
          ink,
          width: w,
          ascent: up,
          descent: down,
        );
      }
    }
    throw const ConverterProblem('The writing on it couldn’t be made.');
  }

  static final _styles = <String, RunStyle>{};

  static RunStyle _style(
    double size,
    bool bold,
    bool italic,
    int color,
    String font,
  ) => _styles.putIfAbsent('$font|$size|$bold|$italic|$color', () {
    if (_styles.length > 500) _styles.clear();
    return RunStyle({
      'font': font,
      'size': size,
      'b': bold,
      'i': italic,
      'color': color,
    });
  });

  /// [text] on one line.
  InkLine line(
    String text,
    double size, {
    bool bold = false,
    bool italic = false,
    int color = 0,
    String font = 'Arial',
  }) {
    final chunks = _shaper.shape(
      text.replaceAll(RegExp(r'[\n\r\t]'), ' '),
      _style(size, bold, italic, color, font),
    );
    return InkLine(chunks, chunks.fold(0, (a, c) => a + c.width));
  }

  /// [text] in lines no wider than [room].
  List<InkLine> lines(
    String text,
    double size,
    double room, {
    bool bold = false,
    bool italic = false,
    int color = 0,
    String font = 'Arial',
    int most = 10000,
  }) {
    final style = _style(size, bold, italic, color, font);
    final out = <InkLine>[];
    for (final part in text.split(RegExp(r'\r\n|\r|\n'))) {
      var chunks = <Chunk>[];
      var width = 0.0, spaces = 0.0;
      var waiting = <Chunk>[];
      void end() {
        out.add(InkLine(chunks, width));
        chunks = [];
        width = spaces = 0;
        waiting = [];
      }

      final toks = _shaper.words(part.replaceAll('\t', '    '), style);
      for (var i = 0; i < toks.length; i++) {
        if (out.length >= most) return out;
        var t = toks[i];
        if (t.kind == TokKind.space) {
          if (chunks.isNotEmpty || i == 0) {
            waiting = [...waiting, ...t.chunks];
            spaces += t.width;
          }
          continue;
        }
        if (t.kind == TokKind.soft) continue;
        if (chunks.isNotEmpty && width + spaces + t.width > room) end();
        while (t.width > room) {
          final cut = _shaper.cut(t, math.max(1, room));
          if (cut == null || cut.$2.chunks.isEmpty) break;
          chunks = [...waiting, ...cut.$1.chunks];
          width = spaces + cut.$1.width;
          end();
          t = cut.$2;
          if (out.length >= most) return out;
        }
        chunks.addAll([...waiting, ...t.chunks]);
        width += spaces + t.width;
        waiting = [];
        spaces = 0;
      }
      out.add(InkLine(chunks, width));
    }
    return out;
  }

  /// Heights of a line over and under where it stands, as parts of the size.
  ({double up, double down}) rise(String font, {bool bold = false}) {
    final t = fonts.face(font, bold: bold).ttf;
    return (up: t.ascent, down: t.descent);
  }
}
