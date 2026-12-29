import 'dart:math' as math;
import 'dart:typed_data';

import '../convert_host.dart';
import '../converter_problem.dart';
import '../deflate.dart';
import '../jpeg.dart';
import '../pdf_objects.dart';
import 'word_fonts.dart';
import 'word_ops.dart';
import 'zip_parts.dart' show PartSource;

/// Writes laid out pages as a PDF: real text in small copies of its fonts,
/// pictures, links.
class WordPdf {
  /// Writes into [into], or a new file of its own.
  WordPdf(this.host, this.parts, {PdfDocumentWriter? into})
    : _out = into ?? PdfDocumentWriter();

  final ConvertHost host;
  final PartSource parts;
  final PdfDocumentWriter _out;
  final _fonts = <Face, (String, PdfRef)>{};
  final _pictures = <String, (String, PdfRef)?>{};
  final _signs = <WordPicture, (String, PdfRef)>{};

  /// Pictures nothing here can read ("a Windows drawing").
  int unread = 0;

  Future<Uint8List> write(List<WordPage> pages, {String? title}) async {
    final tree = _out.reserve();
    final refs = [for (final _ in pages) _out.reserve()];
    final places = <String, List<Object?>>{};
    void find(Iterable<Op> ops, int page) {
      for (final o in ops) {
        if (o is MarkOp) {
          places.putIfAbsent(
            o.name.toLowerCase(),
            () => [
              refs[page],
              const PdfName('XYZ'),
              math.max(0, o.x - 10),
              pages[page].height - o.y,
              0,
            ],
          );
        }
      }
    }

    for (final (i, p) in pages.indexed) {
      find(p.all, i);
    }
    await _addPictures(pages.map((p) => p.all));
    for (final (i, p) in pages.indexed) {
      if (i % 20 == 0) {
        host.progress(.8 + .15 * i / pages.length, 'Writing the PDF');
      }
      final b = StringBuffer();
      final links = <Object?>[];
      _ops(p.all, b, p.height, links, places);
      final content = Uint8List.fromList('$b'.codeUnits);
      _out.set(refs[i], {
        'Type': const PdfName('Page'),
        'Parent': tree,
        'MediaBox': [0, 0, p.width, p.height],
        'Resources': _resources,
        'Contents': _out.add(PdfStreamObject.packed({}, content)),
        if (links.isNotEmpty) 'Annots': links,
      });
    }
    _out.set(tree, {
      'Type': const PdfName('Pages'),
      'Kids': refs,
      'Count': refs.length,
    });
    finish();
    final info = _out.add({
      'Producer': PdfText.of('S&A Hub'),
      if (title != null && title.isNotEmpty) 'Title': PdfText.of(title),
    });
    return _out.save(
      _out.add({'Type': const PdfName('Catalog'), 'Pages': tree}),
      info: info,
      compact: true,
    );
  }

  Future<void> _addPictures(Iterable<Iterable<Op>> pages) async {
    // How big each picture is shown, so it isn't kept far bigger.
    final sizes = <String, double>{};
    void measure(Iterable<Op> ops) {
      for (final o in ops) {
        if (o is PictureOp) {
          final [l, t, r, b] = o.crop;
          sizes[o.part] = [
            sizes[o.part] ?? 0,
            o.width / math.max(.05, 1 - l - r),
            o.height / math.max(.05, 1 - t - b),
          ].reduce(math.max);
        } else if (o is TurnOp) {
          measure(o.ops);
        } else if (o is FadeOp) {
          measure(o.ops);
        }
      }
    }

    pages.forEach(measure);
    for (final MapEntry(key: part, value: long) in sizes.entries) {
      host.progress(.75, 'Adding pictures');
      if (_pictures.containsKey(part)) continue;
      _pictures[part] = await _picture(part, long);
      parts.forget(part);
    }
  }

  /// [ops] as one drawing of [width] x [height], to lay over a page of
  /// another file. [finish] follows the last one.
  Future<PdfRef> drawing(List<Op> ops, double width, double height) async {
    await _addPictures([ops]);
    final b = StringBuffer();
    _ops(ops, b, height, [], const {});
    return _out.add(
      PdfStreamObject.packed({
        'Type': const PdfName('XObject'),
        'Subtype': const PdfName('Form'),
        'BBox': [0, 0, width, height],
        'Resources': _resources,
      }, Uint8List.fromList('$b'.codeUnits)),
    );
  }

