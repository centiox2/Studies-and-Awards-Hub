import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../pictures.dart';
import 'page_layout.dart';
import 'page_reader.dart' show Placed;

/// A page to write: how big it was, and what's on it.
class DocxPage {
  DocxPage(this.width, this.height, this.blocks, this.pictures);
  final double width;
  final double height;
  final List<Block> blocks;

  /// The file of each picture that could be read (JPEG).
  final Map<PictureBlock, Uint8List> pictures;
}

/// [pages] as a Word document: real paragraphs and tables, to be changed.
Uint8List writeDocx(List<DocxPage> pages, {required String title}) =>
    _Docx(pages, title).write();

class _Docx {
  _Docx(this.pages, this.title);
  final List<DocxPage> pages;
  final String title;

  final _body = StringBuffer();
  final _media = <(String, Uint8List)>[];
  final _held = <Uint8List, int>{};
  int _drawn = 0;

  /// How big the most of the writing is.
  late final double _usual = () {
    final sizes = <double, int>{};
    for (final p in pages) {
      for (final b in p.blocks.whereType<Paragraph>()) {
        for (final s in b.spans) {
          sizes[s.size] = (sizes[s.size] ?? 0) + s.text.length;
        }
      }
    }
    if (sizes.isEmpty) return 11.0;
    return sizes.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }();

