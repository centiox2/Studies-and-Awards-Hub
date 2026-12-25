import 'dart:math' as math;

import '../converter_problem.dart';
import 'word_model.dart';
import 'word_styles.dart';
import 'xml.dart';
import 'zip_parts.dart';

/// What the reader says about parts that may look different.
abstract final class WordWarning {
  static const changes =
      'It has tracked changes: they’re shown as if accepted.';
  static const comments = 'Its comments are left out.';
  static const maths =
      'Equations are written on one line, so they look different.';
  static const charts =
      'A chart is shown as its numbers, not as a drawing. Check that page.';
  static const smartArt =
      'A SmartArt diagram is shown as its words only. Check that page.';
  static const object =
      'Something from another program (an embedded sheet or drawing) can’t '
      'be shown in full. Check that page.';
  static const linked =
      'A picture that isn’t in the file, only linked to, is missing.';
  static const shapes = 'Some drawn shapes may look different.';
}

/// Reads a .docx into sections, paragraphs and tables.
class WordReader {
  WordReader(this._zip);

  final ZipParts _zip;
  final doc = WordDocument();

  late WordTheme _theme;
  late WordStyles _styles;
  late WordNumbering _numbering;
  final _notes = <String, Xml>{};
  final _ends = <String, Xml>{};
  int _footnotes = 0;
  int _endnotes = 0;
  int _deep = 0;

  /// The part being read, for its links and pictures.
  String _part = 'word/document.xml';
  final _links = <String, Map<String, (String target, bool outside)>>{};

  Xml? _xml(String name) {
    final b = _zip[name];
    if (b == null) return null;
    _zip.forget(name);
    if (b.length > ConverterLimits.wordText) {
      throw const ConverterProblem(
        'This Word file is too long to convert here. Split it into parts in '
        'Word first.',
      );
    }
    return parseXml(b);
  }

  /// Not needed to show the text: a broken one is left out.
  Xml? _extra(String name) {
    try {
      return _xml(name);
    } on ConverterProblem catch (e) {
      if (e.message.contains('damaged')) return null;
      rethrow;
    }
  }

  Map<String, (String, bool)> _relations(String part) => _links[part] ??= () {
    final slash = part.lastIndexOf('/');
    final folder = slash < 0 ? '' : part.substring(0, slash + 1);
    final x = _extra('${folder}_rels/${part.substring(slash + 1)}.rels');
    return {
      for (final r in x?.children ?? const <Xml>[])
        if (r['Id'] != null)
          r['Id']!: r['TargetMode'] == 'External'
              ? (r['Target'] ?? '', true)
              : (_resolve(folder, r['Target'] ?? ''), false),
    };
  }();

  static String _resolve(String folder, String target) {
    if (target.startsWith('/')) return target.substring(1);
    final out = folder.split('/')..removeWhere((s) => s.isEmpty);
    for (final s in target.split('/')) {
      if (s == '..') {
        if (out.isNotEmpty) out.removeLast();
      } else if (s != '.' && s.isNotEmpty) {
        out.add(s);
      }
    }
    return out.join('/');
  }

  String? _byType(String part, String ending) {
    final slash = part.lastIndexOf('/');
    final folder = slash < 0 ? '' : part.substring(0, slash + 1);
    final x = _extra('${folder}_rels/${part.substring(slash + 1)}.rels');
    for (final r in x?.children ?? const <Xml>[]) {
      if ((r['Type'] ?? '').endsWith(ending) && r['TargetMode'] != 'External') {
        return _resolve(folder, r['Target'] ?? '');
      }
    }
    return null;
  }

  WordDocument read() {
    final main = _byType('', '/officeDocument') ?? 'word/document.xml';
    final x = _xml(main);
    final body = x?.child('w:body');
    if (body == null) {
      throw const ConverterProblem(
        'This isn’t a Word document that can be read here.',
      );
    }
    _part = main;
    Xml? other(String type) {
      final at = _byType(main, type);
      return at == null ? null : _extra(at);
    }

    _theme = WordTheme(other('/theme'));
    _styles = WordStyles(other('/styles'), _theme);
    _numbering = WordNumbering(other('/numbering'), _theme);
    final settings = other('/settings');
    if (settings != null) {
      doc.defaultTab = (twips(settings.val('w:defaultTabStop')) ?? 36).clamp(
        4.0,
        700.0,
      );
      final e = settings.child('w:evenAndOddHeaders');
      doc.evenAndOdd = e != null && isOn(e);
      final adds = settings
          .child('w:compat')
          ?.child('w:doNotUseHTMLParagraphAutoSpacing');
      doc.addsSpace = adds != null && isOn(adds);
      for (final c
          in settings.child('w:compat')?.all('w:compatSetting') ??
              const <Xml>[]) {
        if (c['w:name'] == 'compatibilityMode') {
          doc.mode = int.tryParse(c['w:val'] ?? '') ?? 12;
        }
      }
    }
    doc.title = _extra('docProps/core.xml')?.child('dc:title')?.text.trim();
    for (final (type, into) in [('/footnotes', _notes), ('/endnotes', _ends)]) {
      final at = _byType(main, type);
      if (at == null) continue;
      for (final n in _extra(at)?.children ?? const <Xml>[]) {
        if (n['w:type'] == null || n['w:type'] == 'normal') {
          into[n['w:id'] ?? ''] = n;
        }
      }
      if (type == '/footnotes') _footnotePart = at;
      if (type == '/endnotes') _endnotePart = at;
    }
    _body(body);
    if (_byType(main, '/comments') case final at?) {
      if (_extra(at)?.children.isNotEmpty ?? false) {
        doc.warnings.add(WordWarning.comments);
      }
    }
    return doc;
  }

  String _footnotePart = 'word/footnotes.xml';
  String _endnotePart = 'word/endnotes.xml';

  void _body(Xml body) {
    var waiting = <Block>[];
    void close(Xml? props) {
      final s = Section(props);
      s.blocks.addAll(waiting);
      waiting = [];
      _edges(props, s);
      doc.sections.add(s);
    }

    Xml? last;
    void walk(Iterable<Xml> children) {
      for (final x in children) {
        if (x.name == 'w:sectPr') {
          last = x;
          continue;
        }
        if (x.name == 'w:sdt') {
          walk(x.child('w:sdtContent')?.children ?? const []);
          continue;
        }
        _block(x, waiting, const []);
        if (x.name == 'w:p') {
          final s = x.child('w:pPr')?.child('w:sectPr');
          if (s != null) close(s);
        }
      }
    }

    walk(body.children);
    _endJoined(waiting);
    close(last);
  }

  void _edges(Xml? props, Section s) {
    // Those a section doesn't have come from the one before.
    final before = doc.sections.lastOrNull;
    if (before != null) {
      s.headers.addAll(before.headers);
      s.footers.addAll(before.footers);
    }
    for (final (name, into) in [
      ('w:headerReference', s.headers),
      ('w:footerReference', s.footers),
    ]) {
      for (final r in props?.all(name) ?? const <Xml>[]) {
        final at = _relations(_part)[r['r:id']];
        if (at == null || at.$2) continue;
        final x = _extra(at.$1);
        if (x != null) {
          into[r['w:type'] ?? 'default'] = _inPart(
            at.$1,
            () => _blocks(x.children, const []),
          );
        }
      }
    }
  }