  /// Writes the fonts the pages or drawings use.
  void finish() {
    for (final MapEntry(key: face, value: (_, ref)) in _fonts.entries) {
      _font(face, ref);
    }
    _out.set(_resources, {
      'Font': {for (final (name, ref) in _fonts.values) name: ref},
      'XObject': {
        for (final p in _pictures.values)
          if (p != null) p.$1: p.$2,
        for (final (name, ref) in _signs.values) name: ref,
      },
      if (_fades.isNotEmpty)
        'ExtGState': {
          for (final MapEntry(key: solid, value: name) in _fades.entries)
            name: {'ca': solid, 'CA': solid},
        },
    });
  }

  final _fades = <double, String>{};
  late final PdfRef _resources = _out.reserve();

  static String _n(num v) => PdfOut.number(v);

  static String _rgb(int c, String op) =>
      '${_n((c >> 16 & 255) / 255)} ${_n((c >> 8 & 255) / 255)} '
      '${_n((c & 255) / 255)} $op\n';

  void _ops(
    Iterable<Op> ops,
    StringBuffer b,
    double h,
    List<Object?> links,
    Map<String, List<Object?>> places,
  ) {
    for (final o in ops) {
      switch (o) {
        case TextOp():
          _text(o, b, h);
        case FillOp():
          b
            ..write(_rgb(o.color, 'rg'))
            ..write(
              '${_n(o.x)} ${_n(h - o.y - o.height)} ${_n(o.width)} '
              '${_n(o.height)} re f\n',
            );
        case LineOp():
          _line(o, b, h);
        case PictureOp():
          final p = _pictures[o.part];
          if (p == null) {
            b.write(
              'q .5 w [3 2] 0 d ${_rgb(0xb0b0b0, 'RG')}'
              '${_n(o.x)} ${_n(h - o.y - o.height)} ${_n(o.width)} '
              '${_n(o.height)} re S Q\n',
            );
            break;
          }
          final [cl, ct, cr, cb] = o.crop;
          final w = o.width / math.max(.01, 1 - cl - cr);
          final t = o.height / math.max(.01, 1 - ct - cb);
          b.write('q ');
          if (o.crop.any((c) => c > 0)) {
            b.write(
              '${_n(o.x)} ${_n(h - o.y - o.height)} ${_n(o.width)} '
              '${_n(o.height)} re W n ',
            );
          }
          final left = o.x - (o.flipX ? cr : cl) * w;
          final foot = h - o.y - o.height - (o.flipY ? ct : cb) * t;
          b.write(
            '${_n(o.flipX ? -w : w)} 0 0 ${_n(o.flipY ? -t : t)} '
            '${_n(o.flipX ? left + w : left)} '
            '${_n(o.flipY ? foot + t : foot)} cm /${p.$1} Do Q\n',
          );
        case WordPictureOp():
          final name = _signs.putIfAbsent(
            o.picture,
            () => ('W${_signs.length}', _wordPicture(o.picture)),
          );
          final tall = (o.picture.ascent + o.picture.descent) * o.size;
          b.write(
            'q ${_n(o.picture.width * o.size)} 0 0 ${_n(tall)} ${_n(o.x)} '
            '${_n(h - o.y - o.picture.descent * o.size)} cm '
            '/${name.$1} Do Q\n',
          );
        case SignOp():
          _sign(o, b, h);
        case ShapeOp():
          _shape(o, b, h);
        case TurnOp():
          // Turned about its own middle, clockwise.
          final a = -o.degrees * math.pi / 180;
          final c = math.cos(a), s = math.sin(a);
          b.write(
            'q ${_n(c)} ${_n(s)} ${_n(-s)} ${_n(c)} ${_n(o.x)} '
            '${_n(h - o.y)} cm\n',
          );
          _ops(
            o.ops.where((x) => x is! LinkOp && x is! MarkOp),
            b,
            0,
            links,
            places,
          );
          b.write('Q\n');
        case FadeOp():
          final name = _fades.putIfAbsent(o.solid, () => 'G${_fades.length}');
          b.write('q /$name gs\n');
          _ops(o.ops, b, h, links, places);
          b.write('Q\n');
        case MarkOp():
          break;
        case LinkOp():
          final Map<String, Object?> what;
          if (o.to.startsWith('#')) {
            final to = places[o.to.substring(1).toLowerCase()];
            if (to == null) break;
            what = {'Dest': to};
          } else {
            final uri = o.to.trim();
            // Only what a reader expects behind a link.
            if (!RegExp(
              '^(https?|mailto|tel):',
              caseSensitive: false,
            ).hasMatch(uri)) {
              break;
            }
            what = {
              'A': {
                'S': const PdfName('URI'),
                'URI': PdfText.of(_address(uri)),
              },
            };
          }
          links.add({
            'Type': const PdfName('Annot'),
            'Subtype': const PdfName('Link'),
            'Rect': [o.x, h - o.y - o.height, o.x + o.width, h - o.y],
            'Border': [0, 0, 0],
            ...what,
          });
      }
    }
  }

