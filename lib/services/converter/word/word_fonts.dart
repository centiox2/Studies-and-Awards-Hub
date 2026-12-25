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
  final _read = <String, List<Ttf>>{};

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

  Face? _find(String family, bool bold, bool italic) {
    final all = _read.putIfAbsent(
      family.toLowerCase(),
      () => [
        for (final (bytes, index) in _installed.find(family))
          ?Ttf.read(bytes, index: index),
      ],
    );
    if (all.isEmpty) return null;
    int off(Ttf t) =>
        (t.bold == bold ? 0 : 2) +
        (t.italic == italic ? 0 : 1) +
        (!bold && t.weight != 400 ? 1 : 0);
    final best = all.reduce((a, b) => off(b) < off(a) ? b : a);
    return Face(
      best,
      fakeBold: bold && !best.bold,
      fakeItalic: italic && !best.italic,
    );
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

  /// A font that has [char], when [first] doesn't: the look nearest to it
  /// first, then those with many alphabets.
  Face? having(int char, Face first, {bool bold = false, bool italic = false}) {
    for (final f in ['LiberationSans', 'LiberationSerif', 'Carlito']) {
      final face = own(f, bold: bold, italic: italic);
      if (face.ttf.glyph(char) != 0) return face;
    }
    for (final f in const [
      'Segoe UI', 'Segoe UI Symbol', 'Cambria Math', 'Microsoft YaHei', //
      'SimSun', 'Malgun Gothic', 'Yu Gothic', 'MS Gothic',
      'Microsoft JhengHei',
    ]) {
      final face = installed(f, bold: bold, italic: italic);
      if (face != null && face.ttf.glyph(char) != 0) return face;
    }
    return null;
  }

  Iterable<Face> get used =>
      {..._faces.values.whereType<Face>()}.where((f) => f.used.isNotEmpty);
}