  static String _x(String s) =>
      const HtmlEscape(HtmlEscapeMode.attribute)
          .convert(s.replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'), ''));

  /// Points as twentieths.
  static int _t(double pt) => (pt * 20).round();

  /// How tall a line in this font is, for its size.
  static double _tall(String font) => switch (font) {
    'Calibri' => 1.22,
    'Cambria' => 1.17,
    'Verdana' => 1.215,
    'Georgia' => 1.136,
    'Courier New' => 1.133,
    'Segoe UI' => 1.33,
    _ => 1.15,
  };

  /// How far down the page [p] goes, written out.
  static double _height(Paragraph p) {
    var one = 0.0;
    for (final s in p.spans) {
      one = math.max(one, s.size * _tall(s.font));
    }
    return p.lines * math.max(one, p.step ?? 0);
  }

  static String _hex(int c) => c.toRadixString(16).padLeft(6, '0');

  Uint8List write() {
    // Pages of one size go together, with room for them all.
    var from = 0;
    while (from < pages.length) {
      var to = from + 1;
      bool same(DocxPage a, DocxPage b) =>
          (a.width - b.width).abs() < 2 && (a.height - b.height).abs() < 2;
      while (to < pages.length && same(pages[from], pages[to])) {
        to++;
      }
      _section(pages.sublist(from, to), last: to == pages.length);
      from = to;
    }
    const w =
        'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"'
        ' xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/'
        'relationships" xmlns:wp="http://schemas.openxmlformats.org/'
        'drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.'
        'openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.'
        'openxmlformats.org/drawingml/2006/picture"';
    const head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
    const types = 'http://schemas.openxmlformats.org/package/2006/';
    const rel =
        'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
    const kind =
        'application/vnd.openxmlformats-officedocument.wordprocessingml';
    Uint8List text(String s) => utf8.encode(s);
    return zipOf([
      (
        '[Content_Types].xml',
        text(
          '$head<Types xmlns="${types}content-types">'
          '<Default Extension="rels" ContentType="application/vnd.'
          'openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Default Extension="jpg" ContentType="image/jpeg"/>'
          '<Override PartName="/word/document.xml" ContentType="$kind.'
          'document.main+xml"/>'
          '<Override PartName="/word/styles.xml" ContentType="$kind.'
          'styles+xml"/>'
          '<Override PartName="/word/settings.xml" ContentType="$kind.'
          'settings+xml"/>'
          '<Override PartName="/docProps/core.xml" ContentType="application/'
          'vnd.openxmlformats-package.core-properties+xml"/></Types>',
        ),
      ),
      (
        '_rels/.rels',
        text(
          '$head<Relationships xmlns="${types}relationships">'
          '<Relationship Id="rId1" Type="$rel/officeDocument" '
          'Target="word/document.xml"/>'
          '<Relationship Id="rId2" Type="${types}relationships/metadata/'
          'core-properties" Target="docProps/core.xml"/></Relationships>',
        ),
      ),
      (
        'docProps/core.xml',
        text(
          '$head<cp:coreProperties xmlns:cp="${types}metadata/'
          'core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '<dc:title>${_x(title)}</dc:title></cp:coreProperties>',
        ),
      ),
      (
        'word/document.xml',
        text('$head<w:document $w><w:body>$_body</w:body></w:document>'),
      ),
      (
        'word/styles.xml',
        text(
          '$head<w:styles $w><w:docDefaults><w:rPrDefault><w:rPr>'
          '<w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri"/>'
          '<w:sz w:val="22"/><w:szCs w:val="22"/><w:lang w:val="en-GB"/>'
          '</w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing '
          'w:before="0" w:after="0"/></w:pPr></w:pPrDefault></w:docDefaults>'
          '<w:style w:type="paragraph" w:default="1" w:styleId="Normal">'
          '<w:name w:val="Normal"/><w:qFormat/></w:style>'
          '<w:style w:type="table" w:default="1" w:styleId="TableNormal">'
          '<w:name w:val="Normal Table"/><w:tblPr><w:tblInd w:w="0" '
          'w:type="dxa"/><w:tblCellMar><w:top w:w="0" w:type="dxa"/>'
          '<w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/>'
          '<w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr>'
          '</w:style></w:styles>',
        ),
      ),
      (
        'word/settings.xml',
        text(
          '$head<w:settings $w><w:compat><w:compatSetting '
          'w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/'
          'office/word" w:val="15"/></w:compat></w:settings>',
        ),
      ),
      (
        'word/_rels/document.xml.rels',
        text(
          '$head<Relationships xmlns="${types}relationships">'
          '<Relationship Id="rId1" Type="$rel/styles" Target="styles.xml"/>'
          '<Relationship Id="rId2" Type="$rel/settings" '
          'Target="settings.xml"/>'
          '${[
            for (var i = 0; i < _media.length; i++) '<Relationship Id="pic$i" Type="$rel/image" '
                  'Target="media/${_media[i].$1}"/>', //
          ].join()}</Relationships>',
        ),
      ),
      for (final (name, bytes) in _media) ('word/media/$name', bytes),
    ], pack: (name) => !name.endsWith('.jpg'));
  }

  static (double, double) _across(Block b) => switch (b) {
    Paragraph() => (b.left + math.min(0, b.first), b.right),
    TableBlock() => (b.xs.first, b.xs.last),
    PictureBlock(:final picture) => (
      picture.left,
      picture.left + picture.width,
    ),
  };

  void _section(List<DocxPage> some, {required bool last}) {
    final width = some.first.width, height = some.first.height;
    var left = width, top = height, right = 0.0, low = 0.0;
    for (final p in some) {
      for (final b in p.blocks) {
        if (b is Paragraph && b.ruled) continue;
        final (l, r) = _across(b);
        left = math.min(left, l);
        right = math.max(right, r);
        top = math.min(top, b.top);
        low = math.max(low, b.bottom);
      }
    }
    left = left.clamp(18, width * .3);
    top = top.clamp(18, height * .25);
    right = right.clamp(width * .7, width - 18);
    for (final (i, p) in some.indexed) {
      _page(p, left, top, right, breaks: i > 0);
    }
    final wide = width > height;
    final section =
        '<w:sectPr><w:pgSz w:w="${_t(width)}" w:h="${_t(height)}"'
        '${wide ? ' w:orient="landscape"' : ''}/><w:pgMar '
        'w:top="${_t(top)}" w:right="${_t(width - right)}" '
        // Room to spare: letters here aren't all exactly as tall.
        'w:bottom="${_t((height - low - 24).clamp(6, 20))}" w:left="${_t(left)}" w:header="284" '
        'w:footer="284" w:gutter="0"/></w:sectPr>';
    _body.write(last ? section : '<w:p><w:pPr>$section</w:pPr></w:p>');
  }

  void _page(
    DocxPage page,
    double left,
    double top,
    double right, {
    required bool breaks,
  }) {
    var foot = top;
    var first = breaks;
    // Tables with writing beside them stay where they are too.
    final apart = <TableBlock>[
      for (final t in page.blocks.whereType<TableBlock>())
        if (page.blocks.any(
          (o) =>
              o is Paragraph &&
              !o.ruled &&
              o.top < t.bottom - 3 &&
              o.bottom > t.top + 3 &&
              (o.left > t.xs.last - 3 || o.right < t.xs.first + 3),
        ))
          t,
    ];
    if (apart.isNotEmpty) {
      for (final t in apart) {
        // Something between two of them, or they'd be one.
        _body.write(_sliver(20, first ? '<w:pageBreakBefore/>' : ''));
        first = false;
        _table(t, page, left, stays: true);
      }
      foot += apart.length;
    }
    // Pictures beside writing stay where they are on the page.
    final beside = <PictureBlock>[];
    final flow = <Block>[];
    for (final b in page.blocks) {
      if (b is PictureBlock) {
        if (!page.pictures.containsKey(b)) continue;
        final near = page.blocks.any(
          (o) =>
              o != b &&
              !(o is Paragraph && o.ruled) &&
              o.top < b.bottom - 3 &&
              o.bottom > b.top + 3,
        );
        (near ? beside : flow).add(b);
      } else if (!apart.contains(b)) {
        flow.add(b);
      }
    }
    var held = [for (final b in beside) _anchor(b.picture, page.pictures[b]!)]
        .join();
    String start() {
      final s = first ? '<w:pageBreakBefore/>' : '';
      first = false;
      return s;
    }

    if (flow.isEmpty && apart.isNotEmpty) {
      _body.write(_sliver(20, '', held));
      return;
    }
    if (flow.isEmpty && (held.isNotEmpty || breaks)) {
      _body.write('<w:p><w:pPr>${start()}</w:pPr>$held</w:p>');
      return;
    }
    Block? before;
    for (final b in flow) {
      // The next column: from its own top.
      if (b.top < foot - 40) foot = b.top;
      final gap = math.max(0.0, b.top - foot);
      switch (b) {
        case Paragraph():
          _paragraph(_body, b, gap, left, right, start: start(), held: held);
          held = '';
        case PictureBlock():
          _body.write(
            '<w:p><w:pPr>${start()}<w:spacing w:before="${_t(gap)}"/>'
            '<w:ind w:left="${_t(math.max(0, b.picture.left - left))}"/>'
            '</w:pPr>$held${_inline(b.picture, page.pictures[b]!)}</w:p>',
          );
          held = '';
        case TableBlock():
          // Two tables after each other would become one, and a page or a
          // gap can't start with a table.
          if (first || held.isNotEmpty || gap > 1 || before is TableBlock) {
            _body.write(_sliver(math.max(20, _t(gap)), start(), held));
            held = '';
          }
          _table(b, page, left);
      }
      before = b;
      // Where this ends in Word, not where it did: what it's off by comes
      // out of the next gap, or a full page would run over.
      foot += gap;
      foot += switch (b) {
        Paragraph() => b.ruled ? 0 : _height(b),
        _ => b.bottom - b.top,
      };
    }
    if (before is TableBlock) _body.write(_sliver(20, ''));
  }

  /// A paragraph with nothing in it, [line] twentieths of a point tall.
  static String _sliver(int line, String start, [String held = '']) =>
      '<w:p><w:pPr>$start<w:spacing w:line="$line" w:lineRule="exact"/>'
      '<w:rPr><w:sz w:val="2"/></w:rPr></w:pPr>$held</w:p>';

  /// [left] and [right]: where writing in it can go, on the page.
  void _paragraph(
    StringBuffer out,
    Paragraph p,
    double gap,
    double left,
    double right, {
    String start = '',
    String held = '',
    bool cell = false,
  }) {
    out.write('<w:p><w:pPr>$start');
    if (p.ruled) {
      out.write(
        '<w:pBdr><w:bottom w:val="single" w:sz="6" w:space="0" '
        'w:color="808080"/></w:pBdr><w:spacing w:before="0" w:line="'
        '${math.max(20, _t(gap))}" w:lineRule="exact"/><w:rPr>'
        '<w:sz w:val="2"/></w:rPr></w:pPr>$held</w:p>',
      );
      return;
    }
    if (p.tabs.isNotEmpty) {
      out.write(
        '<w:tabs>${[for (final (i, t) in p.tabs.indexed)
          if (i == p.tabs.length - 1 && p.tabEnd != null) '<w:tab w:val="right" w:pos="${_t(math.min(p.tabEnd!, right) - left)}"/>' else if (t - left > 1) '<w:tab w:val="left" w:pos="${_t(t - left)}"/>'].join()}</w:tabs>',
      );
    }
    final step = p.step;
    out.write('<w:spacing w:before="${_t(gap)}"');
    if (step != null && step > p.size) {
      out.write(' w:line="${_t(step)}" w:lineRule="atLeast"');
    }
    out.write('/>');
    final beside = p.align == Aligned.left || p.align == Aligned.both;
    final l = math.max(0.0, (beside ? p.left : p.from) - left);
    // A column's writing stays as wide as the column.
    final r = right - p.to > 20 && !cell && p.step != null || !beside
        ? math.max(0.0, right - p.to)
        : 0.0;
    if (l > 1 || r > 1 || p.first.abs() > 1) {
      out.write('<w:ind w:left="${_t(l)}"');
      if (r > 1) out.write(' w:right="${_t(r)}"');
      if (p.first > 1) out.write(' w:firstLine="${_t(p.first)}"');
      if (p.first < -1) {
        out.write(' w:hanging="${_t(math.min(-p.first, l))}"');
      }
      out.write('/>');
    }
    if (p.align != Aligned.left) {
      out.write(
        '<w:jc w:val="${switch (p.align) {
          Aligned.centre => 'center',
          Aligned.right => 'right',
          _ => 'both',
        }}"/>',
      );
    }
    if (!cell && p.size > _usual * 1.18 && p.text.length < 160) {
      out.write('<w:outlineLvl w:val="${p.size > _usual * 1.6 ? 0 : 1}"/>');
    }
    out.write('</w:pPr>$held');
    for (final s in p.spans) {
      out.write(
        '<w:r><w:rPr><w:rFonts w:ascii="${_x(s.font)}" '
        'w:hAnsi="${_x(s.font)}" w:cs="${_x(s.font)}"/>'
        '${s.bold ? '<w:b/>' : ''}${s.italic ? '<w:i/>' : ''}'
        '${s.struck ? '<w:strike/>' : ''}'
        '${s.color == 0 ? '' : '<w:color w:val="${_hex(s.color)}"/>'}'
        '<w:sz w:val="${(s.size * 2).round()}"/>'
        '<w:szCs w:val="${(s.size * 2).round()}"/>'
        '${s.underline ? '<w:u w:val="single"/>' : ''}'
        '${s.mark == null ? '' : '<w:shd w:val="clear" w:color="auto" '
                  'w:fill="${_hex(s.mark!)}"/>'}'
        '${s.raised == 0 ? '' : '<w:vertAlign w:val="'
                  '${s.raised > 0 ? 'superscript' : 'subscript'}"/>'}'
        '</w:rPr>',
      );
      final text = StringBuffer();
      void flush() {
        if (text.isEmpty) return;
        out.write('<w:t xml:space="preserve">${_x('$text')}</w:t>');
        text.clear();
      }

      for (final c in s.text.runes) {
        if (c == 9) {
          flush();
          out.write('<w:tab/>');
        } else if (c == 10) {
          flush();
          out.write('<w:br/>');
        } else {
          text.writeCharCode(c);
        }
      }
      flush();
      out.write('</w:r>');
    }
    out.write('</w:p>');
  }

  void _table(TableBlock t, DocxPage page, double left, {bool stays = false}) {
    String side(String name) =>
        '<w:$name w:val="single" w:sz="4" w:space="0" '
        'w:color="${_hex(t.color)}"/>';
    _body.write(
      '<w:tbl><w:tblPr>${stays ? '<w:tblpPr w:leftFromText="100" '
                'w:rightFromText="100" w:vertAnchor="page" '
                'w:horzAnchor="page" w:tblpX="${_t(t.xs.first)}" '
                'w:tblpY="${_t(t.ys.first)}"/>' : ''}<w:tblW w:w="${_t(t.xs.last - t.xs.first)}" '
      'w:type="dxa"/><w:tblInd w:w="${_t(t.xs.first - left)}" '
      'w:type="dxa"/><w:tblBorders>${[
        'top', 'left', 'bottom', 'right', 'insideH', 'insideV', //
      ].map(side).join()}</w:tblBorders><w:tblLayout w:type="fixed"/>'
      '</w:tblPr><w:tblGrid>${[
        for (var i = 0; i < t.columns; i++) '<w:gridCol w:w="${_t(t.xs[i + 1] - t.xs[i])}"/>', //
      ].join()}</w:tblGrid>',
    );
    for (var r = 0; r < t.rows; r++) {
      _body.write(
        '<w:tr><w:trPr><w:cantSplit/><w:trHeight '
        'w:val="${_t(t.ys[r + 1] - t.ys[r])}"/></w:trPr>',
      );
      final here = [
        for (final c in t.cells)
          if (c.row <= r && c.row + c.rows > r) c,
      ]..sort((a, b) => a.column.compareTo(b.column));
      for (final c in here) {
        final l = t.xs[c.column], right = t.xs[c.column + c.columns];
        _body.write(
          '<w:tc><w:tcPr><w:tcW w:w="${_t(right - l)}" w:type="dxa"/>'
          '${c.columns > 1 ? '<w:gridSpan w:val="${c.columns}"/>' : ''}'
          '${c.rows > 1 ? '<w:vMerge w:val="'
                    '${c.row == r ? 'restart' : 'continue'}"/>' : ''}'
          '${c.fill == null ? '' : '<w:shd w:val="clear" w:color="auto" '
                    'w:fill="${_hex(c.fill!)}"/>'}'
          '${c.middle ? '<w:vAlign w:val="center"/>' : ''}</w:tcPr>',
        );
        if (c.row != r || c.blocks.isEmpty) {
          _body.write(
            '<w:p><w:pPr><w:rPr><w:sz w:val="12"/></w:rPr></w:pPr></w:p>',
          );
        } else {
          var foot = c.middle ? c.blocks.first.top : t.ys[r];
          for (final b in c.blocks) {
            final gap = math.max(0.0, b.top - foot - (foot == t.ys[r] ? 1 : 0));
            if (b is Paragraph) {
              _paragraph(_body, b, gap, l + 5.4, right - 5.4, cell: true);
            } else if (b is PictureBlock) {
              final bytes = page.pictures[b];
              _body.write(
                '<w:p>${bytes == null ? '' : _inline(b.picture, bytes)}</w:p>',
              );
            }
            foot = b.bottom;
          }
        }
        _body.write('</w:tc>');
      }
      _body.write('</w:tr>');
    }
    _body.write('</w:tbl>');
  }

  // ---- Pictures ----

  static int _emu(double pt) => (pt * 12700).round();

  String _graphic(Uint8List bytes, int cx, int cy, int id) {
    final n = _held.putIfAbsent(bytes, () {
      _media.add(('image${_media.length + 1}.jpg', bytes));
      return _media.length - 1;
    });
    return '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/'
        'drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="$id" '
        'name="Picture $id"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill>'
        '<a:blip r:embed="pic$n"/><a:stretch><a:fillRect/></a:stretch>'
        '</pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext '
        'cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/>'
        '</a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic>';
  }

  String _inline(Placed placed, Uint8List bytes) {
    final cx = _emu(placed.width), cy = _emu(placed.height);
    final id = ++_drawn;
    return '<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" '
        'distR="0"><wp:extent cx="$cx" cy="$cy"/><wp:docPr id="$id" '
        'name="Picture $id"/>${_graphic(bytes, cx, cy, id)}</wp:inline>'
        '</w:drawing></w:r>';
  }

  String _anchor(Placed placed, Uint8List bytes) {
    final cx = _emu(placed.width), cy = _emu(placed.height);
    final id = ++_drawn;
    return '<w:r><w:drawing><wp:anchor distT="0" distB="0" distL="0" '
        'distR="0" simplePos="0" relativeHeight="$id" behindDoc="1" '
        'locked="0" layoutInCell="1" allowOverlap="1"><wp:simplePos x="0" '
        'y="0"/><wp:positionH relativeFrom="page"><wp:posOffset>'
        '${_emu(placed.left)}</wp:posOffset></wp:positionH>'
        '<wp:positionV relativeFrom="page"><wp:posOffset>'
        '${_emu(placed.top)}</wp:posOffset></wp:positionV>'
        '<wp:extent cx="$cx" cy="$cy"/><wp:effectExtent l="0" t="0" r="0" '
        'b="0"/><wp:wrapNone/><wp:docPr id="$id" name="Picture $id"/>'
        '${_graphic(bytes, cx, cy, id)}</wp:anchor></w:drawing></w:r>';
  }
}
