import 'dart:math' as math;
import 'dart:typed_data';

import 'pdf_crypt.dart';
import 'pdf_objects.dart';
import 'pdf_reader.dart';

/// A pointer to an object of the new file, among those still to be copied.
class NewRef {
  const NewRef(this.ref);
  final PdfRef ref;
}

/// Copies objects from one PDF into a new one, following pointers.
class _Copier {
  _Copier(this.from, this.to);

  final PdfReader from;
  final PdfDocumentWriter to;

  /// Old object number to new pointer; null: left out.
  final _made = <int, PdfRef?>{};
  final _queue = <int>[];

  /// Changes an object on its way (a smaller picture), or null to keep it.
  Object? Function(int number, Object? object)? change;

  void leaveOut(int number) => _made[number] = null;
  void put(int number, PdfRef ref) => _made[number] = ref;

  PdfRef? _pointer(PdfRef r) => _made.putIfAbsent(r.number, () {
    _queue.add(r.number);
    return to.reserve();
  });

  /// [o] with its pointers changed to the new file's.
  Object? value(Object? o, {int depth = 0}) {
    if (depth > 200) return null;
    return switch (o) {
      PdfRef() => _pointer(o),
      NewRef() => o.ref,
      List() => [for (final x in o) value(x, depth: depth + 1)],
      Map() => <String, Object?>{
        for (final MapEntry(:key, value: v) in o.entries)
          key as String: value(v, depth: depth + 1),
      },
      PdfStreamObject() => PdfStreamObject(
        value({...o.dict}..remove('Length'), depth: depth + 1)! as PdfDictMap,
        o.raw,
      ),
      _ => o,
    };
  }

  /// Copies everything pointed at so far, and what that points at.
  void finish() {
    while (_queue.isNotEmpty) {
      final n = _queue.removeLast();
      final old = from.load(n);
      final o = change?.call(n, old) ?? old;
      to.set(_made[n]!, value(o));
    }
  }
}

/// A page chosen for a new PDF: from a PDF, or a picture filling a page.
sealed class PageSource {
  const PageSource({this.turn = 0, this.ink});

  /// A drawing laid over it, as big as the page is looked at (see
  /// WordPdf.drawing).
  final PdfRef? ink;

  /// Degrees clockwise added to how it stands now.
  final int turn;
}

class PdfPageSource extends PageSource {
  const PdfPageSource(
    this.pdf,
    this.page, {
    super.turn,
    super.ink,
    this.pictures,
  });
  final PdfReader pdf;
  final int page;

  /// Only these of the pictures it lists come along; null: all.
  final Set<String>? pictures;
}

/// A JPEG on its own page.
class JpegPageSource extends PageSource {
  const JpegPageSource({
    required this.jpeg,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.gray,
    required this.width,
    required this.height,
    this.margin = 0,
    this.cmyk = false,
    super.turn,
    super.ink,
  });

  final Uint8List jpeg;
  final int pixelWidth;
  final int pixelHeight;
  final bool gray;
  final bool cmyk;

  /// The page, in points, before turning ([turn] is applied to the picture,
  /// the page keeps this size).
  final double width;
  final double height;
  final double margin;
}