  T _inPart<T>(String part, T Function() what) {
    final (was, fields) = (_part, _fields);
    _part = part;
    _fields = [];
    final out = what();
    _part = was;
    _fields = fields;
    return out;
  }

  List<Block> _blocks(Iterable<Xml> children, List<Props> table) {
    final out = <Block>[];
    final was = _joined;
    _joined = null;
    _within(children, out, table);
    _endJoined(out);
    _joined = was;
    return out;
  }

  void _within(Iterable<Xml> children, List<Block> out, List<Props> table) {
    if (_deep > 24) return;
    _deep++;
    for (final x in children) {
      _block(x, out, table);
    }
    _deep--;
  }

  /// A paragraph whose end was deleted: the next one goes on from it.
  ParagraphBlock? _joined;

  /// Nothing came for it to run on into: it stands by itself.
  void _endJoined(List<Block> out) {
    final p = _joined;
    _joined = null;
    if (p != null && p.items.any((i) => i is! MarkInline)) out.add(p);
  }

  /// [table]: the letter and paragraph settings of the table it's in.
  void _block(Xml x, List<Block> out, List<Props> table) {
    switch (x.name) {
      case 'w:p':
        out.addAll(_paragraph(x, table));
      case 'w:tbl':
        _endJoined(out);
        final t = _table(x, table);
        if (t != null) out.add(t);
      case 'w:sdt':
        _within(x.child('w:sdtContent')?.children ?? const [], out, table);
      case 'w:customXml' || 'w:smartTag' || 'w:ins' || 'w:moveTo':
        if (x.name == 'w:ins' || x.name == 'w:moveTo') {
          doc.warnings.add(WordWarning.changes);
        }
        _within(x.children, out, table);
      case 'mc:AlternateContent':
        _within(_chosen(x)?.children ?? const [], out, table);
      case 'm:oMathPara' || 'm:oMath':
        _endJoined(out);
        doc.warnings.add(WordWarning.maths);
        final style = RunStyle(_styles.defaultsR);
        out.add(
          ParagraphBlock(
            const {'align': 'center'},
            [TextInline(mathText(x), style)],
            mark: style,
            math: true,
          ),
        );
      case 'w:altChunk':
        doc.warnings.add(WordWarning.object);
    }
  }

  /// The version of something this can draw.
  Xml? _chosen(Xml x) {
    for (final c in x.all('mc:Choice')) {
      final needs = (c['Requires'] ?? '').split(' ');
      if (needs.every(
        (n) => const {'wps', 'wpg', 'wp14', 'w14', 'w15', 'wpc'}.contains(n),
      )) {
        return c;
      }
    }
    return x.child('mc:Fallback') ?? x.child('mc:Choice');
  }

  // ---- Paragraphs ----

  Props _runBase(String? paragraphStyle, List<Props> table) => lay(
    table.isEmpty ? _styles.defaultsR : lay(_styles.defaultsR, table[0]),
    _styles.run(paragraphStyle ?? _styles.normal),
  );

  /// [direct] on [base], with a letter style's switches flipping the
  /// paragraph style's.
  Props _run(Props base, Props direct) {
    var out = base;
    final id = direct['style'] as String?;
    if (id != null) {
      final s = {..._styles.run(id)};
      for (final t in toggles) {
        if (s[t] == true && base[t] == true) s[t] = false;
      }
      out = lay(out, s);
    }
    return lay(out, direct);
  }

  List<Block> _paragraph(Xml x, List<Props> table) {
    final pPr = x.child('w:pPr');
    final direct = paragraphProps(pPr);
    var style = direct['style'] as String?;
    if (style == null || _styles.paragraph(style).isEmpty) {
      style ??= _styles.normal;
    }
    final fromStyle = _styles.paragraph(style);
    var p = table.isEmpty
        ? _styles.defaultsP
        : lay(_styles.defaultsP, table[1]);
    p = lay(p, fromStyle);
    final base = _runBase(style, table);
    final markProps = _run(base, runProps(pPr?.child('w:rPr'), _theme));

    final before = _joined;
    _joined = null;
    final ends = pPr?.child('w:rPr');
    if ((ends?.child('w:del') ?? ends?.child('w:moveFrom')) != null &&
        pPr?.child('w:sectPr') == null) {
      doc.warnings.add(WordWarning.changes);
      final items = [...?before?.items];
      _inlines(x.children, items, base, null);
      // It takes no number: that goes to what it runs on into.
      _joined = ParagraphBlock(
        lay(p, direct),
        items,
        mark: RunStyle(markProps),
        styleId: style,
      );
      return const [];
    }

    final list = (direct['numId'] ?? fromStyle['numId']) as int?;
    final level = (direct['level'] ?? fromStyle['level'] ?? 0) as int;
    ListLabel? label;
    if (list != null && list != 0) {
      final l = _numbering.level(list, level);
      if (l != null) {
        p = lay(p, {
          for (final MapEntry(:key, :value) in l.paragraph.entries)
            if (const {'left', 'right', 'first', 'tabs'}.contains(key))
              key: value,
        });
        // Numbering that comes with the style: the style's indents count.
        if (direct['numId'] == null) p = lay(p, _styles.indentsOver(style));
        final number = _numbering.next(list, level);
        if (number.isNotEmpty || l.suffix == 'tab') {
          final look = lay({...markProps}..remove('under'), l.run);
          label = ListLabel(number, RunStyle(look), l.suffix, l.align);
        }
      }
    } else if (list == 0 && fromStyle['numId'] != null) {
      // Numbering switched off here.
      p = {...p}..remove('numId');
    }
    p = lay(p, direct);

    final items = [...?before?.items];
    _inlines(x.children, items, base, null);
    final mark = RunStyle(markProps);
    if (label != null && mark.hidden && items.isEmpty) label = null;
    final name = _styles.nameOf(style);
    final block = ParagraphBlock(
      p,
      items,
      mark: mark,
      label: label,
      styleId: style,
      heading: name.startsWith('heading ')
          ? int.tryParse(name.substring(8))
          : null,
    );
    // All of it hidden: not even a line.
    if (mark.hidden &&
        items.every(
          (i) =>
              i is MarkInline ||
              i is TextInline && i.style.hidden ||
              i is TabInline && i.style.hidden,
        )) {
      return const [];
    }
    return [block];
  }

  /// Fields under way, innermost last; they can go on over paragraphs.
  List<_Field> _fields = [];

  bool get _inInstruction => _fields.any((f) => !f.shown || f.replaced);

  String? get _fieldLink {
    for (final f in _fields.reversed) {
      if (f.link != null) return f.link;
    }
    return null;
  }

  static final _word = RegExp(r'"([^"]*)"|(\S+)');

