import 'dart:math' as math;

import 'xml.dart';

/// Settings as they're written, keyed by name: laid over each other from
/// the document's defaults down to the paragraph itself.
typedef Props = Map<String, Object>;

/// A twentieth of a point, as Word writes most lengths.
double? twips(String? s) {
  if (s == null) return null;
  final n = double.tryParse(s);
  if (n != null) return n.isFinite ? n / 20 : null;
  // "2.5cm": allowed too.
  final m = RegExp(r'^(-?[0-9.]+)(mm|cm|in|pt|pc|pi)$').firstMatch(s);
  final v = double.tryParse(m?[1] ?? '');
  if (v == null) return null;
  return v *
      switch (m![2]) {
        'mm' => 72 / 25.4,
        'cm' => 72 / 2.54,
        'in' => 72.0,
        'pt' => 1.0,
        _ => 12.0,
      };
}

/// "FF0000" as a number; null for "auto".
int? colour(String? s) =>
    s == null || s.length != 6 ? null : int.tryParse(s, radix: 16);

bool isOn(Xml x) => !const {'0', 'false', 'off'}.contains(x['w:val']);

const _highlights = {
  'black': 0x000000,
  'blue': 0x0000ff,
  'cyan': 0x00ffff,
  'green': 0x00ff00,
  'magenta': 0xff00ff,
  'red': 0xff0000,
  'yellow': 0xffff00,
  'white': 0xffffff,
  'darkBlue': 0x000080,
  'darkCyan': 0x008080,
  'darkGreen': 0x008000,
  'darkMagenta': 0x800080,
  'darkRed': 0x800000,
  'darkYellow': 0x808000,
  'darkGray': 0x808080,
  'lightGray': 0xc0c0c0,
};

/// The colour behind text or a cell, from its `w:shd`; -1 for none.
int shading(Xml x) {
  final fill = colour(x['w:fill']);
  final pattern = x['w:val'] ?? 'clear';
  if (pattern == 'nil') return -1;
  final front = colour(x['w:color']) ?? 0;
  if (pattern == 'solid') return front;
  final m = RegExp(r'^pct(\d+)$').firstMatch(pattern);
  if (m != null) {
    final t = int.parse(m[1]!) / 100;
    final back = fill ?? 0xffffff;
    int mix(int shift) =>
        (((front >> shift) & 255) * t + ((back >> shift) & 255) * (1 - t))
            .round();
    return mix(16) << 16 | mix(8) << 8 | mix(0);
  }
  return fill ?? -1;
}

/// A line round a paragraph, cell or table.
class Edge {
  const Edge(this.style, this.width, this.color, this.space);
  final String style;
  final double width;
  final int color;
  final double space;

  static const none = Edge('none', 0, 0, 0);
  bool get shown => style != 'none' && style != 'nil' && width > 0;

  /// How thick it is altogether.
  double get thick => !shown
      ? 0
      : switch (style) {
          'double' => width * 3,
          _ => width,
        };