/// Makes a PDF of [pages], in that order. Text stays text and pictures keep
/// their quality; links between the pages and form fields come along.
///
/// [into] already holds the drawings laid over the pages. [changes] are new
/// entries for objects, by their number in the old file (a field's answer);
/// [flat] makes what's in the fields part of the page, and [flatNotes] also
/// stamps and notes. [lock] puts a password on it.
Uint8List buildPdf(
  List<PageSource> pages, {
  String? title,
  PdfDocumentWriter? into,
  Map<int, PdfDictMap> changes = const {},
  bool flat = false,
  bool flatNotes = false,
  PdfLock? lock,
}) {
  final out = into ?? PdfDocumentWriter();
  final tree = out.reserve();
  final kids = <PdfRef>[];
  final copiers = <PdfReader, _Copier>{};
  final layersAll = <Object?>[], layersOff = <Object?>[];
  final fields = <PdfRef>[];
  final fieldNames = <String>{};
  final formLooks = <String, Object?>{};

  final refs = [for (final _ in pages) out.reserve()];
  for (var i = 0; i < pages.length; i++) {
    final p = pages[i];
    if (p is! PdfPageSource) continue;
    final copier = copiers.putIfAbsent(p.pdf, () {
      final c = _Copier(p.pdf, out);
      // Pages that aren't chosen are left out, whatever points at them.
      for (final page in p.pdf.pages) {
        if (page.ref != null) c.leaveOut(page.ref!.number);
      }
      if (changes.isNotEmpty) {
        c.change = (number, object) {
          final more = changes[number];
          return more != null && object is Map
              ? <String, Object?>{...object as PdfDictMap, ...more}
              : null;
        };
      }
      return c;
    });
    final ref = p.pdf.pages[p.page].ref;
    // The same page twice: links go to the first.
    if (ref != null && copier._made[ref.number] == null) {
      copier.put(ref.number, refs[i]);
    }
  }

  for (var i = 0; i < pages.length; i++) {
    final p = pages[i];
    kids.add(refs[i]);
    switch (p) {
      case PdfPageSource():
        final copier = copiers[p.pdf]!;
        final page = p.pdf.pages[p.page];
        final dict = {...page.dict}
          ..remove('Parent')
          ..remove('B')
          ..remove('StructParents')
          ..remove('PieceInfo')
          ..remove('Thumb')
          ..remove('Metadata')
          ..remove('Rotate')
          ..remove('Annots');
        if (p.pictures case final only?) {
          final own = p.pdf.dictOf(dict['Resources']) ?? const {};
          final all = p.pdf.dictOf(own['XObject']) ?? const {};
          dict['Resources'] = <String, Object?>{
            ...own,
            'XObject': <String, Object?>{
              for (final MapEntry(:key, :value) in all.entries)
                if (only.contains(key)) key: value,
            },
          };
        }
        final annots = _annots(
          p.pdf,
          page,
          copier,
          fields: !flat,
          notes: !flatNotes,
        );
        _drawOver(
          p.pdf,
          dict,
          out,
          matrix: _asSeen(page.box, (page.rotate + p.turn) % 360),
          ink: p.ink,
          boxes: flat
              ? _boxes(p.pdf, page, changes, notes: flatNotes)
              : const [],
        );
        out.set(refs[i], {
          ...copier.value(dict)! as PdfDictMap,
          'Type': const PdfName('Page'),
          'Parent': tree,
          'Rotate': (page.rotate + p.turn) % 360,
          if (annots.isNotEmpty) 'Annots': annots,
        });
        copier.finish();
      case JpegPageSource():
        out.set(refs[i], _picturePage(out, tree, p));
    }
  }

  for (final MapEntry(key: pdf, value: copier) in copiers.entries) {
    final layers = pdf.dictOf(pdf.catalog['OCProperties']);
    if (layers != null) {
      final all = pdf.resolve(layers['OCGs']);
      if (all is List) layersAll.addAll(copier.value(all)! as List);
      final how = pdf.dictOf(layers['D']);
      var off = pdf.resolve(how?['OFF']);
      // "All off, but these."
      if (all is List &&
          pdf.resolve(how?['BaseState']) == const PdfName('OFF')) {
        final on = pdf.resolve(how?['ON']);
        off = [
          for (final l in all)
            if (on is! List || !on.contains(l)) l,
        ];
      }
      if (off is List) layersOff.addAll(copier.value(off)! as List);
    }
    if (!flat) {
      _formFields(pdf, copier, pages, out, fields, fieldNames, formLooks);
    }
    copier.finish();
  }

  out.set(tree, {
    'Type': const PdfName('Pages'),
    'Kids': kids,
    'Count': kids.length,
  });
  final catalog = out.add({
    'Type': const PdfName('Catalog'),
    'Pages': tree,
    if (layersAll.isNotEmpty)
      'OCProperties': {
        'OCGs': layersAll,
        'D': {'Order': layersAll, 'OFF': layersOff},
      },
    if (fields.isNotEmpty) 'AcroForm': {...formLooks, 'Fields': fields},
  });
  final info = out.add({
    if (title != null) 'Title': PdfText.of(title),
    'Producer': PdfText.of('S&A Hub'),
  });
  return out.save(catalog, info: info, lock: lock);
}

/// From a page as it's looked at to how it's kept: [box] turned by
/// [rotate] degrees clockwise.
List<double> _asSeen(List<double> box, int rotate) {
  final [l, b, r, t] = box;
  return switch (rotate) {
    90 => [0, 1, -1, 0, r, b],
    180 => [-1, 0, 0, -1, r, t],
    270 => [0, -1, 1, 0, l, t],
    _ => [1, 0, 0, 1, l, b],
  };
}