  /// PDF links are plain letters: others are written the way browsers do.
  static String _address(String uri) =>
      uri.runes.every((c) => c > 32 && c < 127) ? uri : Uri.encodeFull(uri);

  void _text(TextOp o, StringBuffer b, double h) {
    if (o.glyphs.isEmpty) return;
    final (name, _) = _fonts.putIfAbsent(
      o.face,
      () => ('F${_fonts.length}', _out.reserve()),
    );
    b
      ..write('BT ')
      ..write(_rgb(o.color, 'rg'));
    if (o.face.fakeBold && !o.hidden) {
      b
        ..write(_rgb(o.color, 'RG'))
        ..write('2 Tr ${_n(o.size * .03)} w ');
    }
    if (o.hidden) b.write('3 Tr ');
    if (o.scale != 1) b.write('${_n(o.scale * 100)} Tz ');
    b
      ..write('/$name ${_n(o.size)} Tf 1 0 ')
      ..write(o.face.fakeItalic ? '.21' : '0')
      ..write(' 1 ${_n(o.x)} ${_n(h - o.y)} Tm [<');
    var owed = 0.0;
    for (var i = 0; i < o.glyphs.length; i++) {
      final g = o.glyphs[i];
      b.write(g.toRadixString(16).padLeft(4, '0'));
      // What the widths here differ from the font's own.
      final own = (o.face.ttf.width(g) * 1000).roundToDouble() / 1000;
      owed += o.widths[i] / (o.size * o.scale) - own;
      final units = (owed * 1000).round();
      if (units.abs() >= 1 && i + 1 < o.glyphs.length) {
        b.write('>${-units}<');
        owed -= units / 1000;
      }
    }
    b.write('>] TJ');
    if (o.scale != 1) b.write(' 100 Tz');
    if (o.face.fakeBold || o.hidden) b.write(' 0 Tr');
    b.write(' ET\n');
  }

  void _line(LineOp o, StringBuffer b, double h) {
    b
      ..write('q ')
      ..write(_rgb(o.color, 'RG'))
      ..write('${_n(o.width)} w ');
    void stroke(double by) {
      final across = o.dx.abs() >= o.dy.abs();
      final x = o.x + (across ? 0 : by), y = h - o.y - (across ? by : 0);
      b.write('${_n(x)} ${_n(y)} m ${_n(x + o.dx)} ${_n(y - o.dy)} l S ');
    }

    switch (o.style) {
      case 'double':
        stroke(-o.width);
        stroke(o.width);
      case 'dotted':
        b.write('[${_n(o.width)} ${_n(o.width * 1.5)}] 0 d ');
        stroke(0);
      case 'dashed':
        b.write('[${_n(o.width * 4)} ${_n(o.width * 2.5)}] 0 d ');
        stroke(0);
      case 'wave':
        final n = (o.dx / 3).ceil().clamp(1, 2000), step = o.dx / n;
        b.write('${_n(o.x)} ${_n(h - o.y)} m ');
        for (var i = 1; i <= n; i++) {
          b.write(
            '${_n(o.x + step * i)} ${_n(h - o.y + (i.isOdd ? 1.2 : 0))} l ',
          );
        }
        b.write('S ');
      default:
        // Square ends, so corners of a box meet.
        if (o.dx == 0 || o.dy == 0) b.write('2 J ');
        stroke(0);
    }
    b.write('Q\n');
  }