  static Edge read(Xml x) {
    final style = x['w:val'] ?? 'none';
    if (style == 'none' || style == 'nil') return none;
    final size = (double.tryParse(x['w:sz'] ?? '') ?? 4) / 8;
    return Edge(
      style,
      size.clamp(.25, 12),
      colour(x['w:color']) ?? 0,
      (double.tryParse(x['w:space'] ?? '') ?? 0).clamp(0, 31),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Edge &&
      other.style == style &&
      other.width == width &&
      other.color == color &&
      other.space == space;

  @override
  int get hashCode => Object.hash(style, width, color, space);
}

const edgeNames = {
  'w:top': 'top',
  'w:bottom': 'bottom',
  'w:left': 'left',
  'w:start': 'left',
  'w:right': 'right',
  'w:end': 'right',
  'w:insideH': 'insideH',
  'w:insideV': 'insideV',
  'w:between': 'between',
};

Map<String, Edge> edges(Xml? x) => {
  if (x != null)
    for (final c in x.children) ?edgeNames[c.name]: Edge.read(c),
};

/// Properties that flip rather than replace between a paragraph's style and
/// a letter style.
const toggles = {'b', 'i', 'caps', 'smallCaps', 'strike', 'dstrike', 'vanish'};

Props runProps(Xml? r, WordTheme theme) {
  final out = <String, Object>{};
  if (r == null) return out;
  for (final x in r.children) {
    switch (x.name) {
      case 'w:rStyle':
        out['style'] = x['w:val'] ?? '';
      case 'w:rFonts':
        String? face(String plain, String themed) =>
            theme.font(x['w:$themed']) ?? x['w:$plain'];
        final a = face('ascii', 'asciiTheme');
        final h = face('hAnsi', 'hAnsiTheme');
        final e = face('eastAsia', 'eastAsiaTheme');
        final c = face('cs', 'cstheme');
        if (a ?? h case final f?) out['font'] = f;
        if (h case final f?) out['fontHigh'] = f;
        if (e case final f? when f.isNotEmpty) out['fontEast'] = f;
        if (c case final f? when f.isNotEmpty) out['fontComplex'] = f;
      case 'w:sz':
        final n = double.tryParse(x['w:val'] ?? '');
        if (n != null && n > 0) out['size'] = (n / 2).clamp(1.0, 1638.0);
      case 'w:b' || 'w:i' || 'w:caps' || 'w:smallCaps' || 'w:strike':
      case 'w:dstrike' || 'w:vanish' || 'w:rtl' || 'w:outline' || 'w:shadow':
        out[x.name.substring(2)] = isOn(x);
      case 'w:specVanish':
        break;
      case 'w:color':
        out['color'] = colour(x['w:val']) ?? -1;
      case 'w:u':
        out['under'] = x['w:val'] ?? 'single';
        if (colour(x['w:color']) case final c?) out['underColor'] = c;
      case 'w:highlight':
        out['highlight'] = _highlights[x['w:val']] ?? -1;
      case 'w:shd':
        out['shade'] = shading(x);
      case 'w:vertAlign':
        out['vert'] = x['w:val'] ?? 'baseline';
      case 'w:position':
        out['raise'] = (double.tryParse(x['w:val'] ?? '') ?? 0) / 2;
      case 'w:spacing':
        out['spacing'] = (twips(x['w:val']) ?? 0).clamp(-50.0, 500.0);
      case 'w:w':
        final n = double.tryParse((x['w:val'] ?? '').replaceAll('%', ''));
        if (n != null && n > 0) out['scale'] = (n / 100).clamp(.1, 6.0);
      case 'w:bdr':
        out['box'] = Edge.read(x);
    }
  }
  return out;
}

/// A place Tab goes to.
class TabStop {
  const TabStop(this.at, this.kind, this.leader);
  final double at;
  final String kind;
  final String leader;
}

Props paragraphProps(Xml? p) {
  final out = <String, Object>{};
  if (p == null) return out;
  for (final x in p.children) {
    switch (x.name) {
      case 'w:pStyle':
        out['style'] = x['w:val'] ?? '';
      case 'w:jc':
        out['align'] = x['w:val'] ?? 'left';
      case 'w:ind':
        if (twips(x['w:left'] ?? x['w:start']) case final n?) out['left'] = n;
        if (twips(x['w:right'] ?? x['w:end']) case final n?) out['right'] = n;
        final hang = twips(x['w:hanging']), first = twips(x['w:firstLine']);
        if (hang != null) {
          out['first'] = -hang;
        } else if (first != null) {
          out['first'] = first;
        }
      case 'w:spacing':
        if (twips(x['w:before']) case final n?) {
          out['before'] = math.max(0.0, n);
        }
        if (twips(x['w:after']) case final n?) {
          out['after'] = math.max(0.0, n);
        }
        bool? auto(String k) =>
            x[k] == null ? null : !const {'0', 'false', 'off'}.contains(x[k]);
        if (auto('w:beforeAutospacing') case final a?) out['beforeAuto'] = a;
        if (auto('w:afterAutospacing') case final a?) out['afterAuto'] = a;
        final line = double.tryParse(x['w:line'] ?? '');
        if (line != null) {
          final rule = x['w:lineRule'] ?? 'auto';
          out['lineRule'] = rule;
          out['line'] = rule == 'auto' ? line / 240 : line.abs() / 20;
        }
      case 'w:contextualSpacing' ||
          'w:keepNext' ||
          'w:keepLines' ||
          'w:widowControl' ||
          'w:pageBreakBefore' ||
          'w:bidi':
        out[x.name.substring(2)] = isOn(x);
      case 'w:tabs':
        out['tabs'] = {
          for (final t in x.all('w:tab'))
            if (twips(t['w:pos']) case final at?)
              (at * 20).round(): TabStop(
                at,
                t['w:val'] ?? 'left',
                t['w:leader'] ?? 'none',
              ),
        };
      case 'w:pBdr':
        out['edges'] = edges(x);
      case 'w:shd':
        out['shade'] = shading(x);
      case 'w:numPr':
        if (int.tryParse(x.val('w:numId') ?? '') case final n?) {
          out['numId'] = n;
        }
        if (int.tryParse(x.val('w:ilvl') ?? '') case final n?) {
          out['level'] = n.clamp(0, 8);
        }
      case 'w:framePr':
        out['frame'] = x;
    }
  }
  return out;
}

/// [over] on top of [base]; tab stops add up.
Props lay(Props base, Props over) {
  if (over.isEmpty) return base;
  final out = {...base, ...over};
  if (base['tabs'] case final Map<int, TabStop> a) {
    if (over['tabs'] case final Map<int, TabStop> b) out['tabs'] = {...a, ...b};
  }
  if (base['edges'] case final Map<String, Edge> a) {
    if (over['edges'] case final Map<String, Edge> b) {
      out['edges'] = {...a, ...b};
    }
  }
  return out;
}

/// The document's theme: its fonts, and colours for shapes.
class WordTheme {
  WordTheme(Xml? theme) {
    final scheme = theme?.find('a:fontScheme');
    String? face(String part) =>
        scheme?.child(part)?.child('a:latin')?['typeface'];
    _major = face('a:majorFont');
    _minor = face('a:minorFont');
    for (final c in theme?.find('a:clrScheme')?.children ?? const <Xml>[]) {
      final x = c.children.firstOrNull;
      final v = colour(x?['val']) ?? colour(x?['lastClr']);
      if (v != null) colours[c.name.substring(2)] = v;
    }
  }

  String? _major, _minor;
  final colours = <String, int>{};

  String? font(String? name) {
    if (name == null) return null;
    final f = name.startsWith('major') ? _major : _minor;
    // Other alphabets' theme fonts are often left empty.
    if (name.endsWith('EastAsia') || name.endsWith('Bidi')) return null;
    return f == null || f.isEmpty ? null : f;
  }

  static const _names = {
    'tx1': 'dk1',
    'tx2': 'dk2',
    'bg1': 'lt1',
    'bg2': 'lt2',
  };

  /// The colour of a shape's `a:solidFill`; null when it has none.
  int? fill(Xml? x) {
    final c = x?.children.firstOrNull;
    if (c == null) return null;
    var v = switch (c.name) {
      'a:srgbClr' => colour(c['val']),
      'a:sysClr' => colour(c['lastClr']),
      'a:schemeClr' => colours[_names[c['val']] ?? c['val']],
      'a:prstClr' =>
        _highlights[c['val']] ??
            const {'gray': 0x808080, 'orange': 0xffa500}[c['val']],
      _ => null,
    };
    if (v == null) return null;
    for (final m in c.children) {
      final n = (double.tryParse(m['val'] ?? '') ?? 100000) / 100000;
      v = switch (m.name) {
        'a:lumMod' => _light(v!, (l) => l * n),
        'a:lumOff' => _light(v!, (l) => l + n),
        'a:tint' => _each(v!, (x) => 1 - (1 - x) * n),
        'a:shade' => _each(v!, (x) => x * n),
        _ => v,
      };
    }
    return v;
  }

  static int _each(int c, double Function(double) f) {
    int one(int shift) =>
        (f(((c >> shift) & 255) / 255).clamp(0, 1) * 255).round();
    return one(16) << 16 | one(8) << 8 | one(0);
  }

  static int _light(int c, double Function(double) f) {
    final r = (c >> 16 & 255) / 255;
    final g = (c >> 8 & 255) / 255;
    final b = (c & 255) / 255;
    final top = math.max(r, math.max(g, b)), low = math.min(r, math.min(g, b));
    final l = (top + low) / 2, next = f(l).clamp(0.0, 1.0);
    if (top == low) {
      return _each(0, (_) => next);
    }
    final d = top - low;
    final s = l > .5 ? d / (2 - top - low) : d / (top + low);
    var h = top == r
        ? (g - b) / d + (g < b ? 6 : 0)
        : top == g
        ? (b - r) / d + 2
        : (r - g) / d + 4;
    h /= 6;
    final q = next < .5 ? next * (1 + s) : next + s - next * s;
    final p = 2 * next - q;
    int part(double t) {
      final u = t < 0
          ? t + 1
          : t > 1
          ? t - 1
          : t;
      final v = u < 1 / 6
          ? p + (q - p) * 6 * u
          : u < 1 / 2
          ? q
          : u < 2 / 3
          ? p + (q - p) * (2 / 3 - u) * 6
          : p;
      return (v.clamp(0, 1) * 255).round();
    }

    return part(h + 1 / 3) << 16 | part(h) << 8 | part(h - 1 / 3);
  }
}

class _Style {
  _Style(this.x);
  final Xml x;
  Props? p, r;
}

/// The document's styles, each with what it's based on worked in.
class WordStyles {
  WordStyles(Xml? styles, this.theme) {
    for (final x in styles?.all('w:style') ?? const <Xml>[]) {
      final id = x['w:styleId'];
      if (id == null) continue;
      _all[id] = _Style(x);
      if (const {'1', 'true', 'on'}.contains(x['w:default'])) {
        if (x['w:type'] == 'paragraph') normal = id;
        if (x['w:type'] == 'table') _table = id;
      }
    }
    final d = styles?.child('w:docDefaults');
    defaultsR = lay({
      'font': 'Times New Roman',
      'size': 10.0,
    }, runProps(d?.child('w:rPrDefault')?.child('w:rPr'), theme));
    defaultsP = paragraphProps(d?.child('w:pPrDefault')?.child('w:pPr'));
  }

  final WordTheme theme;
  final _all = <String, _Style>{};
  String? normal;
  String? _table;
  late final Props defaultsR;
  late final Props defaultsP;

  List<_Style> _chain(String? id) {
    final out = <_Style>[];
    final seen = <String>{};
    var at = id;
    while (at != null && seen.add(at)) {
      final s = _all[at];
      if (s == null) break;
      out.insert(0, s);
      at = s.x.val('w:basedOn');
    }
    return out;
  }

  String nameOf(String? id) => (_all[id]?.x.val('w:name') ?? '').toLowerCase();

  /// A style's paragraph settings, with what it's based on.
  Props paragraph(String? id) {
    final s = _all[id];
    if (s == null) return const {};
    return s.p ??= _chain(id)
        .fold<Props>({}, (a, b) => lay(a, paragraphProps(b.x.child('w:pPr'))));
  }

  /// A style's letter settings, with what it's based on.
  Props run(String? id) {
    final s = _all[id];
    if (s == null) return const {};
    return s.r ??= _chain(id)
        .fold<Props>({}, (a, b) => lay(a, runProps(b.x.child('w:rPr'), theme)));
  }

  /// The indents a style sets itself, over those of its numbering.
  Props indentsOver(String? id) {
    final chain = _chain(id);
    final from = chain.lastIndexWhere(
      (s) => s.x.child('w:pPr')?.child('w:numPr') != null,
    );
    if (from < 0) return const {};
    var out = <String, Object>{};
    for (final s in chain.skip(from)) {
      final p = paragraphProps(s.x.child('w:pPr'));
      out = {
        ...out,
        for (final k in const ['left', 'right', 'first', 'tabs']) k: ?p[k],
      };
    }
    return out;
  }

  /// A table style: its own settings, then those for its parts
  /// ("firstRow", "band1Horz").
  WordTableStyle table(String? id) {
    final use = _all.containsKey(id) ? id : _table;
    return _tables[use ?? ''] ??= WordTableStyle([
      for (final s in _chain(use)) s.x,
    ], theme);
  }

  final _tables = <String, WordTableStyle>{};
}

class WordTableStyle {
  WordTableStyle(List<Xml> chain, WordTheme theme) {
    for (final x in chain) {
      _add('', x, theme);
      if (int.tryParse(x.child('w:tblPr')?.val('w:tblStyleRowBandSize') ?? '')
          case final n? when n > 0) {
        rowBand = n;
      }
      if (int.tryParse(x.child('w:tblPr')?.val('w:tblStyleColBandSize') ?? '')
          case final n? when n > 0) {
        columnBand = n;
      }
      for (final part in x.all('w:tblStylePr')) {
        _add(part['w:type'] ?? '', part, theme);
      }
    }
  }

  int rowBand = 1;
  int columnBand = 1;
  final _run = <String, Props>{};
  final _paragraph = <String, Props>{};
  final tables = <String, List<Xml>>{};
  final cells = <String, List<Xml>>{};
  final rows = <String, List<Xml>>{};

  void _add(String part, Xml x, WordTheme theme) {
    _run[part] = lay(_run[part] ?? {}, runProps(x.child('w:rPr'), theme));
    _paragraph[part] = lay(
      _paragraph[part] ?? {},
      paragraphProps(x.child('w:pPr')),
    );
    if (x.child('w:tblPr') case final t?) (tables[part] ??= []).add(t);
    if (x.child('w:tcPr') case final t?) (cells[part] ??= []).add(t);
    if (x.child('w:trPr') case final t?) (rows[part] ??= []).add(t);
  }

  Props run(List<String> parts) =>
      parts.fold({..._run[''] ?? {}}, (a, p) => lay(a, _run[p] ?? {}));
  Props paragraph(List<String> parts) => parts.fold({
    ..._paragraph[''] ?? {},
  }, (a, p) => lay(a, _paragraph[p] ?? {}));
}

/// A numbering level.
class NumberLevel {
  NumberLevel(Xml x, WordTheme theme)
    : start = int.tryParse(x.val('w:start') ?? '') ?? 0,
      format = x.val('w:numFmt') ?? 'decimal',
      text = x.child('w:lvlText')?['w:val'] ?? '',
      suffix = x.val('w:suff') ?? 'tab',
      align = x.val('w:lvlJc') ?? 'left',
      legal = x.child('w:isLgl') != null && isOn(x.child('w:isLgl')!),
      restart = int.tryParse(x.val('w:lvlRestart') ?? ''),
      picture = x.child('w:lvlPicBulletId') != null,
      paragraph = paragraphProps(x.child('w:pPr')),
      run = runProps(x.child('w:rPr'), theme);

  int start;
  final String format;
  final String text;
  final String suffix;
  final String align;
  final bool legal;
  final int? restart;
  final bool picture;
  final Props paragraph;
  final Props run;
}

/// Lists: counts paragraphs as they come.
class WordNumbering {
  WordNumbering(Xml? x, WordTheme theme) {
    final abstract = <String, Xml>{};
    final styled = <String, Xml>{};
    for (final a in x?.all('w:abstractNum') ?? const <Xml>[]) {
      abstract[a['w:abstractNumId'] ?? ''] = a;
      if (a.val('w:styleLink') case final s?) styled[s] = a;
    }
    for (final n in x?.all('w:num') ?? const <Xml>[]) {
      final id = int.tryParse(n['w:numId'] ?? '');
      final ref = n.val('w:abstractNumId');
      var a = abstract[ref];
      if (id == null || a == null) continue;
      if (a.val('w:numStyleLink') case final s?) a = styled[s] ?? a;
      final levels = <int, NumberLevel>{};
      void read(Xml l) {
        final at = int.tryParse(l['w:ilvl'] ?? '');
        if (at != null) levels[at] = NumberLevel(l, theme);
      }

      a.all('w:lvl').forEach(read);
      final fresh = <int>{};
      for (final o in n.all('w:lvlOverride')) {
        final at = int.tryParse(o['w:ilvl'] ?? '') ?? 0;
        if (o.child('w:lvl') case final l?) {
          levels[at] = NumberLevel(l, theme);
        }
        if (int.tryParse(o.val('w:startOverride') ?? '') case final s?) {
          levels[at]?.start = s;
          fresh.add(at);
        }
      }
      _lists[id] = (a['w:abstractNumId'] ?? '', levels, fresh);
    }
  }

  final _lists = <int, (String, Map<int, NumberLevel>, Set<int>)>{};
  final _counts = <String, List<int?>>{};
  final _seen = <int>{};

  NumberLevel? level(int list, int at) => _lists[list]?.$2[at];

  /// The next number of [list] at level [at], as it's shown.
  String next(int list, int at) {
    final l = _lists[list];
    final level = l?.$2[at];
    if (l == null || level == null) return '';
    final counts = _counts.putIfAbsent(l.$1, () => List.filled(9, null));
    if (_seen.add(list)) {
      for (final f in l.$3) {
        counts[f] = null;
      }
    }
    final now = counts[at];
    counts[at] = now == null ? level.start : now + 1;
    for (var i = at + 1; i < 9; i++) {
      final r = l.$2[i]?.restart;
      if (r != 0 && (r == null || at < r)) counts[i] = null;
    }
    if (level.format == 'bullet') return level.picture ? '•' : level.text;
    if (level.format == 'none') {
      return level.text.replaceAll(RegExp('%[1-9]'), '');
    }
    return level.text.replaceAllMapped(RegExp('%([1-9])'), (m) {
      final i = int.parse(m[1]!) - 1;
      final other = l.$2[i];
      final n = counts[i] ??= other?.start ?? 1;
      return numberAs(
        n,
        level.legal && i < at ? 'decimal' : other?.format ?? 'decimal',
      );
    });
  }
}

/// [n] as Word writes it in [format].
String numberAs(int n, String format) {
  switch (format) {
    case 'lowerLetter' || 'upperLetter':
      if (n < 1) return '$n';
      final c = String.fromCharCode(97 + (n - 1) % 26);
      final s = c * math.min(20, (n - 1) ~/ 26 + 1);
      return format == 'upperLetter' ? s.toUpperCase() : s;
    case 'lowerRoman' || 'upperRoman':
      if (n < 1 || n > 32000) return '$n';
      const parts = [
        (1000, 'm'), (900, 'cm'), (500, 'd'), (400, 'cd'), (100, 'c'), //
        (90, 'xc'), (50, 'l'), (40, 'xl'), (10, 'x'), (9, 'ix'), (5, 'v'),
        (4, 'iv'), (1, 'i'),
      ];
      final b = StringBuffer();
      var left = n;
      for (final (v, s) in parts) {
        while (left >= v) {
          b.write(s);
          left -= v;
        }
      }
      return format == 'upperRoman' ? '$b'.toUpperCase() : '$b';
    case 'decimalZero':
      return '$n'.padLeft(2, '0');
    case 'ordinal':
      final t = n % 100;
      return '$n${t > 10 && t < 14 ? 'th' : switch (n % 10) {
              1 => 'st',
              2 => 'nd',
              3 => 'rd',
              _ => 'th',
            }}';
    case 'cardinalText':
      return _words(n);
    case 'ordinalText':
      return _words(n, ordinal: true);
    case 'numberInDash':
      return '- $n -';
    case 'none':
      return '';
    default:
      return '$n';
  }
}

String _words(int n, {bool ordinal = false}) {
  const small = [
    'Zero', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', //
    'Nine', 'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen',
    'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen',
  ];
  const nth = [
    'Zeroth', 'First', 'Second', 'Third', 'Fourth', 'Fifth', 'Sixth', //
    'Seventh', 'Eighth', 'Ninth', 'Tenth', 'Eleventh', 'Twelfth',
    'Thirteenth', 'Fourteenth', 'Fifteenth', 'Sixteenth', 'Seventeenth',
    'Eighteenth', 'Nineteenth',
  ];
  const tens = [
    '', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', //
    'Eighty', 'Ninety',
  ];
  if (n < 0 || n > 99) return '$n';
  if (n < 20) return ordinal ? nth[n] : small[n];
  final t = tens[n ~/ 10], u = n % 10;
  if (u == 0) return ordinal ? '${t.substring(0, t.length - 1)}ieth' : t;
  return '$t-${(ordinal ? nth[u] : small[u]).toLowerCase()}';
}