  void _fieldStart(_Field f, List<Inline> out, RunStyle style) {
    final words = [
      for (final m in _word.allMatches(f.instruction.toString())) m[1] ?? m[2]!,
    ];
    if (words.isEmpty) return;
    final what = switch (words.first.toUpperCase()) {
      'PAGE' => 'page',
      'NUMPAGES' => 'pages',
      'SECTIONPAGES' => 'section',
      _ => null,
    };
    if (what != null) {
      if (what != 'page') doc.countsPages = true;
      f.replaced = true;
      f.what = what;
    } else if (words.first.toUpperCase() == 'HYPERLINK') {
      final i = words.indexOf(r'\l');
      final place = i > 0 && i + 1 < words.length ? words[i + 1] : null;
      final to = words
          .skip(1)
          .where((w) => !w.startsWith(r'\') && w != place)
          .firstOrNull;
      f.link = to ?? (place == null ? null : '#$place');
    }
  }

  void _fieldEnd(List<Inline> out, RunStyle style) {
    if (_fields.isEmpty) return;
    final f = _fields.removeLast();
    // Page numbers written without their last value.
    if (!f.shown) _fieldStart(f, out, style);
    if (f.what case final what? when !_inInstruction) {
      out.add(PageInline(what, f.style ?? style));
    }
    if (f.box case final ticked? when !_inInstruction) {
      out.add(TextInline(ticked ? '☒' : '☐', style));
    }
    if (f.entry case final chosen? when !_inInstruction) {
      out.add(TextInline(chosen, f.style ?? style));
    }
  }

  void _inlines(
    Iterable<Xml> children,
    List<Inline> out,
    Props base,
    String? link,
  ) {
    for (final x in children) {
      switch (x.name) {
        case 'w:r':
          _runItems(x, out, base, link);
        case 'w:hyperlink':
          final to = _relations(_part)[x['r:id']];
          final place = x['w:anchor'];
          _inlines(
            x.children,
            out,
            base,
            to != null && to.$2
                ? '${to.$1}${place == null ? '' : '#$place'}'
                : place == null
                ? link
                : '#$place',
          );
        case 'w:ins' || 'w:moveTo':
          doc.warnings.add(WordWarning.changes);
          _inlines(x.children, out, base, link);
        case 'w:del' || 'w:moveFrom':
          doc.warnings.add(WordWarning.changes);
        case 'w:smartTag' || 'w:customXml' || 'w:dir' || 'w:bdo':
          _inlines(x.children, out, base, link);
        case 'w:sdt':
          _inlines(
            x.child('w:sdtContent')?.children ?? const [],
            out,
            base,
            link,
          );
        case 'w:fldSimple':
          final f = _Field()..instruction.write(x['w:instr'] ?? '');
          _fields.add(f);
          final style = RunStyle(base);
          _fieldStart(f, out, style);
          f.shown = true;
          final kept = <Inline>[];
          if (f.what != null) {
            // The look of its last value.
            f.replaced = false;
            _inlines(x.children, kept, base, link);
            f.style = kept.whereType<TextInline>().firstOrNull?.style;
            f.replaced = true;
          } else {
            _inlines(x.children, out, base, link);
          }
          _fieldEnd(out, style);
        case 'w:bookmarkStart':
          if (x['w:name'] case final n?) out.add(MarkInline(n));
        case 'mc:AlternateContent':
          _inlines(_chosen(x)?.children ?? const [], out, base, link);
        case 'm:oMath' || 'm:oMathPara':
          doc.warnings.add(WordWarning.maths);
          out.add(
            TextInline(mathText(x), RunStyle(lay(base, {'font': 'Cambria'}))),
          );
      }
    }
  }

  /// The style of the run being read, in another font.
  late RunStyle Function(String font) _inFont;

  void _runItems(Xml r, List<Inline> out, Props base, String? link) {
    final props = _run(base, runProps(r.child('w:rPr'), _theme));
    final style = RunStyle(props);
    _inFont = (font) => RunStyle({...props, 'font': font});
    _runContent(r.children, out, style, link);
  }

  void _runContent(
    Iterable<Xml> children,
    List<Inline> out,
    RunStyle style,
    String? link,
  ) {
    for (final x in children) {
      switch (x.name) {
        case 'w:fldChar':
          switch (x['w:fldCharType']) {
            case 'begin':
              final f = _Field();
              final box = x.child('w:ffData')?.child('w:checkBox');
              if (box != null) {
                final on = box.child('w:checked') ?? box.child('w:default');
                f.box = on != null && isOn(on);
              }
              final list = x.child('w:ffData')?.child('w:ddList');
              if (list != null) {
                final all = list.all('w:listEntry').toList();
                final n = int.tryParse(
                  list.val('w:result') ?? list.val('w:default') ?? '',
                );
                f.entry = all.elementAtOrNull(n ?? 0)?['w:val'];
                f.replaced = f.entry != null;
              }
              _fields.add(f);
            case 'separate':
              final f = _fields.lastOrNull;
              if (f != null) {
                _fieldStart(f, out, style);
                f.shown = true;
              }
            case 'end':
              _fieldEnd(out, style);
          }
          continue;
        case 'w:instrText':
          final f = _fields.lastOrNull;
          if (f != null && !f.shown) f.instruction.write(x.text);
          continue;
      }
      if (_inInstruction) {
        final f = _fields.lastOrNull;
        if (f != null && f.replaced) f.style ??= style;
        continue;
      }
      if (style.hidden && x.name != 'w:lastRenderedPageBreak') continue;
      final to = link ?? _fieldLink;
      switch (x.name) {
        case 'w:t':
          final keep =
              x.attributes['xml:space'] == 'preserve' ||
              x.text.trim() == x.text;
          final t = (keep ? x.text : x.text.trim()).replaceAll(
            RegExp(r'[\n\r\t]+'),
            ' ',
          );
          if (t.isNotEmpty) out.add(TextInline(t, style, link: to));
        case 'w:tab':
          out.add(TabInline(style));
        case 'w:ptab':
          out.add(
            PlaceTabInline(
              style,
              x['w:alignment'] ?? 'left',
              x['w:leader'] ?? 'none',
            ),
          );
        case 'w:br':
          out.add(
            BreakInline(switch (x['w:type']) {
              'page' => BreakKind.page,
              'column' => BreakKind.column,
              _ => BreakKind.line,
            }, style),
          );
        case 'w:cr':
          out.add(BreakInline(BreakKind.line, style));
        case 'w:noBreakHyphen':
          out.add(TextInline('\u2011', style, link: to));
        case 'w:softHyphen':
          out.add(TextInline('\u00ad', style, link: to));
        case 'w:sym':
          final c = int.tryParse(x['w:char'] ?? '', radix: 16);
          if (c != null) {
            final font = x['w:font'];
            final look = font == null ? style : _inFont(font);
            out.add(TextInline(String.fromCharCode(c), look, link: to));
          }
        case 'w:pgNum':
          out.add(PageInline('page', style));
        case 'w:footnoteReference' || 'w:endnoteReference':
          _note(x, out, style);
        case 'w:footnoteRef' || 'w:endnoteRef':
          if (_noteNumber case final n?) out.add(TextInline(n, style));
        case 'w:drawing':
          final d = _drawing(x);
          if (d != null) out.add(DrawingInline(d, style, link: to));
        case 'w:pict' || 'w:object':
          final d = _oldDrawing(x);
          if (d != null) out.add(DrawingInline(d, style, link: to));
          if (x.name == 'w:object') doc.warnings.add(WordWarning.object);
        case 'mc:AlternateContent':
          _runContent(_chosen(x)?.children ?? const [], out, style, link);
        case 'w:ruby':
          for (final r in x.child('w:rubyBase')?.all('w:r') ?? const <Xml>[]) {
            _runContent(r.children, out, style, link);
          }
        case 'w:delText':
          doc.warnings.add(WordWarning.changes);
      }
    }
  }

  String? _noteNumber;

  void _note(Xml x, List<Inline> out, RunStyle style) {
    final end = x.name == 'w:endnoteReference';
    final n = (end ? _ends : _notes)[x['w:id']];
    if (n == null || _noteNumber != null) return;
    final number = end
        ? numberAs(++_endnotes, 'lowerRoman')
        : '${++_footnotes}';
    final shown = const {'1', 'true', 'on'}.contains(x['w:customMarkFollows'])
        ? ''
        : number;
    final was = _noteNumber;
    _noteNumber = number;
    final blocks = _inPart(
      end ? _endnotePart : _footnotePart,
      () => _blocks(n.children, const []),
    );
    _noteNumber = was;
    if (end) {
      doc.endnotes.addAll(blocks);
      if (shown.isNotEmpty) out.add(TextInline(shown, style));
    } else {
      out.add(NoteInline(shown, blocks, style));
    }
  }

  // ---- Tables ----

  TableBlock? _table(Xml x, List<Props> outer) {
    final pr = x.child('w:tblPr');
    final style = _styles.table(pr?.val('w:tblStyle'));
    final tables = [...?style.tables[''], ?pr];
    Xml? setting(String name) {
      for (final t in tables.reversed) {
        if (t.child(name) case final c?) return c;
      }
      return null;
    }

    final borders = <String, Edge>{};
    for (final t in tables) {
      borders.addAll(edges(t.child('w:tblBorders')));
    }
    List<double> padding(Xml? m, List<double> from) {
      double side(String a, String b, double normal) {
        final c = m?.child('w:$a') ?? m?.child('w:$b');
        if (c == null) return normal;
        return (twips(c['w:w']) ?? normal).clamp(0.0, 300.0);
      }

      return [
        side('left', 'start', from[0]),
        side('top', 'top', from[1]),
        side('right', 'end', from[2]),
        side('bottom', 'bottom', from[3]),
      ];
    }

    var room = const [5.4, 0.0, 5.4, 0.0];
    for (final t in tables) {
      room = padding(t.child('w:tblCellMar'), room);
    }

    final look = pr?.child('w:tblLook');
    bool shows(String name, int bit, {bool normal = false}) {
      final v = look?['w:$name'];
      if (v != null) return !const {'0', 'false', 'off'}.contains(v);
      final hex = int.tryParse(look?['w:val'] ?? '', radix: 16);
      return hex == null ? normal : hex & bit != 0;
    }

    final firstRow = shows('firstRow', 0x20, normal: true);
    final lastRow = shows('lastRow', 0x40);
    final firstColumn = shows('firstColumn', 0x80, normal: true);
    final lastColumn = shows('lastColumn', 0x100);
    final hBands = !shows('noHBand', 0x200);
    final vBands = !shows('noVBand', 0x400, normal: true);

    final rowsX = <Xml>[];
    void gather(Iterable<Xml> children) {
      for (final c in children) {
        if (c.name == 'w:tr') {
          final gone = c.child('w:trPr')?.child('w:del') != null;
          if (gone) doc.warnings.add(WordWarning.changes);
          if (!gone) rowsX.add(c);
        } else if (c.name == 'w:sdt') {
          gather(c.child('w:sdtContent')?.children ?? const []);
        } else if (c.name == 'w:customXml' || c.name == 'w:ins') {
          gather(c.children);
        }
      }
    }

    gather(x.children);
    if (rowsX.isEmpty) return null;
    final grid = [
      for (final g in x.child('w:tblGrid')?.all('w:gridCol') ?? const <Xml>[])
        (twips(g['w:w']) ?? 0).clamp(0.0, 3000.0),
    ];

    final rows = <RowBlock>[];
    var columns = grid.length;
    for (final (ri, r) in rowsX.indexed) {
      final trPr = r.child('w:trPr');
      final cellsX = <Xml>[];
      void cellsOf(Iterable<Xml> children) {
        for (final c in children) {
          if (c.name == 'w:tc') {
            cellsX.add(c);
          } else if (c.name == 'w:sdt') {
            cellsOf(c.child('w:sdtContent')?.children ?? const []);
          } else if (c.name == 'w:customXml') {
            cellsOf(c.children);
          }
        }
      }

      cellsOf(r.children);
      int spanOf(Xml c) =>
          (int.tryParse(c.child('w:tcPr')?.val('w:gridSpan') ?? '') ?? 1).clamp(
            1,
            200,
          );
      var column = (int.tryParse(trPr?.val('w:gridBefore') ?? '') ?? 0).clamp(
        0,
        200,
      );
      final total = column + cellsX.fold<int>(0, (n, c) => n + spanOf(c));
      columns = math.max(columns, total);
      final cells = <CellBlock>[];
      for (final (ci, c) in cellsX.indexed) {
        final tcPr = c.child('w:tcPr');
        final span = spanOf(c);
        final band = ri - (firstRow ? 1 : 0);
        final vBand = ci - (firstColumn ? 1 : 0);
        final top = firstRow && ri == 0;
        final low = lastRow && ri == rowsX.length - 1;
        final start = firstColumn && ci == 0;
        final end = lastColumn && ci == cellsX.length - 1;
        final parts = [
          if (vBands && vBand >= 0 && !start && !end)
            vBand ~/ style.columnBand % 2 == 0 ? 'band1Vert' : 'band2Vert',
          if (hBands && band >= 0 && !top && !low)
            band ~/ style.rowBand % 2 == 0 ? 'band1Horz' : 'band2Horz',
          if (start) 'firstCol',
          if (end) 'lastCol',
          if (top) 'firstRow',
          if (low) 'lastRow',
          if (top && end) 'neCell',
          if (top && start) 'nwCell',
          if (low && end) 'seCell',
          if (low && start) 'swCell',
        ];
        final cellBorders = <String, Edge>{};
        int? shade;
        String? valign;
        var pad = room;
        void take(Xml? t, {String part = ''}) {
          if (t == null) return;
          for (final MapEntry(:key, :value) in edges(
            t.child('w:tcBorders'),
          ).entries) {
            // In a row's or column's look, the inside lines are those
            // between its cells.
            if (key == 'insideV') {
              if (part.endsWith('Row') || part.endsWith('Horz')) {
                if (ci > 0) cellBorders['left'] = value;
                if (ci < cellsX.length - 1) cellBorders['right'] = value;
              }
            } else if (key == 'insideH') {
              if (part.endsWith('Col') || part.endsWith('Vert')) {
                if (ri > 0) cellBorders['top'] = value;
                if (ri < rowsX.length - 1) cellBorders['bottom'] = value;
              }
            } else if ((key == 'left' && ci > 0 ||
                    key == 'right' && ci < cellsX.length - 1) &&
                (part.endsWith('Row') || part.endsWith('Horz'))) {
              // The outside lines of a whole row: only at its ends.
            } else {
              cellBorders[key] = value;
            }
          }
          if (t.child('w:shd') case final s?) {
            final v = shading(s);
            shade = v < 0 ? null : v;
          }
          if (t.val('w:vAlign') case final v?) valign = v;
          if (t.child('w:tcMar') case final m?) pad = padding(m, pad);
        }

        for (final t in style.cells[''] ?? const <Xml>[]) {
          take(t);
        }
        for (final p in parts) {
          for (final t in style.tables[p] ?? const <Xml>[]) {
            final b = t.child('w:tblBorders');
            if (b != null) {
              take(Xml('w:tcPr')..content.add(_renamed(b)), part: p);
            }
          }
          for (final t in style.cells[p] ?? const <Xml>[]) {
            take(t, part: p);
          }
        }
        take(tcPr);
        final inside = [
          lay(outer.isEmpty ? const {} : outer[0], style.run(parts)),
          lay(outer.isEmpty ? const {} : outer[1], style.paragraph(parts)),
        ];
        final merge = tcPr?.child('w:vMerge');
        final wide = tcPr?.child('w:tcW');
        cells.add(
          CellBlock(
            column: column,
            span: span,
            blocks: _blocks(c.children, inside),
            padding: pad,
            borders: cellBorders,
            shade: shade,
            valign: valign ?? 'top',
            merge: merge == null
                ? null
                : merge['w:val'] == 'restart'
                ? 'restart'
                : 'continue',
            turn: switch (tcPr?.val('w:textDirection')) {
              'btLr' => 270,
              'tbRl' || 'tbRlV' || 'tb' => 90,
              _ => 0,
            },
            width: wide?['w:type'] == 'dxa' ? twips(wide?['w:w']) : null,
          ),
        );
        column += span;
      }
      final height = trPr?.child('w:trHeight');
      bool on(String name) {
        for (final t in [
          ...?style.rows[''],
          if (firstRow && ri == 0) ...?style.rows['firstRow'],
          ?trPr,
        ].reversed) {
          if (t.child(name) case final c?) return isOn(c);
        }
        return false;
      }

      if (cells.isNotEmpty) {
        rows.add(
          RowBlock(
            cells,
            height: (twips(height?['w:val']) ?? 0).clamp(0.0, 1600.0),
            exact: height?['w:hRule'] == 'exact',
            whole: on('w:cantSplit'),
            header: on('w:tblHeader'),
          ),
        );
      }
    }
    if (rows.isEmpty) return null;
    while (grid.length < columns) {
      grid.add(0);
    }
    final width = setting('w:tblW');
    final number = width?['w:w'];
    final percent = width?['w:type'] == 'pct' || (number ?? '').endsWith('%');
    final place = pr?.child('w:tblpPr');
    return TableBlock(
      rows,
      grid: grid,
      borders: borders,
      align: setting('w:jc')?['w:val'] ?? 'left',
      indent: switch (setting('w:tblInd')) {
        final i? when i['w:type'] != 'pct' => twips(i['w:w']) ?? 0,
        _ => 0,
      },
      width: width?['w:type'] == 'dxa' && !percent ? twips(number) : null,
      part: !percent
          ? null
          : number!.endsWith('%')
          ? (double.tryParse(number.replaceAll('%', '')) ?? 100) / 100
          : (double.tryParse(number) ?? 5000) / 5000,
      fixed: setting('w:tblLayout')?['w:type'] == 'fixed',
      rtl: switch (setting('w:bidiVisual')) {
        final b? => isOn(b),
        _ => false,
      },
      anchor: place == null
          ? null
          : Anchor(
              fromX: switch (place['w:horzAnchor']) {
                'page' => 'page',
                'margin' => 'margin',
                _ => 'column',
              },
              fromY: switch (place['w:vertAnchor']) {
                'page' => 'page',
                'text' => 'paragraph',
                _ => 'margin',
              },
              x: twips(place['w:tblpX']) ?? 0,
              y: twips(place['w:tblpY']) ?? 0,
              alignX: place['w:tblpXSpec'],
              alignY: place['w:tblpYSpec'],
              wrap: 'square',
              left: twips(place['w:leftFromText']) ?? 0,
              top: twips(place['w:topFromText']) ?? 0,
              right: twips(place['w:rightFromText']) ?? 0,
              bottom: twips(place['w:bottomFromText']) ?? 0,
            ),
    );
  }

  static Xml _renamed(Xml b) => Xml('w:tcBorders')..content.addAll(b.content);

  // ---- Pictures and shapes ----

  static double _emu(String? s) =>
      ((double.tryParse(s ?? '') ?? 0) / 12700).clamp(-4000.0, 4000.0);

  Drawing? _drawing(Xml x) {
    final inline = x.child('wp:inline');
    final box = inline ?? x.child('wp:anchor');
    if (box == null) return null;
    final size = box.child('wp:extent');
    final w = math.max(0.0, _emu(size?['cx']));
    final h = math.max(0.0, _emu(size?['cy']));
    Anchor? anchor;
    if (inline == null) {
      final ph = box.child('wp:positionH'), pv = box.child('wp:positionV');
      final simple = const {'1', 'true'}.contains(box['simplePos']);
      final at = box.child('wp:simplePos');
      final wrap = box.children
          .where((c) => c.name.startsWith('wp:wrap'))
          .firstOrNull;
      double? part(Xml? p, String name) {
        final t = p?.child(name)?.text;
        final n = double.tryParse(t ?? '');
        return n == null ? null : n / 100000;
      }

      anchor = Anchor(
        fromX: simple ? 'page' : ph?['relativeFrom'] ?? 'column',
        fromY: simple ? 'page' : pv?['relativeFrom'] ?? 'paragraph',
        x: simple ? _emu(at?['x']) : _emu(ph?.child('wp:posOffset')?.text),
        y: simple ? _emu(at?['y']) : _emu(pv?.child('wp:posOffset')?.text),
        alignX: ph?.child('wp:align')?.text.trim(),
        alignY: pv?.child('wp:align')?.text.trim(),
        partX: part(ph, 'wp14:pctPosHOffset'),
        partY: part(pv, 'wp14:pctPosVOffset'),
        wrap: switch (wrap?.name) {
          'wp:wrapSquare' || 'wp:wrapTight' || 'wp:wrapThrough' => 'square',
          'wp:wrapTopAndBottom' => 'topAndBottom',
          _ => 'none',
        },
        side: wrap?['wrapText'] ?? 'bothSides',
        behind: const {'1', 'true'}.contains(box['behindDoc']),
        left: _emu(box['distL']),
        top: _emu(box['distT']),
        right: _emu(box['distR']),
        bottom: _emu(box['distB']),
      );
    }
    final data = box.child('a:graphic')?.child('a:graphicData');
    final what = data?.children.firstOrNull;
    if (what == null) return null;
    return _graphic(what, w, h, anchor);
  }

  Drawing? _graphic(Xml x, double w, double h, Anchor? anchor) {
    switch (x.name) {
      case 'pic:pic':
        return _picture(x, w, h, anchor);
      case 'wps:wsp':
        return _shape(x, w, h, anchor);
      case 'wpg:wgp' || 'wpc:wpc' || 'wpg:grpSp':
        return _group(x, w, h, anchor);
      case 'c:chart':
        doc.warnings.add(WordWarning.charts);
        return _words(_chart(x), w, h, anchor, 'a chart');
      case 'dgm:relIds':
        doc.warnings.add(WordWarning.smartArt);
        final at = _relations(_part)[x['r:dm']];
        final data = at == null ? null : _extra(at.$1);
        final lines = [
          for (final p in data?.findAll('dgm:pt') ?? const <Xml>[])
            for (final t in p.child('dgm:t')?.all('a:p') ?? const <Xml>[])
              if (t.text.trim().isNotEmpty) '• ${t.text.trim()}',
        ];
        return _words(lines, w, h, anchor, 'a diagram');
      case 'mc:AlternateContent':
        final c = _chosen(x)?.children.firstOrNull;
        return c == null ? null : _graphic(c, w, h, anchor);
      default:
        doc.warnings.add(WordWarning.object);
        return Drawing(
          width: w,
          height: h,
          anchor: anchor,
          missing: 'something this can’t show',
        );
    }
  }

  /// A box with [lines] in it, for what can't be drawn.
  Drawing _words(
    List<String> lines,
    double w,
    double h,
    Anchor? anchor,
    String what,
  ) {
    if (lines.isEmpty) {
      return Drawing(width: w, height: h, anchor: anchor, missing: what);
    }
    final style = RunStyle({..._styles.defaultsR, 'size': 9.0});
    return Drawing(
      width: w,
      height: h,
      anchor: anchor,
      shape: 'rect',
      line: 0xa0a0a0,
      grows: true,
      blocks: [
        for (final l in lines.take(200))
          ParagraphBlock(const {}, [TextInline(l, style)], mark: style),
      ],
    );
  }

  List<String> _chart(Xml x) {
    final at = _relations(_part)[x['r:id']];
    final c = at == null || at.$2 ? null : _extra(at.$1);
    if (c == null) return const [];
    final title = c.find('c:title')?.findAll('a:t').map((t) => t.text).join();
    List<String> values(Xml? v) => [
      for (final p in v?.findAll('c:pt') ?? const <Xml>[])
        p.child('c:v')?.text.trim() ?? '',
    ];
    String tidy(String v) {
      final n = double.tryParse(v);
      if (n == null || !v.contains('.')) return v;
      return n.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
    }

    return [
      if (title != null && title.trim().isNotEmpty) title.trim(),
      for (final s in c.findAll('c:ser'))
        () {
          final name = values(s.child('c:tx')).join(' ');
          final of = values(s.child('c:cat') ?? s.child('c:xVal'));
          final v = values(s.child('c:val') ?? s.child('c:yVal'));
          return '${name.isEmpty ? '' : '$name: '}${[
            for (final (i, n) in v.indexed) '${i < of.length ? '${of[i]} ' : ''}${tidy(n)}', //
          ].join(', ')}';
        }(),
    ];
  }