  void _shape(ShapeOp o, StringBuffer b, double h) {
    if (o.fill == null && o.line == null) return;
    b.write('q ');
    if (o.fill != null) b.write(_rgb(o.fill!, 'rg'));
    if (o.line != null) {
      b
        ..write(_rgb(o.line!, 'RG'))
        ..write('${_n(o.lineWidth)} w ');
      if (o.dash) {
        b.write('[${_n(o.lineWidth * 4)} ${_n(o.lineWidth * 3)}] 0 d ');
      }
    }
    final l = o.x, r = o.x + o.width, t = h - o.y, f = h - o.y - o.height;
    final mx = (l + r) / 2, my = (t + f) / 2;
    String p(double x, double y) => '${_n(x)} ${_n(y)}';
    var open = false;
    switch (o.kind) {
      case 'line' || 'straightConnector1' || 'bentConnector3':
        open = true;
        final up = o.flipX != o.flipY;
        final a = up ? (l, f) : (l, t), z = up ? (r, t) : (r, f);
        final (from, to) = o.flipX ? (z, a) : (a, z);
        b.write('${p(from.$1, from.$2)} m ${p(to.$1, to.$2)} l S ');
        void arrow((double, double) at, (double, double) back) {
          final angle = math.atan2(back.$2 - at.$2, back.$1 - at.$1);
          final s = math.max(4.0, o.lineWidth * 4);
          String side(double by) => p(
            at.$1 + s * math.cos(angle + by),
            at.$2 + s * math.sin(angle + by),
          );
          b
            ..write(_rgb(o.line ?? 0, 'rg'))
            ..write('${p(at.$1, at.$2)} m ${side(.4)} l ${side(-.4)} l f ');
        }
        if (o.arrowEnd) arrow(to, from);
        if (o.arrowStart) arrow(from, to);
      case 'ellipse' || 'flowChartConnector':
        b.write(_ellipse(mx, my, o.width / 2, o.height / 2));
      case 'triangle':
        b.write('${p(l, f)} m ${p(mx, t)} l ${p(r, f)} l h ');
      case 'diamond' || 'flowChartDecision':
        b.write('${p(l, my)} m ${p(mx, t)} l ${p(r, my)} l ${p(mx, f)} l h ');
      case 'roundRect' || 'flowChartAlternateProcess':
        final c = math.min(o.width, o.height) * .1667, k = c * .4477;
        b.write(
          '${p(l + c, t)} m ${p(r - c, t)} l '
          '${p(r - k, t)} ${p(r, t - k)} ${p(r, t - c)} c ${p(r, f + c)} l '
          '${p(r, f + k)} ${p(r - k, f)} ${p(r - c, f)} c ${p(l + c, f)} l '
          '${p(l + k, f)} ${p(l, f + k)} ${p(l, f + c)} c ${p(l, t - c)} l '
          '${p(l, t - k)} ${p(l + k, t)} ${p(l + c, t)} c h ',
        );
      default:
        b.write('${p(l, f)} ${_n(o.width)} ${_n(o.height)} re ');
    }
    if (!open) {
      b.write(
        o.fill != null && o.line != null
            ? 'B '
            : o.fill != null
            ? 'f '
            : 'S ',
      );
    }
    b.write('Q\n');
  }

  static String _ellipse(double x, double y, double rx, double ry) {
    const k = .5523;
    String p(double a, double b) => '${_n(x + a * rx)} ${_n(y + b * ry)}';
    return '${p(1, 0)} m ${p(1, k)} ${p(k, 1)} ${p(0, 1)} c '
        '${p(-k, 1)} ${p(-1, k)} ${p(-1, 0)} c '
        '${p(-1, -k)} ${p(-k, -1)} ${p(0, -1)} c '
        '${p(k, -1)} ${p(1, -k)} ${p(1, 0)} c h ';
  }

