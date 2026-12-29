import 'dart:convert';
import 'dart:typed_data';

import '../converter_problem.dart';

/// An element of an Office file. Names have the usual prefix whatever the
/// file calls it ("w:p"), so nothing else has to know about namespaces.
class Xml {
  Xml(this.name);

  final String name;
  final Map<String, String> attributes = {};

  /// Elements ([Xml]) and text ([String]), in order.
  final List<Object> content = [];

  Iterable<Xml> get children => content.whereType<Xml>();

  String? operator [](String attribute) => attributes[attribute];

  Xml? child(String name) {
    for (final c in content) {
      if (c is Xml && c.name == name) return c;
    }
    return null;
  }

  Iterable<Xml> all(String name) => children.where((c) => c.name == name);

  /// The first [name] anywhere inside.
  Xml? find(String name) {
    for (final c in children) {
      if (c.name == name) return c;
      final f = c.find(name);
      if (f != null) return f;
    }
    return null;
  }

  Iterable<Xml> findAll(String name) sync* {
    for (final c in children) {
      if (c.name == name) yield c;
      yield* c.findAll(name);
    }
  }

  String get text {
    final b = StringBuffer();
    void walk(Xml x) {
      for (final c in x.content) {
        c is Xml ? walk(c) : b.write(c);
      }
    }

    walk(this);
    return b.toString();
  }

  /// `w:val` of [name] inside, the way most settings are written.
  String? val(String name) => child(name)?['w:val'];
}

const _known = {
  'http://schemas.openxmlformats.org/wordprocessingml/2006/main': 'w',
  'http://purl.oclc.org/ooxml/wordprocessingml/main': 'w',
  'http://schemas.openxmlformats.org/spreadsheetml/2006/main': 'x',
  'http://purl.oclc.org/ooxml/spreadsheetml/main': 'x',
  'http://schemas.openxmlformats.org/officeDocument/2006/relationships': 'r',
  'http://purl.oclc.org/ooxml/officeDocument/relationships': 'r',
  'http://schemas.openxmlformats.org/package/2006/relationships': 'rel',
  'http://schemas.openxmlformats.org/package/2006/content-types': 'ct',
  'http://schemas.openxmlformats.org/drawingml/2006/main': 'a',
  'http://purl.oclc.org/ooxml/drawingml/main': 'a',
  'http://schemas.openxmlformats.org/drawingml/2006/picture': 'pic',
  'http://purl.oclc.org/ooxml/drawingml/picture': 'pic',
  'http://schemas.openxmlformats.org/drawingml/2006/chart': 'c',
  'http://purl.oclc.org/ooxml/drawingml/chart': 'c',
  'http://schemas.openxmlformats.org/drawingml/2006/diagram': 'dgm',
  'http://schemas.microsoft.com/office/drawing/2008/diagram': 'dsp',
  'http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing':
      'wp',
  'http://purl.oclc.org/ooxml/drawingml/wordprocessingDrawing': 'wp',
  'http://schemas.openxmlformats.org/officeDocument/2006/math': 'm',
  'http://purl.oclc.org/ooxml/officeDocument/math': 'm',
  'http://schemas.openxmlformats.org/markup-compatibility/2006': 'mc',
  'http://schemas.microsoft.com/office/word/2010/wordprocessingShape': 'wps',
  'http://schemas.microsoft.com/office/word/2010/wordprocessingGroup': 'wpg',
  'http://schemas.microsoft.com/office/word/2010/wordprocessingCanvas': 'wpc',
  'http://schemas.microsoft.com/office/word/2010/wordprocessingDrawing': 'wp14',
  'http://schemas.microsoft.com/office/word/2010/wordml': 'w14',
  'http://schemas.microsoft.com/office/word/2012/wordml': 'w15',
  'urn:schemas-microsoft-com:vml': 'v',
  'urn:schemas-microsoft-com:office:office': 'o',
  'urn:schemas-microsoft-com:office:word': 'w10',
  'http://schemas.openxmlformats.org/package/2006/metadata/core-properties':
      'cp',
  'http://purl.org/dc/elements/1.1/': 'dc',
};

/// Reads an Office part. Nothing outside the file is ever fetched, and its
/// own abbreviations (a way to blow up a small file) aren't followed.
Xml parseXml(Uint8List bytes) => _Parser(_decode(bytes)).read();

String _decode(Uint8List b) {
  if (b.length >= 2 && (b[0] == 0xff && b[1] == 0xfe)) {
    return String.fromCharCodes([
      for (var i = 2; i + 1 < b.length; i += 2) b[i] | b[i + 1] << 8,
    ]);
  }
  if (b.length >= 2 && (b[0] == 0xfe && b[1] == 0xff)) {
    return String.fromCharCodes([
      for (var i = 2; i + 1 < b.length; i += 2) b[i] << 8 | b[i + 1],
    ]);
  }
  final start = b.length >= 3 && b[0] == 0xef && b[1] == 0xbb ? 3 : 0;
  return utf8.decode(Uint8List.sublistView(b, start), allowMalformed: true);
}

class _Parser {
  _Parser(this.s);