  Drawing _picture(Xml x, double w, double h, Anchor? anchor) {
    final fill = x.child('pic:blipFill');
    final blip = fill?.child('a:blip');
    final at = _relations(_part)[blip?['r:embed'] ?? ''];
    final cut = fill?.child('a:srcRect');
    double side(String k) =>
        ((double.tryParse(cut?[k] ?? '') ?? 0) / 100000).clamp(-1.0, .99);
    final sp = x.child('pic:spPr');
    final xfrm = sp?.child('a:xfrm');
    final line = sp?.child('a:ln');
    final found = at != null && !at.$2 && _zip.has(at.$1);
    if (!found) doc.warnings.add(WordWarning.linked);
    return Drawing(
      width: w,
      height: h,
      picture: found ? at.$1 : null,
      missing: found ? null : 'a picture that isn’t in the file',
      crop: [side('l'), side('t'), side('r'), side('b')],
      turn: (double.tryParse(xfrm?['rot'] ?? '') ?? 0) / 60000,
      flipX: const {'1', 'true'}.contains(xfrm?['flipH']),
      flipY: const {'1', 'true'}.contains(xfrm?['flipV']),
      line: _theme.fill(line?.child('a:solidFill')),
      lineWidth: line?['w'] == null ? .75 : _emu(line?['w']).clamp(.1, 50),
      anchor: anchor,
    );
  }