  void _sign(SignOp o, StringBuffer b, double h) {
    final s = o.size;
    String p(double x, double y) => '${_n(o.x + x * s)} ${_n(h - o.y + y * s)}';
    b
      ..write('q ${_rgb(o.color, 'RG')}${_rgb(o.color, 'rg')}')
      ..write('${_n(s * .06)} w 1 j ');
    const tick = {'✓', '✔', '☑'}, cross = {'✗', '✘', '☒'};
    if (const {'☐', '☑', '☒'}.contains(o.sign)) {
      b.write('${p(.07, -.08)} ${_n(s * .7)} ${_n(s * .7)} re S ');
    }
    if (tick.contains(o.sign)) {
      b.write(
        '${_n(s * .09)} w ${p(.2, .27)} m ${p(.36, .08)} l ${p(.66, .5)} l S ',
      );
    } else if (cross.contains(o.sign)) {
      b.write(
        '${_n(s * .08)} w ${p(.2, .05)} m ${p(.64, .49)} l S '
        '${p(.2, .49)} m ${p(.64, .05)} l S ',
      );
    } else if (o.sign == '➢') {
      b.write(
        '${p(.08, .02)} m ${p(.7, .3)} l ${p(.08, .58)} l ${p(.24, .3)} l h f ',
      );
    } else if (o.sign == '◆' || o.sign == '❖') {
      b.write(
        '${p(.08, .3)} m ${p(.38, .6)} l ${p(.68, .3)} l ${p(.38, 0)} l h f ',
      );
    }
    b.write('Q\n');
  }

  // ---- Pictures ----

  Future<(String, PdfRef)?> _picture(String part, double long) async {
    final bytes = parts[part];
    if (bytes == null) {
      unread++;
      return null;
    }
    final name = 'P${_pictures.length}';
    final facts = JpegFacts.read(bytes);
    // 220 dots an inch, as Word keeps for print: more only takes memory.
    final most = math.max(64, (long / 72 * 220).ceil());
    if (facts != null &&
        (bytes.length < 400000 ||
            math.max(facts.width, facts.height) <= most * 1.6) &&
        (facts.channels != 4 || facts.adobe)) {
      return (
        name,
        _out.add(
          PdfStreamObject({
            'Type': const PdfName('XObject'),
            'Subtype': const PdfName('Image'),
            'Width': facts.width,
            'Height': facts.height,
            'BitsPerComponent': 8,
            'ColorSpace': PdfName(switch (facts.channels) {
              1 => 'DeviceGray',
              4 => 'DeviceCMYK',
              _ => 'DeviceRGB',
            }),
            if (facts.channels == 4) 'Decode': [1, 0, 1, 0, 1, 0, 1, 0],
            'Filter': const PdfName('DCTDecode'),
          }, JpegFacts.stripped(bytes)),
        ),
      );
    }
    try {
      // Read at the size it's needed, not at the camera's.
      final px = await host.decode(bytes, maxSide: (most * 1.2).round());
      return (name, _image(px));
    } on ConverterProblem {
      // An old Windows drawing (EMF), or damaged.
      unread++;
      return null;
    }
  }

  PdfRef _wordPicture(WordPicture p) {
    PdfRef add(Uint8List packed, String space, [PdfRef? mask]) => _out.add(
      PdfStreamObject({
        ..._about(p.across, p.down, space, mask),
        'Filter': const PdfName('FlateDecode'),
      }, packed),
    );
    final mask = add(p.alpha, 'DeviceGray');
    if (p.colors case final c?) return add(c, 'DeviceRGB', mask);
    final n = p.across * p.down;
    final d = Uint8List(3 * n);
    for (var i = 0; i < d.length; i++) {
      d[i] = p.ink >> (16 - 8 * (i % 3)) & 255;
    }
    return add(deflate(d), 'DeviceRGB', mask);
  }

  PdfRef _image(Pixels px) {
    final n = px.width * px.height;
    PdfRef? mask;
    if (px.seeThrough) {
      final a = Uint8List(n);
      for (var i = 0; i < n; i++) {
        a[i] = px.rgba[4 * i + 3];
      }
      mask = _out.add(
        PdfStreamObject.packed(
          _about(px.width, px.height, 'DeviceGray', null),
          a,
        ),
      );
    }
    final gray = px.gray;
    final step = gray ? 1 : 3;
    final d = Uint8List(n * step);
    for (var i = 0, o = 0; i < n; i++) {
      d[o++] = px.rgba[4 * i];
      if (!gray) {
        d[o++] = px.rgba[4 * i + 1];
        d[o++] = px.rgba[4 * i + 2];
      }
    }
    final plain = PdfStreamObject.packed(
      _about(px.width, px.height, gray ? 'DeviceGray' : 'DeviceRGB', mask),
      d,
    );
    // Drawings stay exact; a photo saved as PNG would be needlessly big.
    if (plain.raw.length > 150000) {
      final jpeg = encodeJpeg(px, quality: 90, gray: gray);
      if (jpeg.length * 3 < plain.raw.length) {
        return _out.add(
          PdfStreamObject({
            ..._about(
              px.width,
              px.height,
              gray ? 'DeviceGray' : 'DeviceRGB',
              mask,
            ),
            'Filter': const PdfName('DCTDecode'),
          }, jpeg),
        );
      }
    }
    return _out.add(plain);
  }