  final String s;
  int i = 0;
  int _count = 0;

  static const _most = 3000000;
  static const _deep = 400;

  Never _bad() =>
      throw const ConverterProblem('This file is damaged and can’t be read.');

  static bool _space(int c) => c == 32 || c == 10 || c == 13 || c == 9;

  static final _codes = <String, String>{
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
  };

  String _plain(String t) {
    if (!t.contains('&')) return t;
    return t.replaceAllMapped(RegExp('&(#x?)?([0-9A-Za-z]+);'), (m) {
      if (m[1] == null) return _codes[m[2]] ?? '';
      final n = int.tryParse(m[2]!, radix: m[1] == '#x' ? 16 : 10);
      return n == null || n == 0 || n > 0x10ffff ? '' : String.fromCharCode(n);
    });
  }

  Xml read() {
    final names = <Map<String, String>>[
      {'xml': 'xml'},
    ];
    final open = <(String, Xml)>[];
    Xml? root;
    while (i < s.length) {
      final lt = s.indexOf('<', i);
      if (lt < 0) break;
      if (lt > i && open.isNotEmpty) {
        final t = _plain(s.substring(i, lt));
        if (t.isNotEmpty) open.last.$2.content.add(t);
      }
      i = lt + 1;
      if (i >= s.length) break;
      final c = s.codeUnitAt(i);
      if (c == 0x3f) {
        i = s.indexOf('?>', i);
        if (i < 0) _bad();
        i += 2;
      } else if (c == 0x21) {
        if (s.startsWith('!--', i)) {
          i = s.indexOf('-->', i);
          if (i < 0) _bad();
          i += 3;
        } else if (s.startsWith('![CDATA[', i)) {
          final end = s.indexOf(']]>', i);
          if (end < 0) _bad();
          if (open.isNotEmpty) {
            open.last.$2.content.add(s.substring(i + 8, end));
          }
          i = end + 3;
        } else {
          // Office files have no DOCTYPE: only something hostile does.
          _bad();
        }
      } else if (c == 0x2f) {
        final end = s.indexOf('>', i);
        if (end < 0) _bad();
        final name = s.substring(i + 1, end).trim();
        if (open.isEmpty || open.last.$1 != name) _bad();
        open.removeLast();
        names.removeLast();
        i = end + 1;
        if (open.isEmpty) break;
      } else {
        final (raw, attributes, closed) = _tag();
        var scope = names.last;
        for (final (k, v) in attributes) {
          if (k == 'xmlns' || k.startsWith('xmlns:')) {
            if (identical(scope, names.last)) scope = {...scope};
            final own = k == 'xmlns' ? '' : k.substring(6);
            scope[own] = _known[v] ?? 'x-$own';
          }
        }
        final x = Xml(_named(raw, scope, element: true));
        for (final (k, v) in attributes) {
          if (k != 'xmlns' && !k.startsWith('xmlns:')) {
            x.attributes[_named(k, scope, element: false)] = v;
          }
        }
        if (++_count > _most) {
          throw const ConverterProblem(
            'This file is too large to convert here.',
          );
        }
        if (open.isEmpty) {
          if (root != null) break;
          root = x;
        } else {
          open.last.$2.content.add(x);
        }
        if (!closed) {
          if (open.length >= _deep) _bad();
          open.add((raw, x));
          names.add(scope);
        } else if (open.isEmpty) {
          break;
        }
      }
    }
    if (root == null || open.isNotEmpty) _bad();
    return root;
  }

  static String _named(
    String raw,
    Map<String, String> scope, {
    required bool element,
  }) {
    final colon = raw.indexOf(':');
    if (colon < 0) {
      final p = element ? scope[''] : null;
      return p == null ? raw : '$p:$raw';
    }
    final p = raw.substring(0, colon);
    return '${scope[p] ?? 'x-$p'}:${raw.substring(colon + 1)}';
  }

  (String, List<(String, String)>, bool) _tag() {
    final start = i;
    int at(int k) => k < s.length ? s.codeUnitAt(k) : _bad();
    while (!_space(at(i)) && at(i) != 0x3e && at(i) != 0x2f) {
      i++;
    }
    final name = s.substring(start, i);
    if (name.isEmpty) _bad();
    final attributes = <(String, String)>[];
    while (true) {
      while (_space(at(i))) {
        i++;
      }
      final c = at(i);
      if (c == 0x3e) {
        i++;
        return (name, attributes, false);
      }
      if (c == 0x2f) {
        if (at(i + 1) != 0x3e) _bad();
        i += 2;
        return (name, attributes, true);
      }
      final eq = s.indexOf('=', i);
      if (eq < 0) _bad();
      final key = s.substring(i, eq).trim();
      i = eq + 1;
      while (_space(at(i))) {
        i++;
      }
      final q = at(i);
      if (q != 0x22 && q != 0x27) _bad();
      final end = s.indexOf(q == 0x22 ? '"' : "'", i + 1);
      if (end < 0) _bad();
      attributes.add((key, _plain(s.substring(i + 1, end))));
      i = end + 1;
    }
  }
}