  static const _plainShapes = {
    'rect', 'flowChartProcess', 'ellipse', 'flowChartConnector', //
    'roundRect', 'line', 'straightConnector1', 'triangle', 'diamond',
    'flowChartDecision', 'flowChartAlternateProcess', 'textBox',
  };

  Drawing _shape(Xml x, double w, double h, Anchor? anchor) {
    final sp = x.child('wps:spPr') ?? x.child('dsp:spPr');
    final xfrm = sp?.child('a:xfrm');
    final kind = sp?.child('a:prstGeom')?['prst'];
    if (kind == null
        ? sp?.child('a:custGeom') != null
        : !_plainShapes.contains(kind)) {
      doc.warnings.add(WordWarning.shapes);
    }
    final look = x.child('wps:style');
    final ln = sp?.child('a:ln');
    int? fill = _theme.fill(sp?.child('a:solidFill'));
    if (fill == null && sp?.child('a:gradFill') != null) {
      final stop = sp!.child('a:gradFill')!.find('a:gs');
      fill = stop == null ? null : _theme.fill(stop);
    }
    if (fill == null && sp?.child('a:noFill') == null) {
      final ref = look?.child('a:fillRef');
      if (ref != null && ref['idx'] != '0') fill = _theme.fill(ref);
    }
    int? line = _theme.fill(ln?.child('a:solidFill'));
    if (line == null && ln?.child('a:noFill') == null) {
      final ref = look?.child('a:lnRef');
      if (ref != null && ref['idx'] != '0') line = _theme.fill(ref);
    }
    final body = x.child('wps:bodyPr');
    double inset(String k, double normal) =>
        body?[k] == null ? normal : _emu(body?[k]).clamp(0, 300);
    final text = x.child('wps:txbx')?.child('w:txbxContent');
    final color = look?.child('a:fontRef');
    final light = color == null ? null : _theme.fill(color);
    return Drawing(
      width: w,
      height: h,
      shape: kind ?? 'rect',
      fill: fill,
      line: line,
      lineWidth: ln?['w'] == null ? .75 : _emu(ln?['w']).clamp(.1, 50),
      dash: switch (ln?.child('a:prstDash')?['val']) {
        null || 'solid' => false,
        _ => true,
      },
      arrowStart: _arrow(ln?.child('a:headEnd')),
      arrowEnd: _arrow(ln?.child('a:tailEnd')),
      turn: (double.tryParse(xfrm?['rot'] ?? '') ?? 0) / 60000,
      flipX: const {'1', 'true'}.contains(xfrm?['flipH']),
      flipY: const {'1', 'true'}.contains(xfrm?['flipV']),
      blocks: text == null
          ? const []
          : _blocks(text.children, [
              light == null ? const {} : {'color': light},
              const {},
            ]),
      inset: [
        inset('lIns', 7.2),
        inset('tIns', 3.6),
        inset('rIns', 7.2),
        inset('bIns', 3.6),
      ],
      valign: switch (body?['anchor']) {
        'ctr' => 'center',
        'b' => 'bottom',
        _ => 'top',
      },
      grows: body?.child('a:spAutoFit') != null,
      anchor: anchor,
    );
  }