  static PdfDictMap _about(int width, int height, String space, PdfRef? mask) =>
      {
        'Type': const PdfName('XObject'),
        'Subtype': const PdfName('Image'),
        'Width': width,
        'Height': height,
        'BitsPerComponent': 8,
        'ColorSpace': PdfName(space),
        'SMask': ?mask,
      };

  // ---- Fonts ----

  void _font(Face face, PdfRef ref) {
    final t = face.ttf;
    final used = face.used.keys.toList()..sort();
    // Each copy has its own name, as PDF asks.
    var tag = '';
    var n = _fonts.keys.toList().indexOf(face) + 1;
    for (var i = 0; i < 6; i++) {
      tag += String.fromCharCode(65 + n % 26);
      n = n ~/ 26;
    }
    final name = PdfName(
      '$tag+${t.family.replaceAll(RegExp('[^A-Za-z0-9]'), '')}'
      '${t.bold ? '-Bold' : ''}${t.italic
          ? t.bold
                ? 'Italic'
                : '-Italic'
          : ''}',
    );
    final file = t.subset(face.used.keys.toSet());
    final widths = <Object?>[];
    for (var i = 0; i < used.length;) {
      var j = i;
      final run = <Object?>[];
      while (j < used.length && used[j] == used[i] + (j - i)) {
        run.add((t.width(used[j]) * 1000).round());
        j++;
      }
      widths
        ..add(used[i])
        ..add(run);
      i = j;
    }
    final map = StringBuffer(
      '/CIDInit /ProcSet findresource begin 12 dict begin begincmap '
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> '
      'def /CMapName /Adobe-Identity-UCS def /CMapType 2 def\n'
      '1 begincodespacerange <0000> <ffff> endcodespacerange\n',
    );
    String hex(int v) => v.toRadixString(16).padLeft(4, '0');
    for (var i = 0; i < used.length; i += 100) {
      final part = used.sublist(i, math.min(used.length, i + 100));
      map.write('${part.length} beginbfchar\n');
      for (final g in part) {
        map.write('<${hex(g)}> <${face.used[g]!.codeUnits.map(hex).join()}>\n');
      }
      map.write('endbfchar\n');
    }
    map.write(
      'endcmap CMapName currentdict /CMap defineresource pop end end\n',
    );
    _out.set(ref, {
      'Type': const PdfName('Font'),
      'Subtype': const PdfName('Type0'),
      'BaseFont': name,
      'Encoding': const PdfName('Identity-H'),
      'ToUnicode': _out.add(
        PdfStreamObject.packed({}, Uint8List.fromList('$map'.codeUnits)),
      ),
      'DescendantFonts': [
        _out.add({
          'Type': const PdfName('Font'),
          'Subtype': const PdfName('CIDFontType2'),
          'BaseFont': name,
          'CIDSystemInfo': {
            'Registry': PdfText.of('Adobe'),
            'Ordering': PdfText.of('Identity'),
            'Supplement': 0,
          },
          'CIDToGIDMap': const PdfName('Identity'),
          'DW': 1000,
          'W': widths,
          'FontDescriptor': _out.add({
            'Type': const PdfName('FontDescriptor'),
            'FontName': name,
            'Flags': 4 | (t.italic ? 64 : 0),
            'FontBBox': [for (final v in t.box) (v * 1000).round()],
            'ItalicAngle': t.italic ? -12 : 0,
            'Ascent': (t.hheaAscent * 1000).round(),
            'Descent': -(t.hheaDescent * 1000).round(),
            'CapHeight': (t.capHeight * 1000).round(),
            'StemV': t.bold ? 140 : 80,
            'FontFile2': _out.add(
              PdfStreamObject.packed({'Length1': file.length}, file),
            ),
          }),
        }),
      ],
    });
  }
}
