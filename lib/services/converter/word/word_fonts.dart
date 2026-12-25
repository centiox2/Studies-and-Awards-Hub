import 'dart:typed_data';

import 'installed_fonts.dart';
import 'ttf.dart';

/// Thrown when a document turns out to need one of the app's own fonts that
/// isn't loaded yet: the caller loads it and starts that step again.
class FontWanted implements Exception {
  const FontWanted(this.name);
  final String name;
}

/// A font in one style, and the letters of it that are used.
class Face {
  Face(this.ttf, {this.fakeBold = false, this.fakeItalic = false});
  final Ttf ttf;

  /// The font has no such style: drawn thicker or slanted.
  final bool fakeBold;
  final bool fakeItalic;

  /// Glyph to what it stands for.
  final used = <int, String>{};
}

/// Finds a font for each name a document uses.
class WordFonts {
  /// The app's own fonts loaded so far, by name.
  final loaded = <String, Uint8List>{};
  final _installed = InstalledFonts();
  final _faces = <String, Face?>{};
  final _read = <InstalledFont, Ttf?>{};

  /// Fonts that aren't here and whose stand-in has other widths.
  final missing = <String>{};

  /// Made by others to the same widths, letter for letter.
  static const _same = {
    'calibri': 'Carlito',
    'cambria': 'Caladea',
    'cambria math': 'Caladea',
    'arial': 'LiberationSans',
    'helvetica': 'LiberationSans',
    'times new roman': 'LiberationSerif',
    'times': 'LiberationSerif',
    'tms rmn': 'LiberationSerif',
    'courier new': 'LiberationMono',
    'courier': 'LiberationMono',
    'carlito': 'Carlito',
    'caladea': 'Caladea',
    'liberation sans': 'LiberationSans',
    'liberation serif': 'LiberationSerif',
    'liberation mono': 'LiberationMono',
    'symbol': 'LiberationSerif',
    'wingdings': 'LiberationSans',
  };

  static const _serif = [
    'georgia', 'garamond', 'antiqua', 'palatino', 'century', 'bookman', //
    'baskerville', 'bodoni', 'roman', 'serif', 'constantia', 'didot', 'song',
    'mincho', 'ming',
  ];
  static const _mono = ['consolas', 'mono', 'lucida console', 'courier'];
  static const _narrow = ['calibri', 'aptos', 'candara', 'corbel', 'segoe'];

  Face face(String family, {bool bold = false, bool italic = false}) {
    final key = '${family.toLowerCase()}|$bold|$italic';
    final done = _faces[key];
    if (done != null) return done;
    final made = _find(family, bold, italic) ?? _standIn(family, bold, italic);
    return _faces[key] = made;
  }

  /// [family] if this device has it.
  Face? installed(String family, {bool bold = false, bool italic = false}) =>
      _faces.putIfAbsent(
        '${family.toLowerCase()}|$bold|$italic|own',
        () => _find(family, bold, italic),
      );

  /// Only the file of the style that fits best is read.
  Face? _find(String family, bool bold, bool italic) {
    int off(InstalledFont t) =>
        (t.bold == bold ? 0 : 2) +
        (t.italic == italic ? 0 : 1) +
        (!bold && t.weight != 400 ? 1 : 0);
    final all = [..._installed.find(family)];
    while (all.isNotEmpty) {
      final best = all.reduce((a, b) => off(b) < off(a) ? b : a);
      final ttf = _read.putIfAbsent(best, () {
        final bytes = best.read();
        return bytes == null ? null : Ttf.read(bytes, index: best.index);
      });
      if (ttf != null) {
        return Face(
          ttf,
          fakeBold: bold && !ttf.bold,
          fakeItalic: italic && !ttf.italic,
        );
      }
      // Damaged, or its maker doesn't allow it in documents.
      all.remove(best);
    }
    return null;
  }

  Face _standIn(String family, bool bold, bool italic) {
    final name = family.toLowerCase();
    var file = _same[name];
    if (file == null) {
      missing.add(family);
      file = _mono.any(name.contains)
          ? 'LiberationMono'
          : name.contains('sans')
          ? 'LiberationSans'
          : _serif.any(name.contains)
          ? 'LiberationSerif'
          : _narrow.any(name.contains)
          ? 'Carlito'
          : 'LiberationSans';
    }
    return own(file, bold: bold, italic: italic);
  }

  Face own(String file, {bool bold = false, bool italic = false}) {
    final style = bold
        ? (italic ? 'BoldItalic' : 'Bold')
        : (italic ? 'Italic' : 'Regular');
    return _faces['own|$file-$style'] ??= Face(
      Ttf.read(loaded['$file-$style'] ?? (throw FontWanted('$file-$style')))!,
    );
  }

  /// A font that has [char], when the text's own doesn't: the app's first,
  /// then those with many alphabets.
  Face? having(int char, {bool bold = false, bool italic = false}) {
    for (final f in const ['LiberationSans', 'LiberationSerif', 'Carlito']) {
      if ((_ownLetters(f)?.glyph(char) ?? 0) == 0) continue;
      final face = own(f, bold: bold, italic: italic);
      return face.ttf.glyph(char) != 0 ? face : own(f);
    }
    for (final f in const [
      'Segoe UI', 'Segoe UI Symbol', 'Cambria Math', 'Microsoft YaHei', //
      'SimSun', 'Malgun Gothic', 'Yu Gothic', 'MS Gothic',
      'Microsoft JhengHei',
    ]) {
      final letters = _letters.putIfAbsent(f, () {
        final all = _installed.find(f);
        final plain = all.where((t) => !t.bold && !t.italic && t.weight == 400);
        return (plain.firstOrNull ?? all.firstOrNull)?.letters();
      });
      if ((letters?.glyph(char) ?? 0) == 0) continue;
      for (final face in [
        installed(f, bold: bold, italic: italic),
        installed(f),
      ]) {
        if (face != null && face.ttf.glyph(char) != 0) return face;
      }
    }
    return null;
  }

  /// Which letters fonts have, kept without the fonts themselves: only one
  /// that has the letter looked for is read whole.
  final _letters = <String, CharMap?>{};

  CharMap? _ownLetters(String file) => _letters.putIfAbsent(file, () {
    final name = '$file-Regular';
    final open = _faces['own|$name'];
    if (open != null) return open.ttf.letters;
    return CharMap.of(loaded.remove(name) ?? (throw FontWanted(name)));
  });

  Iterable<Face> get used =>
      {..._faces.values.whereType<Face>()}.where((f) => f.used.isNotEmpty);
}