  static bool _arrow(Xml? x) => x != null && (x['type'] ?? 'none') != 'none';

  Drawing _group(Xml x, double w, double h, Anchor? anchor) {
    final xfrm = x.child('wpg:grpSpPr')?.child('a:xfrm');
    final from = xfrm?.child('a:chOff'), size = xfrm?.child('a:chExt');
    final ox = _emu(from?['x']), oy = _emu(from?['y']);
    final cw = _emu(size?['cx']), ch = _emu(size?['cy']);
    final sx = cw > 0 ? w / cw : 1.0, sy = ch > 0 ? h / ch : 1.0;
    final parts = <(double, double, Drawing)>[];
    if (_deep > 24) return Drawing(width: w, height: h);
    _deep++;
    for (final c in x.children) {
      final part = c.name == 'mc:AlternateContent'
          ? _chosen(c)?.children.firstOrNull
          : c;
      if (part == null) continue;
      final t =
          (part.child('wps:spPr') ??
                  part.child('pic:spPr') ??
                  part.child('wpg:grpSpPr') ??
                  part.child('wpg:xfrm'))
              ?.child('a:xfrm') ??
          part.child('wpg:xfrm');
      if (!const {
        'wps:wsp',
        'pic:pic',
        'wpg:grpSp',
        'wpg:graphicFrame',
      }.contains(part.name)) {
        continue;
      }
      final off = t?.child('a:off'), ext = t?.child('a:ext');
      final pw = _emu(ext?['cx']) * sx, ph = _emu(ext?['cy']) * sy;
      final d = part.name == 'wpg:graphicFrame'
          ? switch (part.find('a:graphicData')?.children.firstOrNull) {
              final g? => _graphic(g, pw, ph, null),
              _ => null,
            }
          : _graphic(part, pw, ph, null);
      if (d != null) {
        parts.add((
          (_emu(off?['x']) - ox) * sx,
          (_emu(off?['y']) - oy) * sy,
          d,
        ));
      }
    }
    _deep--;
    return Drawing(
      width: w,
      height: h,
      turn: (double.tryParse(xfrm?['rot'] ?? '') ?? 0) / 60000,
      parts: parts,
      anchor: anchor,
    );
  }