/// Adds to a page's own drawing: what's in its [boxes] (fields), then [ink].
void _drawOver(
  PdfReader pdf,
  PdfDictMap dict,
  PdfDocumentWriter out, {
  required List<double> matrix,
  PdfRef? ink,
  List<(List<double>, Object?)> boxes = const [],
}) {
  if (ink == null && boxes.isEmpty) return;
  final own = pdf.dictOf(dict['Resources']) ?? const {};
  final pictures = {...?pdf.dictOf(own['XObject'])};
  final draw = StringBuffer('\nQ\n');
  void add(List<double> m, Object? what) {
    var name = 'SaHub${pictures.length}';
    while (pictures.containsKey(name)) {
      name = '${name}x';
    }
    pictures[name] = what;
    draw.write('q ${m.map(PdfOut.number).join(' ')} cm /$name Do Q\n');
  }

  for (final (m, what) in boxes) {
    add(m, what);
  }
  if (ink != null) add(matrix, NewRef(ink));
  dict['Resources'] = <String, Object?>{...own, 'XObject': pictures};
  final was = pdf.resolve(dict['Contents']);
  NewRef part(String text) =>
      NewRef(out.add(PdfStreamObject({}, Uint8List.fromList(text.codeUnits))));
  dict['Contents'] = <Object?>[
    // Whatever the page leaves set doesn't reach what's added.
    part('q\n'),
    if (was is List) ...was else if (was != null) dict['Contents'],
    part('$draw'),
  ];
}

/// How each field on [page] looks now, and where.
List<(List<double>, Object?)> _boxes(
  PdfReader pdf,
  PdfPageInfo page,
  Map<int, PdfDictMap> changes, {
  bool notes = false,
}) {
  final all = pdf.resolve(page.dict['Annots']);
  if (all is! List) return const [];
  final out = <(List<double>, Object?)>[];
  for (final a in all) {
    final own = pdf.dictOf(a);
    if (own == null) continue;
    final kind = own['Subtype'];
    if (kind != const PdfName('Widget') &&
        (!notes ||
            kind == const PdfName('Link') ||
            kind == const PdfName('Popup'))) {
      continue;
    }
    final d = {...own, ...?(a is PdfRef ? changes[a.number] : null)};
    final flags = pdf.resolve(d['F']);
    if (flags is int && flags & 0x22 != 0) continue; // Hidden.
    Object? look = pdf.dictOf(d['AP'])?['N'];
    PdfStreamObject? made(Object? o) {
      final r = pdf.resolve(o);
      return r is PdfStreamObject ? r : null;
    }

    if (look is! NewRef && made(look) == null) {
      final state = pdf.resolve(d['AS']);
      final states = pdf.dictOf(look);
      look = state is PdfName && states != null ? states[state.value] : null;
    }
    final to = pdf.rectangle(d['Rect']);
    if (to == null) continue;
    if (look is NewRef) {
      // Drawn here, from 0, 0 and as big as its box.
      out.add(([1, 0, 0, 1, to[0], to[1]], look));
      continue;
    }
    final form = made(look);
    if (form == null) continue;
    final from = pdf.rectangle(form.dict['BBox']);
    if (from == null) continue;
    final given = pdf.resolve(form.dict['Matrix']);
    final m = [
      if (given is List && given.length >= 6)
        for (final n in given.take(6))
          switch (pdf.resolve(n)) {
            final num v => v.toDouble(),
            _ => 0.0,
          }
      else ...const [1.0, 0.0, 0.0, 1.0, 0.0, 0.0],
    ];
    final xs = <double>[], ys = <double>[];
    for (final x in [from[0], from[2]]) {
      for (final y in [from[1], from[3]]) {
        xs.add(m[0] * x + m[2] * y + m[4]);
        ys.add(m[1] * x + m[3] * y + m[5]);
      }
    }
    final l = xs.reduce(math.min), w = xs.reduce(math.max) - l;
    final b = ys.reduce(math.min), h = ys.reduce(math.max) - b;
    if (w <= 0 || h <= 0) continue;
    final sx = (to[2] - to[0]) / w, sy = (to[3] - to[1]) / h;
    out.add(([sx, 0, 0, sy, to[0] - l * sx, to[1] - b * sy], look));
  }
  return out;
}