  /// Pictures and boxes written the old way (VML), as Word 2007 did.
  Drawing? _oldDrawing(Xml x) {
    final s = x.children.where(_isOldShape).firstOrNull;
    return s == null ? null : _oldShape(s);
  }

  static bool _isOldShape(Xml x) => const {
    'v:shape', 'v:rect', 'v:roundrect', 'v:oval', 'v:line', 'v:group', //
  }.contains(x.name);

  static Map<String, String> _oldStyle(Xml s) => {
    for (final p in (s['style'] ?? '').split(';'))
      if (p.contains(':'))
        p.substring(0, p.indexOf(':')).trim().toLowerCase(): p
            .substring(p.indexOf(':') + 1)
            .trim(),
  };

  static final _plainNumber = RegExp(r'^\s*[-+]?[\d.]+');

  /// "100,50" as numbers.
  static (double, double) _pair(String? s, double normal) {
    final [x, y, ...] = [...(s ?? '').split(','), '', ''];
    double number(String v) =>
        double.tryParse(_plainNumber.stringMatch(v) ?? '') ?? normal;
    return (number(x), number(y));
  }

  /// What's in an old group: each part measured in the group's own units.
  List<(double, double, Drawing)> _oldParts(Xml group, double w, double h) {
    if (_deep > 24) return const [];
    _deep++;
    final (ox, oy) = _pair(group['coordorigin'], 0);
    final (cw, ch) = _pair(group['coordsize'], 1000);
    final sx = cw > 0 ? w / cw : 1.0, sy = ch > 0 ? h / ch : 1.0;
    final out = <(double, double, Drawing)>[];
    for (final c in group.children) {
      if (!_isOldShape(c)) continue;
      final style = _oldStyle(c);
      double of(String k) => _pair(style[k], 0).$1;
      var (x, y) = (of('left'), of('top'));
      var (pw, ph) = (of('width').abs(), of('height').abs());
      var up = false;
      if (c.name == 'v:line') {
        final (ax, ay) = _pair(c['from'], 0);
        final (bx, by) = _pair(c['to'], 0);
        (x, y) = (math.min(ax, bx), math.min(ay, by));
        (pw, ph) = ((ax - bx).abs(), (ay - by).abs());
        up = (bx - ax) * (by - ay) < 0;
      }
      final d = _oldShape(c, size: (pw * sx, ph * sy), up: up);
      out.add(((x - ox) * sx, (y - oy) * sy, d));
    }
    _deep--;
    return out;
  }

  /// [size]: of one in a group. [up]: a line from the foot up.
  Drawing _oldShape(Xml s, {(double, double)? size, bool up = false}) {
    final style = _oldStyle(s);
    double length(String? v, [double normal = 0]) {
      if (v == null) return normal;
      final n = double.tryParse(v);
      return (n ?? twips(v) ?? normal).clamp(-4000.0, 4000.0);
    }

    final w = size?.$1 ?? length(style['width']).abs();
    final h = size?.$2 ?? length(style['height']).abs();
    // A line across the page: "Insert > Horizontal line".
    if (const {'t', 'true'}.contains(s['o:hr'])) {
      return Drawing(
        width: w == 0 ? 10000 : w,
        height: math.max(h, 1.5),
        shape: 'rect',
        fill: _named(s['fillcolor']) ?? 0xa0a0a0,
      );
    }
    final floats = size == null && style['position'] == 'absolute';
    final wrap = s.child('w10:wrap')?['type'];
    final anchor = !floats
        ? null
        : Anchor(
            fromX: switch (style['mso-position-horizontal-relative']) {
              'page' => 'page',
              'margin' => 'margin',
              _ => 'column',
            },
            fromY: switch (style['mso-position-vertical-relative']) {
              'page' => 'page',
              'margin' => 'margin',
              _ => 'paragraph',
            },
            x: length(style['margin-left']) + length(style['left']),
            y: length(style['margin-top']) + length(style['top']),
            alignX: _align(style['mso-position-horizontal']),
            alignY: _align(style['mso-position-vertical']),
            wrap: switch (wrap) {
              'square' || 'tight' || 'through' => 'square',
              'topAndBottom' => 'topAndBottom',
              _ => 'none',
            },
            behind: (style['z-index'] ?? '').startsWith('-'),
            left: 9,
            right: 9,
          );
    final image = s.child('v:imagedata');
    if (image != null) {
      final at = _relations(_part)[image['r:id'] ?? ''];
      final found = at != null && !at.$2 && _zip.has(at.$1);
      if (!found) doc.warnings.add(WordWarning.linked);
      return Drawing(
        width: w,
        height: h,
        picture: found ? at.$1 : null,
        missing: found ? null : 'a picture that isn’t in the file',
        anchor: anchor,
      );
    }
    if (s.name == 'v:group') {
      doc.warnings.add(WordWarning.shapes);
      return Drawing(
        width: w,
        height: h,
        turn: _oldTurn(style['rotation']),
        parts: _oldParts(s, w, h),
        anchor: anchor,
      );
    }
    final box = s.child('v:textbox')?.child('w:txbxContent');
    final words = s.child('v:textpath')?['string'];
    if (s.name == 'v:shape' && box == null) {
      doc.warnings.add(WordWarning.shapes);
    }
    bool off(String? v) => const {'f', 'false'}.contains(v);
    final style0 = RunStyle({
      ..._styles.defaultsR,
      'color': 0xc0c0c0,
      // Words drawn as a shape ("DRAFT" behind the text): as big as fits.
      'size': words == null
          ? 10.0
          : math.min(h, w / math.max(1, words.length) * 1.7).clamp(4.0, 400.0),
    });
    return Drawing(
      width: w,
      height: h,
      shape: switch (s.name) {
        'v:oval' => 'ellipse',
        'v:roundrect' => 'roundRect',
        'v:line' => 'line',
        _ => 'rect',
      },
      fill: words != null || off(s['filled'])
          ? null
          : _named(s['fillcolor']) ?? (box == null ? null : 0xffffff),
      line: words != null || off(s['stroked'])
          ? null
          : _named(s['strokecolor']) ?? 0,
      lineWidth: length(s['strokeweight'], .75).clamp(.1, 50),
      turn: _oldTurn(style['rotation']),
      flipY: up,
      blocks: words != null
          ? [
              ParagraphBlock(
                const {'align': 'center'},
                [TextInline(words, style0)],
                mark: style0,
              ),
            ]
          : box == null
          ? const []
          : _blocks(box.children, const []),
      inset: words != null ? const [0, 0, 0, 0] : const [7.2, 3.6, 7.2, 3.6],
      valign: words != null ? 'center' : 'top',
      anchor: anchor,
    );
  }

  /// Degrees, or 65536ths of one ("5898240fd").
  static double _oldTurn(String? s) {
    final n = _pair(s, 0).$1;
    return s != null && s.endsWith('fd') ? n / 65536 : n;
  }

  static String? _align(String? s) => s == null || s == 'absolute' ? null : s;

  static int? _named(String? s) {
    if (s == null) return null;
    final c = s.split(' ').first.toLowerCase();
    if (c.startsWith('#')) {
      final h = c.substring(1);
      return colour(h.length == 3 ? h.split('').map((x) => x * 2).join() : h);
    }
    return const {
      'black': 0,
      'white': 0xffffff,
      'red': 0xff0000,
      'blue': 0x0000ff,
      'green': 0x008000,
      'yellow': 0xffff00,
      'gray': 0x808080,
      'silver': 0xc0c0c0,
      'navy': 0x000080,
      'maroon': 0x800000,
    }[c];
  }
}

class _Field {
  final instruction = StringBuffer();

  /// Past its instruction: what follows is what it shows.
  bool shown = false;

  /// What it shows is worked out here instead.
  bool replaced = false;
  String? what;
  String? link;
  bool? box;

  /// The one chosen in an old form's list.
  String? entry;
  RunStyle? style;
}

/// A letter of an old symbol font as the ordinary one that looks like it.
String symbol(String font, int code) {
  final c = code >= 0xf000 && code < 0xf100 ? code - 0xf000 : code;
  final f = font.toLowerCase();
  if (f.startsWith('wingdings 2')) {
    return const {0x50: '✓', 0x52: '☑', 0x54: '☒', 0xa3: '☐'}[c] ?? '•';
  }
  if (f.startsWith('wingdings')) {
    return const {
          0x6c: '●', 0x6d: '○', 0x6e: '■', 0x6f: '□', 0x71: '□', //
          0x72: '□', 0x74: '◆', 0x75: '◆', 0x76: '◆', 0x77: '◆',
          0x9f: '•', 0xa7: '▪', 0xa8: '☐', 0xd8: '➢', 0xe0: '→',
          0xdf: '←', 0xe1: '↑', 0xe2: '↓', 0xe8: '➢', 0xf0: '→',
          0xfb: '✗', 0xfc: '✓', 0xfd: '☒', 0xfe: '☑', 0x4a: '☺',
          0x28: '☎', 0x29: '☎', 0x2a: '✉', 0x20: ' ', 0x73: '◆',
        }[c] ??
        '•';
  }
  if (f.startsWith('webdings')) {
    return const {0x61: '✓', 0x72: '✗', 0x63: '□', 0x67: '■', 0x6e: '●'}[c] ??
        '•';
  }
  if (f == 'symbol') {
    const greek =
        'ΑΒΧΔΕΦΓΗΙϑΚΛΜΝΟΠΘΡΣΤΥςΩΞΨΖ'
        '[∴]⊥_‾'
        'αβχδεφγηιϕκλμνοπθρστυϖωξψζ';
    if (c >= 0x41 && c < 0x41 + greek.length) return greek[c - 0x41];
    return const {
          0xb7: '•', 0xa3: '≤', 0xb3: '≥', 0xb1: '±', 0xb4: '×', //
          0xb8: '÷', 0xb9: '≠', 0xbb: '≈', 0xa5: '∞', 0xae: '→',
          0xac: '←', 0xad: '↑', 0xaf: '↓', 0xd6: '√', 0xe5: '∑',
          0xb0: '°', 0xd7: '⋅', 0xf2: '∫', 0xa7: '♣', 0xa8: '♦',
          0xa9: '♥', 0xaa: '♠', 0xd2: '®', 0xd3: '©', 0xd4: '™',
        }[c] ??
        (c >= 0x20 && c < 0x7f ? String.fromCharCode(c) : '•');
  }
  return code >= 0xe000 && code < 0xf900 ? '•' : String.fromCharCode(code);
}

/// An equation on one line: "(a + b)/2", "x^2", "√(x)".
String mathText(Xml x) {
  String all(Iterable<Xml> c) => c.map(mathText).join();
  String part(String name) => switch (x.child(name)) {
    final c? => mathText(c),
    _ => '',
  };
  String held(String s) => s.length > 1 ? '($s)' : s;
  switch (x.name) {
    case 'm:t' || 'w:t':
      return x.text;
    case 'm:f':
      return '${held(part('m:num'))}/${held(part('m:den'))}';
    case 'm:sSup':
      return '${part('m:e')}^${held(part('m:sup'))}';
    case 'm:sSub':
      return '${part('m:e')}_${held(part('m:sub'))}';
    case 'm:sSubSup':
      return '${part('m:e')}_${held(part('m:sub'))}^${held(part('m:sup'))}';
    case 'm:rad':
      final n = part('m:deg');
      return '${n.isEmpty ? '√' : '$n√'}(${part('m:e')})';
    case 'm:nary':
      final sign = x.child('m:naryPr')?.child('m:chr')?['m:val'] ?? '∫';
      final a = part('m:sub'), b = part('m:sup');
      return '$sign${a.isEmpty ? '' : '_${held(a)}'}'
          '${b.isEmpty ? '' : '^${held(b)}'} ${part('m:e')}';
    case 'm:d':
      final p = x.child('m:dPr');
      final a = p?.child('m:begChr')?['m:val'] ?? '(';
      final b = p?.child('m:endChr')?['m:val'] ?? ')';
      final s = p?.child('m:sepChr')?['m:val'] ?? '|';
      return '$a${x.all('m:e').map(mathText).join(s)}$b';
    case 'm:m':
      return '[${x.all('m:mr').map((r) => r.all('m:e').map(mathText).join(', ')).join('; ')}]';
    case 'm:func':
      return '${part('m:fName')} ${part('m:e')}';
    default:
      return x.name.endsWith('Pr') ? '' : all(x.children);
  }
}