/// The page's notes, links and fields. A link to a named place is pointed
/// at the page itself, as names aren't copied.
List<Object?> _annots(
  PdfReader pdf,
  PdfPageInfo page,
  _Copier copier, {
  bool fields = true,
  bool notes = true,
}) {
  final all = pdf.resolve(page.dict['Annots']);
  if (all is! List) return const [];
  final out = <Object?>[];
  for (final a in all) {
    final d = pdf.dictOf(a);
    if (d == null) continue;
    if (!fields && d['Subtype'] == const PdfName('Widget')) continue;
    if (!notes && d['Subtype'] != const PdfName('Link')) continue;
    if (d['Subtype'] != const PdfName('Link')) {
      out.add(copier.value(a));
      continue;
    }
    final action = pdf.dictOf(d['A']);
    final jump =
        d['Dest'] ??
        (action?['S'] == const PdfName('GoTo') ? action!['D'] : null);
    if (jump == null) {
      out.add(copier.value(a));
      continue;
    }
    final place = _place(pdf, jump);
    final target = place?.firstOrNull;
    if (target is! PdfRef || copier._made[target.number] == null) continue;
    out.add(
      copier.value(
        {...d}
          ..remove('A')
          ..remove('P')
          ..remove('StructParent')
          ..['Dest'] = place,
      ),
    );
  }
  return out;
}

/// Where a link goes: [page, how it fits ...], looked up when it's a name.
List<Object?>? _place(PdfReader pdf, Object? dest) {
  var d = pdf.resolve(dest);
  String? name;
  if (d is PdfName) name = d.value;
  if (d is PdfText) name = d.text;
  if (name != null) {
    d = pdf.resolve(pdf.dictOf(pdf.catalog['Dests'])?[name]);
    if (d == null) {
      final stack = [pdf.dictOf(pdf.dictOf(pdf.catalog['Names'])?['Dests'])];
      var steps = 0;
      search:
      while (stack.isNotEmpty && steps++ < 5000) {
        final node = stack.removeLast();
        if (node == null) continue;
        final names = pdf.resolve(node['Names']);
        if (names is List) {
          for (var i = 0; i + 1 < names.length; i += 2) {
            final n = pdf.resolve(names[i]);
            if (n is PdfText && n.text == name) {
              d = pdf.resolve(names[i + 1]);
              break search;
            }
          }
        }
        final kids = pdf.resolve(node['Kids']);
        if (kids is List) stack.addAll(kids.map(pdf.dictOf));
      }
    }
    if (d is Map) d = pdf.resolve(d['D']);
  }
  return d is List ? d.cast<Object?>() : null;
}

/// Form fields whose boxes are on the chosen pages. Two files with a field
/// of the same name would share its value, so the second gets a new name.
void _formFields(
  PdfReader pdf,
  _Copier copier,
  List<PageSource> pages,
  PdfDocumentWriter out,
  List<PdfRef> fields,
  Set<String> names,
  PdfDictMap looks,
) {
  final form = pdf.dictOf(pdf.catalog['AcroForm']);
  if (form == null) return;
  final roots = <int>{};
  for (final p in pages) {
    if (p is! PdfPageSource || p.pdf != pdf) continue;
    final annots = pdf.resolve(pdf.pages[p.page].dict['Annots']);
    if (annots is! List) continue;
    for (final a in annots) {
      if (a is! PdfRef) continue;
      var ref = a;
      var d = pdf.dictOf(ref);
      if (d == null || d['Subtype'] != const PdfName('Widget')) continue;
      final seen = {ref.number};
      while (true) {
        final up = d?['Parent'];
        if (up is! PdfRef || !seen.add(up.number)) break;
        ref = up;
        d = pdf.dictOf(ref);
      }
      roots.add(ref.number);
    }
  }
  if (roots.isEmpty) return;
  for (final k in const ['DR', 'DA', 'Q']) {
    if (form[k] != null) looks[k] ??= copier.value(form[k]);
  }
  // Whoever filled it in left drawing the answers to the reader.
  if (pdf.resolve(form['NeedAppearances']) == true) {
    looks['NeedAppearances'] = true;
  }
  final mine = <String>{};
  for (final n in roots) {
    final ref = copier.value(PdfRef(n));
    if (ref is! PdfRef) continue;
    copier.finish();
    fields.add(ref);
    final d = out.get(ref);
    if (d is! Map) continue;
    final t = pdf.resolve(pdf.dictOf(PdfRef(n))?['T']);
    final name = t is PdfText ? t.text : '';
    if (names.contains(name)) {
      var next = '$name (2)';
      for (var i = 3; names.contains(next); i++) {
        next = '$name ($i)';
      }
      d['T'] = PdfText.of(next);
      mine.add(next);
    } else {
      mine.add(name);
    }
  }
  names.addAll(mine);
}

PdfDictMap _picturePage(PdfDocumentWriter out, PdfRef tree, JpegPageSource p) {
  final image = out.add(
    PdfStreamObject({
      'Type': const PdfName('XObject'),
      'Subtype': const PdfName('Image'),
      'Width': p.pixelWidth,
      'Height': p.pixelHeight,
      'BitsPerComponent': 8,
      'ColorSpace': PdfName(
        p.gray
            ? 'DeviceGray'
            : p.cmyk
            ? 'DeviceCMYK'
            : 'DeviceRGB',
      ),
      // Adobe writes CMYK pictures upside down in colour.
      if (p.cmyk) 'Decode': const [1, 0, 1, 0, 1, 0, 1, 0],
      'Filter': const PdfName('DCTDecode'),
    }, p.jpeg),
  );
  final turn = p.turn % 360;
  final sideways = turn % 180 != 0;
  final pw = (sideways ? p.pixelHeight : p.pixelWidth).toDouble();
  final ph = (sideways ? p.pixelWidth : p.pixelHeight).toDouble();
  final roomW = p.width - 2 * p.margin, roomH = p.height - 2 * p.margin;
  final scale = roomW / pw < roomH / ph ? roomW / pw : roomH / ph;
  final w = pw * scale, h = ph * scale;
  final x = (p.width - w) / 2, y = (p.height - h) / 2;
  final m = switch (turn) {
    90 => [0, -h, w, 0, x, y + h],
    180 => [-w, 0, 0, -h, x + w, y + h],
    270 => [0, h, -w, 0, x + w, y],
    _ => [w, 0, 0, h, x, y],
  };
  final draw =
      'q ${m.map(PdfOut.number).join(' ')} cm /P Do Q'
      '${p.ink == null ? '' : '\n/O Do'}';
  return {
    'Type': const PdfName('Page'),
    'Parent': tree,
    'MediaBox': [0, 0, p.width, p.height],
    'Resources': {
      'XObject': {'P': image, 'O': ?p.ink},
    },
    'Contents': out.add(
      PdfStreamObject({}, Uint8List.fromList(draw.codeUnits)),
    ),
  };
}

/// The whole of [pdf] written again: unused parts dropped, everything packed.
/// [change] may swap an object (a picture) for a smaller one.
/// [lock] puts a password on it; without one, a password it had is gone.
Uint8List rewritePdf(
  PdfReader pdf, {
  Object? Function(int number, Object? object)? change,
  PdfLock? lock,
}) {
  final out = PdfDocumentWriter();
  final copier = _Copier(pdf, out)
    ..change = (number, object) {
      var o = change?.call(number, object) ?? object;
      if (o is Map && o['Type'] == const PdfName('Page')) {
        o = {...o as PdfDictMap}
          ..remove('Thumb')
          ..remove('PieceInfo')
          ..remove('Metadata');
      }
      if (o is PdfStreamObject) o = _packed(pdf, o);
      return o;
    };
  final catalog = out.add(null);
  out.set(
    catalog,
    copier.value(
      {...pdf.catalog}
        ..remove('Metadata')
        ..remove('PieceInfo'),
    ),
  );
  copier.finish();
  final info = pdf.dictOf(pdf.trailer['Info']);
  final title = pdf.resolve(info?['Title']);
  return out.save(
    catalog,
    info: out.add({
      if (title is PdfText) 'Title': title,
      'Producer': PdfText.of('S&A Hub'),
    }),
    compact: true,
    lock: lock,
  );
}

/// [s] packed with the best plain packing, when that's smaller.
PdfStreamObject _packed(PdfReader pdf, PdfStreamObject s) {
  if (s.dict['F'] != null && s.dict['F'] is! PdfName && s.dict['F'] is! List) {
    return s; // Its data is in another file.
  }
  final filters = pdf.filters(s);
  // Already packed well.
  if (filters.length == 1 && filters.single.$1 == 'FlateDecode') return s;
  final (bytes, rest) = pdf.unpackTo(s);
  final dict = {...s.dict}
    ..remove('Length')
    ..remove('F')
    ..remove('DP');
  if (rest.isEmpty) {
    final small = PdfStreamObject.packed(
      dict
        ..remove('Filter')
        ..remove('DecodeParms'),
      bytes,
    );
    return small.raw.length < s.raw.length ? small : s;
  }
  // A picture inside plain wrapping (ASCII85 and the like): unwrapped.
  if (rest.length == filters.length || bytes.length >= s.raw.length) return s;
  return PdfStreamObject({
    ...dict,
    'Filter': [for (final r in rest) PdfName(r)],
    'DecodeParms': [
      for (final (_, p) in filters.skip(filters.length - rest.length))
        p.isEmpty ? null : p,
    ],
  }, bytes);
}
