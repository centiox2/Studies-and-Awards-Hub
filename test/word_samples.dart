// Made-up Word files for the converter's tests: a statement of purpose, a
// recommendation letter, a CV, a form and a long report, written the way Word
// writes them. Every name and fact in them is invented.
import 'dart:convert';
import 'dart:typed_data';

import 'package:client_tracker/services/converter/jpeg.dart';
import 'package:client_tracker/services/converter/pictures.dart';

import 'made_up_photo.dart';

String esc(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(s);

/// A run of text. [style] is what goes in its w:rPr.
String r(String text, [String style = '']) =>
    '<w:r>${style.isEmpty ? '' : '<w:rPr>$style</w:rPr>'}'
    '<w:t xml:space="preserve">${esc(text)}</w:t></w:r>';

const tab = '<w:r><w:tab/></w:r>';
const bold = '<w:b/>';
const italic = '<w:i/>';

/// A paragraph of [runs]. [style] is what goes in its w:pPr.
String p(Object runs, [String style = '']) =>
    '<w:p>${style.isEmpty ? '' : '<w:pPr>$style</w:pPr>'}'
    '${runs is List
        ? runs.join()
        : (runs as String).startsWith('<')
        ? runs
        : r(runs)}'
    '</w:p>';

String heading(int level, String text) =>
    p(r(text), '<w:pStyle w:val="Heading$level"/>');

String bullet(String text, {int level = 0, int list = 1}) => p(
  r(text),
  '<w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="$level"/>'
  '<w:numId w:val="$list"/></w:numPr>',
);

/// A table cell.
String c(Object content, int width, {String more = '', String style = ''}) =>
    '<w:tc><w:tcPr><w:tcW w:w="$width" w:type="dxa"/>$more</w:tcPr>'
    '${content is List
        ? content.join()
        : (content as String).startsWith('<w:p>') || content.startsWith('<w:tbl>')
        ? content
        : p(content, style)}'
    '</w:tc>';

String row(List<String> cells, {String more = ''}) =>
    '<w:tr>${more.isEmpty ? '' : '<w:trPr>$more</w:trPr>'}${cells.join()}</w:tr>';

String table(List<int> grid, List<String> rows, {String more = ''}) =>
    '<w:tbl><w:tblPr>${more.isEmpty ? '<w:tblStyle w:val="TableGrid"/>' : more}'
    '<w:tblW w:w="${grid.reduce((a, b) => a + b)}" w:type="dxa"/>'
    '<w:tblLook w:val="04A0" w:firstRow="1" w:lastRow="0" w:firstColumn="1" '
    'w:lastColumn="0" w:noHBand="0" w:noVBand="1"/></w:tblPr>'
    '<w:tblGrid>${[for (final g in grid) '<w:gridCol w:w="$g"/>'].join()}'
    '</w:tblGrid>${rows.join()}</w:tbl>';

/// A field with what Word last showed for it.
String field(String code, String shown, [String style = '']) {
  final rp = style.isEmpty ? '' : '<w:rPr>$style</w:rPr>';
  return '<w:r>$rp<w:fldChar w:fldCharType="begin"/></w:r>'
      '<w:r>$rp<w:instrText xml:space="preserve"> $code </w:instrText></w:r>'
      '<w:r>$rp<w:fldChar w:fldCharType="separate"/></w:r>'
      '${r(shown, style)}'
      '<w:r>$rp<w:fldChar w:fldCharType="end"/></w:r>';
}

const _emu = 12700;

String _graphic(String id, double w, double h) =>
    '<a:graphic><a:graphicData '
    'uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic>'
    '<pic:nvPicPr><pic:cNvPr id="1" name="p"/><pic:cNvPicPr/></pic:nvPicPr>'
    '<pic:blipFill><a:blip r:embed="$id"/><a:stretch><a:fillRect/></a:stretch>'
    '</pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/>'
    '<a:ext cx="${(w * _emu).round()}" cy="${(h * _emu).round()}"/></a:xfrm>'
    '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
    '</a:graphicData></a:graphic>';

/// A picture in the text, in points.
String picture(String id, double w, double h) =>
    '<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
    '<wp:extent cx="${(w * _emu).round()}" cy="${(h * _emu).round()}"/>'
    '<wp:docPr id="1" name="p"/>${_graphic(id, w, h)}'
    '</wp:inline></w:drawing></w:r>';

/// A drawing placed on the page with the text [wrap]ping round it.
String floating(
  String inside,
  double w,
  double h, {
  required double x,
  required double y,
  String wrap = '<wp:wrapSquare wrapText="bothSides"/>',
  String from = 'column',
  String down = 'paragraph',
  bool behind = false,
}) =>
    '<w:r><w:drawing><wp:anchor distT="0" distB="0" distL="114300" '
    'distR="114300" simplePos="0" relativeHeight="251659264" '
    'behindDoc="${behind ? 1 : 0}" locked="0" layoutInCell="1" '
    'allowOverlap="1"><wp:simplePos x="0" y="0"/>'
    '<wp:positionH relativeFrom="$from"><wp:posOffset>${(x * _emu).round()}'
    '</wp:posOffset></wp:positionH><wp:positionV relativeFrom="$down">'
    '<wp:posOffset>${(y * _emu).round()}</wp:posOffset></wp:positionV>'
    '<wp:extent cx="${(w * _emu).round()}" cy="${(h * _emu).round()}"/>'
    '<wp:effectExtent l="0" t="0" r="0" b="0"/>$wrap'
    '<wp:docPr id="7" name="f"/><wp:cNvGraphicFramePr/>$inside</wp:anchor>'
    '</w:drawing></w:r>';

String floatingPicture(
  String id,
  double w,
  double h, {
  required double x,
  required double y,
}) => floating(_graphic(id, w, h), w, h, x: x, y: y);

/// A text box in the line.
String textBox(double w, double h, String content) =>
    '<w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
    '<wp:extent cx="${(w * _emu).round()}" cy="${(h * _emu).round()}"/>'
    '<wp:docPr id="3" name="t"/>${_textBox(w, h, content)}</wp:inline>'
    '</w:drawing>';

String _textBox(
  double w,
  double h,
  String content, {
  String fill = 'E8EEF7',
  String kind = 'rect',
}) =>
    '<a:graphic><a:graphicData uri="http://schemas.microsoft.com/office/'
    'word/2010/wordprocessingShape"><wps:wsp><wps:cNvSpPr txBox="1"/>'
    '<wps:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="${(w * _emu).round()}" '
    'cy="${(h * _emu).round()}"/></a:xfrm><a:prstGeom prst="$kind"><a:avLst/>'
    '</a:prstGeom><a:solidFill><a:srgbClr val="$fill"/></a:solidFill>'
    '<a:ln w="9525"><a:solidFill><a:srgbClr val="1F3864"/></a:solidFill>'
    '</a:ln></wps:spPr><wps:txbx><w:txbxContent>$content</w:txbxContent>'
    '</wps:txbx><wps:bodyPr lIns="91440" tIns="45720" rIns="91440" '
    'bIns="45720" anchor="t"/></wps:wsp></a:graphicData></a:graphic>';

const _spaces =
    'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/'
    'relationships" '
    'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/'
    'wordprocessingDrawing" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" '
    'xmlns:wps="http://schemas.microsoft.com/office/word/2010/'
    'wordprocessingShape" '
    'xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" '
    'xmlns:v="urn:schemas-microsoft-com:vml" '
    'xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" '
    'xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math"';

const _xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';

/// A4 with Word's usual margins.
const a4 =
    '<w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" '
    'w:bottom="1440" w:left="1440" w:header="708" w:footer="708" '
    'w:gutter="0"/>';

String _style(
  String id,
  String name, {
  String type = 'paragraph',
  String based = 'Normal',
  String para = '',
  String run = '',
  String more = '',
}) =>
    '<w:style w:type="$type" w:styleId="$id"><w:name w:val="$name"/>'
    '${based.isEmpty ? '' : '<w:basedOn w:val="$based"/>'}'
    '${para.isEmpty ? '' : '<w:pPr>$para</w:pPr>'}'
    '${run.isEmpty ? '' : '<w:rPr>$run</w:rPr>'}$more</w:style>';

/// The styles Word starts a document with.
String wordStyles({
  String font = 'Calibri',
  String headings = 'Calibri Light',
  int halfPoints = 22,
  int after = 160,
  int line = 259,
}) =>
    '$_xml<w:styles $_spaces><w:docDefaults><w:rPrDefault><w:rPr>'
    '<w:rFonts w:ascii="$font" w:hAnsi="$font" w:eastAsia="$font" '
    'w:cs="Times New Roman"/><w:sz w:val="$halfPoints"/>'
    '<w:szCs w:val="$halfPoints"/><w:lang w:val="en-GB"/></w:rPr>'
    '</w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="$after" '
    'w:line="$line" w:lineRule="auto"/></w:pPr></w:pPrDefault>'
    '</w:docDefaults><w:style w:type="paragraph" w:default="1" '
    'w:styleId="Normal"><w:name w:val="Normal"/></w:style>'
    '<w:style w:type="character" w:default="1" '
    'w:styleId="DefaultParagraphFont"><w:name '
    'w:val="Default Paragraph Font"/></w:style>'
    '<w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name '
    'w:val="Normal Table"/><w:tblPr><w:tblInd w:w="0" w:type="dxa"/>'
    '<w:tblCellMar><w:top w:w="0" w:type="dxa"/><w:left w:w="108" '
    'w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" '
    'w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>'
    '${_style('TableGrid', 'Table Grid', type: 'table', based: 'TableNormal', para: '<w:spacing w:after="0" w:line="240" w:lineRule="auto"/>', more: '<w:tblPr><w:tblBorders>${[
      for (final s in ['top', 'left', 'bottom', 'right', 'insideH', 'insideV']) '<w:$s w:val="single" w:sz="4" w:space="0" w:color="auto"/>',
    ].join()}</w:tblBorders></w:tblPr>')}'
    '${_style('Banded', 'Grid Table 4 Accent 1', type: 'table', based: 'TableNormal', para: '<w:spacing w:after="0" w:line="240" w:lineRule="auto"/>', more: '<w:tblPr><w:tblStyleRowBandSize w:val="1"/><w:tblBorders>${[
      for (final s in ['top', 'left', 'bottom', 'right', 'insideH', 'insideV']) '<w:$s w:val="single" w:sz="4" w:space="0" w:color="8EAADB"/>',
    ].join()}</w:tblBorders></w:tblPr><w:tblStylePr w:type="firstRow"><w:rPr><w:b/><w:color w:val="FFFFFF"/></w:rPr><w:tcPr><w:shd w:val="clear" w:color="auto" w:fill="4472C4"/></w:tcPr></w:tblStylePr><w:tblStylePr w:type="firstCol"><w:rPr><w:b/></w:rPr></w:tblStylePr><w:tblStylePr w:type="band1Horz"><w:tcPr><w:shd w:val="clear" w:color="auto" w:fill="D9E2F3"/></w:tcPr></w:tblStylePr>')}'
    '${_style('Title', 'Title', para: '<w:contextualSpacing/><w:spacing w:after="0" w:line="240" w:lineRule="auto"/>', run: '<w:rFonts w:ascii="$headings" w:hAnsi="$headings"/><w:spacing w:val="-10"/><w:kern w:val="28"/><w:sz w:val="56"/>')}'
    '${_style('Heading1', 'heading 1', para: '<w:keepNext/><w:keepLines/><w:spacing w:before="240" w:after="0"/><w:outlineLvl w:val="0"/>', run: '<w:rFonts w:ascii="$headings" w:hAnsi="$headings"/><w:color w:val="2F5496"/><w:sz w:val="32"/>')}'
    '${_style('Heading2', 'heading 2', para: '<w:keepNext/><w:keepLines/><w:spacing w:before="40" w:after="0"/><w:outlineLvl w:val="1"/>', run: '<w:rFonts w:ascii="$headings" w:hAnsi="$headings"/><w:color w:val="2F5496"/><w:sz w:val="26"/>')}'
    '${_style('ListParagraph', 'List Paragraph', para: '<w:ind w:left="720"/><w:contextualSpacing/>')}'
    '${_style('TOC1', 'toc 1', para: '<w:tabs><w:tab w:val="right" w:leader="dot" w:pos="9016"/></w:tabs><w:spacing w:after="100"/>')}'
    '${_style('TOC2', 'toc 2', para: '<w:tabs><w:tab w:val="right" w:leader="dot" w:pos="9016"/></w:tabs><w:spacing w:after="100"/><w:ind w:left="220"/>')}'
    '${_style('Header', 'header', para: '<w:tabs><w:tab w:val="center" w:pos="4513"/><w:tab w:val="right" w:pos="9026"/></w:tabs><w:spacing w:after="0" w:line="240" w:lineRule="auto"/>')}'
    '${_style('FootnoteText', 'footnote text', para: '<w:spacing w:after="0" w:line="240" w:lineRule="auto"/>', run: '<w:sz w:val="20"/>')}'
    '${_style('FootnoteReference', 'footnote reference', type: 'character', based: '', run: '<w:vertAlign w:val="superscript"/>')}'
    '${_style('Hyperlink', 'Hyperlink', type: 'character', based: '', run: '<w:color w:val="0563C1"/><w:u w:val="single"/>')}'
    '</w:styles>';

String _level(int i, String format, String text, int left, [String run = '']) =>
    '<w:lvl w:ilvl="$i"><w:start w:val="1"/><w:numFmt w:val="$format"/>'
    '<w:lvlText w:val="$text"/><w:lvlJc w:val="left"/><w:pPr><w:ind '
    'w:left="$left" w:hanging="360"/></w:pPr>'
    '${run.isEmpty ? '' : '<w:rPr>$run</w:rPr>'}</w:lvl>';

/// List 1 is bullets, 2 is "1.", "a.", 3 is "1.1".
final _numbering =
    '$_xml<w:numbering $_spaces><w:abstractNum w:abstractNumId="0">'
    '${_level(0, 'bullet', '\uf0b7', 720, '<w:rFonts w:ascii="Symbol" w:hAnsi="Symbol" w:hint="default"/>')}'
    '${_level(1, 'bullet', 'o', 1440, '<w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" w:hint="default"/>')}'
    '${_level(2, 'bullet', '\uf0a7', 2160, '<w:rFonts w:ascii="Wingdings" w:hAnsi="Wingdings" w:hint="default"/>')}'
    '</w:abstractNum><w:abstractNum w:abstractNumId="1">'
    '${_level(0, 'decimal', '%1.', 720)}${_level(1, 'lowerLetter', '%2.', 1440)}'
    '${_level(2, 'lowerRoman', '%3.', 2160)}</w:abstractNum>'
    '<w:abstractNum w:abstractNumId="2">${_level(0, 'decimal', '%1', 360)}'
    '${_level(1, 'decimal', '%1.%2', 720)}</w:abstractNum>'
    '<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>'
    '<w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num>'
    '<w:num w:numId="3"><w:abstractNumId w:val="2"/></w:num></w:numbering>';

const _relTypes =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

/// A .docx. [parts] are extra files, [links] what the document points to:
/// id → (kind, target); an address outside the file starts with "http".
Uint8List docx(
  String body, {
  String section = a4,
  String? styles,
  Map<String, (String kind, String target)> links = const {},
  Map<String, Object> parts = const {},
  String? title,
  int mode = 15,
}) {
  String rel(String id, String kind, String target) =>
      '<Relationship Id="$id" Type="$_relTypes/$kind" Target="${esc(target)}"'
      '${target.startsWith(RegExp('http|mailto')) ? ' TargetMode="External"' : ''}'
      '/>';
  final files = <(String, Uint8List)>[];
  void add(String name, Object what) {
    files.add((name, what is String ? utf8.encode(what) : what as Uint8List));
  }

  String kindOf(String name) {
    final base = name.split('/').last;
    const wordMl =
        'application/vnd.openxmlformats-officedocument.wordprocessingml.';
    for (final k in ['header', 'footer', 'footnotes', 'endnotes', 'comments']) {
      if (base.startsWith(k)) return '$wordMl$k+xml';
    }
    if (base.startsWith('chart')) {
      return 'application/vnd.openxmlformats-officedocument.drawingml.'
          'chart+xml';
    }
    return 'application/xml';
  }

  add(
    '[Content_Types].xml',
    '$_xml<Types xmlns="http://schemas.openxmlformats.org/package/2006/'
        'content-types"><Default Extension="rels" ContentType="application/'
        'vnd.openxmlformats-package.relationships+xml"/><Default '
        'Extension="xml" ContentType="application/xml"/><Default '
        'Extension="png" ContentType="image/png"/><Default Extension="jpg" '
        'ContentType="image/jpeg"/><Override PartName="/word/document.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.'
        'wordprocessingml.document.main+xml"/><Override '
        'PartName="/word/styles.xml" ContentType="application/vnd.'
        'openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
        '<Override PartName="/word/numbering.xml" ContentType="application/'
        'vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>'
        '<Override PartName="/word/settings.xml" ContentType="application/'
        'vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>'
        '${[for (final n in parts.keys)
          if (n.endsWith('.xml')) '<Override PartName="/word/$n" ContentType="${kindOf(n)}"/>'].join()}'
        '</Types>',
  );
  add(
    '_rels/.rels',
    '$_xml<Relationships xmlns="http://schemas.openxmlformats.org/package/'
        '2006/relationships">${rel('rId1', 'officeDocument', 'word/document.xml')}'
        '${title == null ? '' : '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'}'
        '</Relationships>',
  );
  if (title != null) {
    add(
      'docProps/core.xml',
      '$_xml<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/'
          'package/2006/metadata/core-properties" '
          'xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '<dc:title>${esc(title)}</dc:title></cp:coreProperties>',
    );
  }
  add(
    'word/document.xml',
    '$_xml<w:document $_spaces><w:body>$body<w:sectPr>$section</w:sectPr>'
        '</w:body></w:document>',
  );
  add('word/styles.xml', styles ?? wordStyles());
  if (!parts.containsKey('numbering.xml')) {
    add('word/numbering.xml', _numbering);
  }
  add(
    'word/settings.xml',
    '$_xml<w:settings $_spaces><w:defaultTabStop w:val="720"/><w:compat>'
        '<w:compatSetting w:name="compatibilityMode" w:uri="http://schemas.'
        'microsoft.com/office/word" w:val="$mode"/></w:compat></w:settings>',
  );
  add(
    'word/_rels/document.xml.rels',
    '$_xml<Relationships xmlns="http://schemas.openxmlformats.org/package/'
        '2006/relationships">${rel('rIdS', 'styles', 'styles.xml')}'
        '${rel('rIdN', 'numbering', 'numbering.xml')}'
        '${rel('rIdT', 'settings', 'settings.xml')}'
        '${[for (final MapEntry(:key, :value) in links.entries) rel(key, value.$1, value.$2)].join()}'
        '</Relationships>',
  );
  for (final MapEntry(:key, :value) in parts.entries) {
    add('word/$key', value);
  }
  return zipOf(files);
}

String footer(String content) => '$_xml<w:ftr $_spaces>$content</w:ftr>';
String header(String content) => '$_xml<w:hdr $_spaces>$content</w:hdr>';

const _center = '<w:jc w:val="center"/>';
const _both = '<w:jc w:val="both"/>';
const _right = '<w:jc w:val="right"/>';

Uint8List _portrait() => encodePng(photo(300, 380));

/// Two pages of justified text in Calibri with numbered pages.
Uint8List statementOfPurpose() => docx(
  [
    p(
      r('Statement of Purpose', '$bold<w:sz w:val="32"/>'),
      '$_center<w:spacing w:after="80"/>',
    ),
    p([
      r('Tori Sample', bold),
      r(' · MSc Water Engineering · University of Northgate'),
    ], _center),
    for (final t in [
      'The river that runs behind my grandmother’s house in Eastvale used to '
          'flood every second spring. As a child I thought of the water as an '
          'adventure; by the time I was sixteen, and had helped carry her '
          'furniture up the stairs for the fourth time, I had begun to think '
          'of it as a question. Why did the new embankment upstream make our '
          'street worse, not better? That question led me to civil '
          'engineering, and it is the reason I am now applying for the MSc in '
          'Water Engineering at the University of Northgate.',
      'I completed my bachelor’s degree at Eastvale Technical College in 2024 '
          'with a final average of 86 per cent, placing third in a class of '
          'sixty-two. The courses I enjoyed most were hydraulics, soil '
          'mechanics and numerical methods, because each of them asked me to '
          'move between a tidy equation and an untidy world. For my final '
          'project I built a one-dimensional model of a 14-kilometre reach of '
          'the river and compared it with nine years of gauge readings. The '
          'model under-predicted the 2019 peak by almost a third, and finding '
          'out why (a culvert that appeared on no drawing) taught me more '
          'than a perfect result would have done.',
      'Since graduating I have worked as a junior engineer at Devon & Jem '
          'Consulting, a small office that designs drainage for schools and '
          'clinics. I prepare calculations, visit sites and, more often than '
          'I expected, explain to head teachers why a playground needs a '
          'soakaway. In my first year I took over the review of rainfall data '
          'for eleven projects and wrote a short tool that reduced the time '
          'each review takes from two days to about three hours. My '
          'supervisor now uses it for every new contract.',
    ])
      p(t, _both),
    p(r('Why this programme', bold), '<w:keepNext/>'),
    for (final t in [
      'Three things make Northgate the right place for my next step. The '
          'first is the module in Catchment Modelling, which treats '
          'uncertainty as part of the answer and not as an apology at the end '
          'of a report. The second is the hydraulics laboratory: I have never '
          'worked with a physical model, and I know from my own project how '
          'easily a computer can be confidently wrong. The third is the '
          'department’s work with small towns, whose budgets look much more '
          'like Eastvale’s than those in most case studies.',
      'I am particularly interested in how low-cost sensors might improve '
          'flood warnings where there is no gauge at all. During the past '
          'year I have tested four of them on a footbridge near our office. '
          'Two failed within a month, one was stolen, and the last has '
          'produced a record good enough to be worth questioning. I would '
          'like to turn that experience into a dissertation that compares '
          'cheap and conventional instruments on the same stretch of water.',
      'I am aware of what I still need to learn. My statistics are practical, '
          'not deep, and I have written most of my code alone. Studying with '
          'people from other countries and other branches of engineering '
          'would show me where my habits are only habits. In return, I would '
          'bring patience with imperfect data, experience of explaining '
          'technical choices to people who will live with them, and a '
          'willingness to get wet.',
    ])
      p(t, _both),
    p(r('After the degree', bold), '<w:keepNext/>'),
    for (final t in [
      'I intend to return to Eastvale and work for the regional water '
          'authority, which has advertised for modellers in each of the last '
          'three years without filling the posts. In the longer term I hope '
          'to lead a small team that maintains one open, well-documented '
          'model for the whole valley, so that the next embankment is tested '
          'before it is built. My grandmother still lives by the river. I '
          'would like her to be able to leave her furniture downstairs.',
      'Thank you for considering my application. I would welcome the chance '
          'to discuss it with you.',
    ])
      p(t, _both),
    p('Tori Sample', '<w:spacing w:before="480" w:after="0"/>'),
    p('Eastvale, 12 January 2026'),
  ].join(),
  title: 'Statement of Purpose',
  section: '<w:footerReference w:type="default" r:id="rIdF"/>$a4',
  links: {'rIdF': ('footer', 'footer1.xml')},
  parts: {
    'footer1.xml': footer(
      p([
        r('Page '),
        field('PAGE', '1'),
        r(' of '),
        field('NUMPAGES', '1'),
      ], '<w:pStyle w:val="Header"/>$_center'),
    ),
  },
);

/// One page of Times New Roman with a letterhead, made in an older Word.
Uint8List recommendationLetter() => docx(
  [
    p('14 February 2026', _right),
    p(''),
    for (final t in [
      'Admissions Office',
      'Faculty of Engineering',
      'University of Northgate',
      '1 College Road, Northgate',
    ])
      p(t),
    p(''),
    p([
      r('Re: ', bold),
      r('Recommendation for Ms Tori Sample', '$bold<w:u w:val="single"/>'),
    ]),
    p(''),
    p('Dear Members of the Committee,'),
    for (final t in [
      'It is a pleasure to recommend Tori Sample for your master’s programme '
          'in Water Engineering. I taught her in four courses between 2021 '
          'and 2024 and supervised her final project, so I have seen her work '
          'at close quarters and over several years.',
      'Tori is among the best three students I have taught in the last ten '
          'years. Her marks show part of this. What they do not show is the '
          'care she takes with things that nobody checks: her project files '
          'were so well ordered that I now give them to new students as an '
          'example. When her model disagreed with the measurements she did '
          'not adjust a coefficient until the curves met. She put on boots, '
          'walked the river for two days and found the missing culvert.',
      'She also works well with others. In the second-year design project she '
          'led a group of five whose abilities were very uneven, and she '
          'managed to give each of them a task that mattered. Two of those '
          'classmates told me later that it was the first time they had '
          'enjoyed group work.',
      'If I must name a weakness, it is that she is slow to ask for help. She '
          'has improved in this respect, and a programme such as yours, in '
          'which seminars are a normal part of the week, will do her good.',
    ])
      p(t, '<w:spacing w:before="240"/><w:ind w:firstLine="720"/>$_both'),
    p([
      r('I recommend her '),
      r('without reservation', italic),
      r('. Please write to me at '),
      '<w:hyperlink r:id="rIdL">'
          '${r('ellis@example.org', '<w:rStyle w:val="Hyperlink"/>')}'
          '</w:hyperlink>',
      r(' if I can add anything.'),
    ], '<w:spacing w:before="240"/><w:ind w:firstLine="720"/>$_both'),
    p('Yours faithfully,', '<w:spacing w:before="240"/><w:ind w:left="5040"/>'),
    p(picture('rIdP', 110, 38), '<w:ind w:left="5040"/>'),
    p('Dr Ellis Devon', '<w:ind w:left="5040"/>'),
    p(r('Associate Professor of Hydraulics', italic), '<w:ind w:left="5040"/>'),
  ].join(),
  styles: wordStyles(
    font: 'Times New Roman',
    headings: 'Times New Roman',
    halfPoints: 24,
    after: 0,
    line: 240,
  ),
  mode: 14,
  section: '<w:headerReference w:type="default" r:id="rIdH"/>$a4',
  links: {
    'rIdH': ('header', 'header1.xml'),
    'rIdP': ('image', 'media/sign.png'),
    'rIdL': ('hyperlink', 'mailto:ellis@example.org'),
  },
  parts: {
    'header1.xml': header(
      p(
        [
          r('EASTVALE TECHNICAL COLLEGE', '$bold<w:sz w:val="28"/>'),
          tab,
          r('Department of Civil Engineering', '<w:sz w:val="18"/>'),
        ],
        '<w:pStyle w:val="Header"/><w:pBdr><w:bottom w:val="single" w:sz="8" w:space="4" w:color="1F3864"/></w:pBdr>',
      ),
    ),
    'media/sign.png': _signature(),
  },
);

Uint8List _signature() {
  final px = photo(330, 114);
  for (var y = 0; y < 114; y++) {
    for (var x = 0; x < 330; x++) {
      final i = 4 * (y * 330 + x);
      final wave = 57 + 30 * ((x ~/ 22).isEven ? 1 : -1) * ((x % 22) / 22 - .5);
      final on = (y - wave).abs() < 3 && x > 10 && x < 320;
      px.rgba[i] = 20;
      px.rgba[i + 1] = 40;
      px.rgba[i + 2] = 120;
      px.rgba[i + 3] = on ? 255 : 0;
    }
  }
  return encodePng(px, alpha: true);
}

/// A CV: a borderless table with a photo, right-hand dates, bullets.
Uint8List curriculumVitae() {
  const none =
      '<w:tblBorders><w:top w:val="nil"/><w:left w:val="nil"/><w:bottom '
      'w:val="nil"/><w:right w:val="nil"/><w:insideH w:val="nil"/><w:insideV '
      'w:val="nil"/></w:tblBorders>';
  const dates = '<w:tabs><w:tab w:val="right" w:pos="9354"/></w:tabs>';
  String section(String t) => p(
    r(t, '$bold<w:color w:val="1F3864"/><w:sz w:val="26"/>'),
    '<w:keepNext/><w:pBdr><w:bottom w:val="single" w:sz="6" w:space="1" '
    'w:color="1F3864"/></w:pBdr><w:spacing w:before="200" w:after="80"/>',
  );
  String job(String what, String when, String where) => p([
    r(what, bold),
    tab,
    r(when),
    '<w:r><w:br/></w:r>',
    r(where, '$italic<w:color w:val="595959"/>'),
  ], '<w:keepNext/>$dates<w:spacing w:after="40"/>');
  return docx(
    [
      table(
        [7000, 2354],
        [
          row([
            c(
              [
                p(
                  r('Tori Sample', '$bold<w:sz w:val="48"/>'),
                  '<w:spacing w:after="0"/>',
                ),
                p(
                  r(
                    'Civil engineer · water and drainage',
                    '<w:sz w:val="24"/>',
                  ),
                  '<w:spacing w:after="120"/>',
                ),
                p([
                  r('4 Mill Lane, Eastvale', ''),
                  '<w:r><w:br/></w:r>',
                  '<w:hyperlink r:id="rIdM">'
                      '${r('tori@example.org', '<w:rStyle w:val="Hyperlink"/>')}'
                      '</w:hyperlink>',
                  r('  |  '),
                  '<w:hyperlink r:id="rIdW">'
                      '${r('example.org/tori', '<w:rStyle w:val="Hyperlink"/>')}'
                      '</w:hyperlink>',
                ], '<w:spacing w:after="0"/>'),
              ],
              7000,
              more: '<w:vAlign w:val="center"/>',
            ),
            c(
              p(picture('rIdP', 90, 114), '$_right<w:spacing w:after="0"/>'),
              2354,
            ),
          ]),
        ],
        more: none,
      ),
      section('Profile'),
      p(
        'Engineer with two years of practice in drainage design and a record '
        'of turning messy field data into decisions. Comfortable on site, at '
        'a whiteboard and in a spreadsheet.',
      ),
      section('Experience'),
      job(
        'Junior engineer',
        'Sept 2024 – present',
        'Devon & Jem Consulting, Eastvale',
      ),
      bullet('Designed drainage for eleven schools and four clinics.'),
      bullet(
        'Wrote a rainfall review tool that cut two days of checking to three '
        'hours; it is now used on every contract in the office.',
      ),
      bullet('Led site visits with contractors and head teachers.'),
      bullet('Recorded levels, photographs and defects', level: 1),
      bullet('Agreed changes on the spot where the drawings allowed', level: 1),
      job('Laboratory assistant', '2022 – 2024', 'Eastvale Technical College'),
      bullet('Prepared soil and concrete tests for classes of thirty.'),
      bullet('Kept the equipment register and ordered spares.'),
      section('Education'),
      job(
        'BEng Civil Engineering, 86 % (third of 62)',
        '2020 – 2024',
        'Eastvale Technical College',
      ),
      p(
        'Final project: “One river, one culvert: a flood model of the lower '
        'Vale”.',
      ),
      section('Skills'),
      table(
        [3118, 3118, 3118],
        [
          row([
            c('Software', 3118),
            c('Languages', 3118),
            c('Certificates', 3118),
          ]),
          row([
            c('HEC-RAS, QGIS, Python, AutoCAD', 3118),
            c('English (C1), Spanish (B2), Esperanto (A2)', 3118),
            c('First aid 2025; confined spaces 2024', 3118),
          ]),
        ],
        more: '<w:tblStyle w:val="Banded"/>',
      ),
      section('Referees'),
      p('Available on request.'),
    ].join(),
    section:
        '<w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" '
        'w:right="1276" w:bottom="1134" w:left="1276" w:header="708" '
        'w:footer="708" w:gutter="0"/>',
    links: {
      'rIdP': ('image', 'media/photo.png'),
      'rIdM': ('hyperlink', 'mailto:tori@example.org'),
      'rIdW': ('hyperlink', 'https://example.org/tori'),
    },
    parts: {'media/photo.png': _portrait()},
  );
}

/// A form in Arial: merged cells both ways, shading, boxes to tick.
Uint8List applicationForm() {
  const gray = '<w:shd w:val="clear" w:color="auto" w:fill="D9D9D9"/>';
  const middle = '<w:vAlign w:val="center"/>';
  String span(int n) => '<w:gridSpan w:val="$n"/>';
  const g = [2254, 2254, 2254, 2254];
  String label(String t, {String more = ''}) =>
      c(p(r(t, bold)), 2254, more: '$more$gray$middle');
  return docx(
    [
      p(
        r('APPLICATION FOR A STUDY GRANT', '$bold<w:sz w:val="28"/>'),
        '$_center<w:spacing w:after="60"/>',
      ),
      p(
        r(
          'Fill in every part in capital letters. Tick one box where there '
              'is a choice.',
          '$italic<w:sz w:val="18"/>',
        ),
        '$_center<w:spacing w:after="200"/>',
      ),
      table(g, [
        row([
          c(
            p(r('1  About you', '$bold<w:color w:val="FFFFFF"/>')),
            9016,
            more:
                '${span(4)}<w:shd w:val="clear" w:color="auto" '
                'w:fill="1F3864"/>',
          ),
        ]),
        row([
          label('Family name'),
          c('SAMPLE', 2254),
          label('First name'),
          c('TORI', 2254),
        ]),
        row([
          label('Date of birth'),
          c('03 / 05 / 2002', 2254),
          label('Gender'),
          c(p(r('☐ Male  ☒ Female')), 2254),
        ]),
        row([
          label('Address', more: '<w:vMerge w:val="restart"/>'),
          c('4 MILL LANE', 6762, more: span(3)),
        ]),
        row([
          label('', more: '<w:vMerge/>'),
          c('EASTVALE', 4508, more: span(2)),
          c('POSTCODE EV1 2AB', 2254),
        ]),
        row([
          label('', more: '<w:vMerge/>'),
          c('EXAMPLELAND', 6762, more: span(3)),
        ]),
        row([
          c(
            p(r('2  Your studies', '$bold<w:color w:val="FFFFFF"/>')),
            9016,
            more:
                '${span(4)}<w:shd w:val="clear" w:color="auto" '
                'w:fill="1F3864"/>',
          ),
        ]),
        row([
          label('School'),
          label('From'),
          label('To'),
          label('Result'),
        ], more: '<w:trHeight w:val="454"/>'),
        for (final (a, b, d, e) in [
          ('Eastvale High', '2014', '2020', '91 %'),
          ('Eastvale Technical College', '2020', '2024', '86 %'),
          ('', '', '', ''),
        ])
          row([
            c(a, 2254),
            c(b, 2254, style: _center),
            c(d, 2254, style: _center),
            c(e, 2254, style: _right),
          ], more: '<w:trHeight w:val="454"/>'),
        row([
          label('Amounts asked for', more: '<w:vMerge w:val="restart"/>'),
          c('Tuition', 4508, more: span(2)),
          c('4,200.00', 2254, style: _right),
        ]),
        row([
          label('', more: '<w:vMerge/>'),
          c('Living costs', 4508, more: span(2)),
          c('6,350.50', 2254, style: _right),
        ]),
        row([
          label('', more: '<w:vMerge/>'),
          c(p(r('Total', bold), _right), 4508, more: span(2)),
          c(p(r('10,550.50', bold), _right), 2254),
        ]),
        row([
          c(
            [
              p(r('3  In your own words', bold)),
              p(
                'Say in a few lines why you need this grant and what you '
                'will do with it.',
              ),
              p(''),
              p(
                r(
                  'I have saved for two years and can pay for my flight and '
                  'my first month. The grant would let me study without '
                  'working at night.',
                  italic,
                ),
              ),
            ],
            9016,
            more: span(4),
          ),
        ], more: '<w:trHeight w:val="2835" w:hRule="exact"/>'),
      ]),
      p('', '<w:spacing w:after="0"/>'),
      p('☑ I agree that my details are kept for this application.'),
      p(
        [r('Signature: '), tab, r('Date: '), tab],
        '<w:tabs><w:tab w:val="left" w:leader="underscore" w:pos="5400"/><w:tab w:val="right" w:leader="underscore" w:pos="9016"/></w:tabs><w:spacing w:before="480"/>',
      ),
    ].join(),
    styles: wordStyles(
      font: 'Arial',
      headings: 'Arial',
      halfPoints: 20,
      after: 120,
      line: 240,
    ),
    section: a4,
  );
}

const _filler = [
  'The survey covered the whole of the lower valley between the old weir and '
      'the road bridge. Each cross-section was measured twice, on different '
      'days and by different people, and the two results were compared before '
      'anything was entered in the model.',
  'Rainfall in the study period was close to the long-term average, although '
      'its distribution was not. Almost a quarter of the yearly total fell in '
      'eleven days in March, and it is those days that decide the design.',
  'We considered three options. The first leaves the channel as it is and '
      'improves the warning system. The second widens the culvert under Mill '
      'Lane. The third stores water in the sports field above the town, which '
      'is empty in the wet months in any case.',
  'None of the options removes the risk completely. Residents told us, in two '
      'evening meetings, that they would accept some water in the street if '
      'they were certain of a warning at least six hours before it arrived.',
  'Costs were estimated at 2025 prices with a contingency of fifteen per '
      'cent. They do not include the purchase of land, because all three '
      'options can be built on land that the town already owns.',
  'The figures should be read with care. The gauge at the weir was out of '
      'order for nineteen days in the autumn, and the gap was filled from the '
      'nearest neighbour, which lies some forty metres higher.',
];

/// A long report: a title page, contents, numbered headings, footnotes, a
/// table over pages, a page on its side, two columns.
Uint8List longReport() {
  var n = 0;
  String para() => p(_filler[n++ % _filler.length], _both);
  final heads = [
    (1, '1  Introduction', 3),
    (2, '1.1  Background', 3),
    (2, '1.2  What was asked', 4),
    (1, '2  Method', 5),
    (1, '3  Measurements', 6),
    (1, '4  Conclusions', 9),
  ];
  String mark(int i, String text, int level) => p(
    '<w:bookmarkStart w:id="$i" w:name="_Toc$i"/>${r(text)}'
        '<w:bookmarkEnd w:id="$i"/>',
    '<w:pStyle w:val="Heading$level"/>',
  );
  String foot(int id) =>
      '<w:r><w:rPr><w:rStyle w:val="FootnoteReference"/></w:rPr>'
      '<w:footnoteReference w:id="$id"/></w:r>';
  const footers =
      '<w:headerReference w:type="default" r:id="rIdH"/>'
      '<w:footerReference w:type="default" r:id="rIdF"/>';
  return docx(
    [
      p('', '<w:spacing w:before="3000"/>'),
      p('Keeping Eastvale Dry', '<w:pStyle w:val="Title"/>$_center'),
      p(
        r('A flood study of the lower Vale', '<w:sz w:val="28"/>'),
        '$_center<w:spacing w:before="200"/>',
      ),
      p('Devon & Jem Consulting', '$_center<w:spacing w:before="2400"/>'),
      p('March 2026', _center),
      p('<w:r><w:br w:type="page"/></w:r>'),
      p(r('Contents', '<w:b/><w:sz w:val="32"/>')),
      for (final (i, (level, text, page)) in heads.indexed)
        p([
          if (i == 0)
            '<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText '
                'xml:space="preserve"> TOC \\o "1-3" \\h </w:instrText></w:r>'
                '<w:r><w:fldChar w:fldCharType="separate"/></w:r>',
          '<w:hyperlink w:anchor="_Toc$i">${r(text)}$tab'
              '${field('PAGEREF _Toc$i \\h', '$page')}</w:hyperlink>',
          if (i == heads.length - 1)
            '<w:r><w:fldChar w:fldCharType="end"/></w:r>',
        ], '<w:pStyle w:val="TOC$level"/>'),
      p(
        '',
        '<w:sectPr>$footers<w:type w:val="nextPage"/>$a4<w:titlePg/>'
            '</w:sectPr>',
      ),
      mark(0, heads[0].$2, 1),
      para(),
      p([
        r(_filler[1]),
        foot(1),
        r(' The same pattern was seen in each of the last nine years.'),
      ], _both),
      mark(1, heads[1].$2, 2),
      for (var i = 0; i < 7; i++) para(),
      mark(2, heads[2].$2, 2),
      para(),
      for (final t in [
        'What causes the flooding in Mill Lane?',
        'Which of the options brings most for its cost?',
        'What can be done before the next winter?',
      ])
        bullet(t, list: 2),
      para(),
      p([r(_filler[4]), foot(2)], _both),
      mark(3, heads[3].$2, 1),
      for (var i = 0; i < 8; i++) para(),
      mark(4, heads[4].$2, 1),
      para(),
      table(
        [1500, 2505, 2505, 2506],
        [
          row([
            c('Section', 1500),
            c('Depth (m)', 2505),
            c('Flow (m³/s)', 2505),
            c('Remarks', 2506),
          ], more: '<w:tblHeader/>'),
          for (var i = 1; i <= 60; i++)
            row([
              c('XS-${'$i'.padLeft(2, '0')}', 1500),
              c((1.2 + i % 7 * .13).toStringAsFixed(2), 2505, style: _right),
              c((14 + i % 11 * 1.7).toStringAsFixed(1), 2505, style: _right),
              c(
                i % 9 == 0
                    ? 'Measured after rain; the bank had slipped and the '
                          'section was taken two metres upstream.'
                    : i % 4 == 0
                    ? 'Repeated'
                    : '',
                2506,
              ),
            ], more: '<w:cantSplit/>'),
        ],
        more: '<w:tblStyle w:val="Banded"/>',
      ),
      p('', '<w:sectPr>$footers<w:type w:val="nextPage"/>$a4</w:sectPr>'),
      p(r('Map of the survey (page on its side)', bold), _center),
      p(picture('rIdP', 560, 300), _center),
      p(
        '',
        '<w:sectPr>$footers<w:type w:val="nextPage"/><w:pgSz w:w="16838" '
            'w:h="11906" w:orient="landscape"/><w:pgMar w:top="1440" '
            'w:right="1440" w:bottom="1440" w:left="1440" w:header="708" '
            'w:footer="708" w:gutter="0"/></w:sectPr>',
      ),
      mark(5, heads[5].$2, 1),
      para(),
      p('', '<w:sectPr>$footers<w:type w:val="nextPage"/>$a4</w:sectPr>'),
      for (var i = 0; i < 5; i++) para(),
      p(
        '',
        '<w:sectPr>$footers<w:type w:val="continuous"/>$a4'
            '<w:cols w:num="2" w:space="708"/></w:sectPr>',
      ),
      p(r('Eastvale, March 2026', italic), _right),
    ].join(),
    title: 'Keeping Eastvale Dry',
    section: '$footers<w:type w:val="continuous"/>$a4',
    links: {
      'rIdH': ('header', 'header1.xml'),
      'rIdF': ('footer', 'footer1.xml'),
      'rIdN2': ('footnotes', 'footnotes.xml'),
      'rIdP': ('image', 'media/map.jpg'),
    },
    parts: {
      'header1.xml': header(
        p([
          r('Keeping Eastvale Dry'),
          tab,
          tab,
          r('Devon & Jem'),
        ], '<w:pStyle w:val="Header"/>'),
      ),
      'footer1.xml': footer(
        p([
          tab,
          field('PAGE', '1'),
          r(' / '),
          field('NUMPAGES', '9'),
        ], '<w:pStyle w:val="Header"/>'),
      ),
      'footnotes.xml':
          '$_xml<w:footnotes $_spaces><w:footnote w:type="separator" '
          'w:id="-1"><w:p><w:r><w:separator/></w:r></w:p></w:footnote>'
          '<w:footnote w:type="continuationSeparator" w:id="0"><w:p><w:r>'
          '<w:continuationSeparator/></w:r></w:p></w:footnote>'
          '${[
            for (final (id, t) in [(1, 'Rain gauge 14, operated by the town since 2003. Daily readings are taken at nine in the morning.'), (2, 'Land prices are given in the annex to the town plan.')]) '<w:footnote w:id="$id">${p(['<w:r><w:rPr><w:rStyle w:val="FootnoteReference"/></w:rPr><w:footnoteRef/></w:r>', r(' $t')], '<w:pStyle w:val="FootnoteText"/>')}</w:footnote>',
          ].join()}'
          '</w:footnotes>',
      'media/map.jpg': encodeJpeg(photo(1120, 600), quality: 85),
    },
  );
}

/// One of everything that's hard: floating pictures, text boxes, letters no
/// font has, tracked changes, an equation, a chart.
Uint8List hardParts() => docx(
  [
    p('Floating things', '<w:pStyle w:val="Heading1"/>'),
    p([
      floatingPicture('rIdP', 110, 139, x: 340, y: 4),
      r('${_filler[0]} ${_filler[2]} ${_filler[3]}'),
    ], _both),
    p([
      floating(
        _textBox(
          170,
          86,
          '${p(r('Box with a title', bold), '<w:spacing w:after="40"/>')}'
          '${p(r('A text box keeps its own lines, and the text goes round it.', '<w:sz w:val="18"/>'), '<w:spacing w:after="0"/>')}',
        ),
        170,
        86,
        x: 0,
        y: 6,
      ),
      r('${_filler[4]} ${_filler[5]} ${_filler[1]}'),
    ], _both),
    p('Letters', '<w:pStyle w:val="Heading1"/>'),
    p([
      r('Bold', bold),
      r(', '),
      r('italic', italic),
      r(', '),
      r('both', '$bold$italic'),
      r(', '),
      r('underlined', '<w:u w:val="single"/>'),
      r(', '),
      r('double', '<w:u w:val="double"/>'),
      r(', '),
      r('wavy', '<w:u w:val="wave"/>'),
      r(', '),
      r('struck', '<w:strike/>'),
      r(', '),
      r('red', '<w:color w:val="C00000"/>'),
      r(', '),
      r('marked', '<w:highlight w:val="yellow"/>'),
      r(', H'),
      r('2', '<w:vertAlign w:val="subscript"/>'),
      r('O, m'),
      r('3', '<w:vertAlign w:val="superscript"/>'),
      r(', '),
      r('Small Capitals', '<w:smallCaps/>'),
      r(', '),
      r('spaced', '<w:spacing w:val="60"/>'),
      r(', '),
      r('mono', '<w:rFonts w:ascii="Courier New" w:hAnsi="Courier New"/>'),
      r(', '),
      r('serif', '<w:rFonts w:ascii="Cambria" w:hAnsi="Cambria"/>'),
      r('.'),
    ]),
    p(
      'Accents: Çağrı Öztürk, Łukasz Żak, Nguyễn Văn, Ελλάδα, Привет. '
      'Signs: € £ ½ × ≤ … – — “quotes” ✓ ☐.',
    ),
    p([
      r('Arabic: '),
      r('مرحبا بالعالم', '<w:rtl/>'),
      r(' and Hindi: नमस्ते.'),
    ]),
    p('Changes and fields', '<w:pStyle w:val="Heading1"/>'),
    p([
      r('This sentence was '),
      '<w:del w:id="5" w:author="Jem"><w:r><w:delText>badly</w:delText></w:r>'
          '</w:del>',
      '<w:ins w:id="6" w:author="Jem">${r('well')}</w:ins>',
      r(' written. An equation: '),
      '<m:oMath><m:r><m:t>x=</m:t></m:r><m:f><m:num><m:r><m:t>a+b</m:t></m:r>'
          '</m:num><m:den><m:r><m:t>2</m:t></m:r></m:den></m:f></m:oMath>',
      r('.'),
    ]),
    p(
      '<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
      '<wp:extent cx="4572000" cy="1828800"/><wp:docPr id="9" name="c"/>'
      '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/'
      'drawingml/2006/chart"><c:chart r:id="rIdC"/></a:graphicData>'
      '</a:graphic></wp:inline></w:drawing></w:r>',
    ),
    p('After the chart.'),
  ].join(),
  links: {
    'rIdP': ('image', 'media/photo.png'),
    'rIdC': ('chart', 'charts/chart1.xml'),
  },
  parts: {
    'media/photo.png': _portrait(),
    'charts/chart1.xml':
        '$_xml<c:chartSpace $_spaces><c:chart><c:title><c:tx><c:rich><a:p>'
        '<a:r><a:t>Rain by month</a:t></a:r></a:p></c:rich></c:tx></c:title>'
        '<c:plotArea><c:layout/><c:barChart><c:barDir val="col"/><c:grouping '
        'val="clustered"/><c:ser><c:idx val="0"/><c:order val="0"/><c:tx>'
        '<c:strRef><c:f>A</c:f><c:strCache><c:ptCount val="1"/><c:pt idx="0">'
        '<c:v>Rain</c:v></c:pt></c:strCache></c:strRef></c:tx><c:cat>'
        '<c:strRef><c:f>B</c:f><c:strCache><c:ptCount val="2"/><c:pt idx="0">'
        '<c:v>Jan</c:v></c:pt><c:pt idx="1"><c:v>Feb</c:v></c:pt>'
        '</c:strCache></c:strRef></c:cat><c:val><c:numRef><c:f>C</c:f>'
        '<c:numCache><c:formatCode>General</c:formatCode><c:ptCount val="2"/>'
        '<c:pt idx="0"><c:v>41</c:v></c:pt><c:pt idx="1"><c:v>56</c:v></c:pt>'
        '</c:numCache></c:numRef></c:val></c:ser><c:axId val="1"/><c:axId '
        'val="2"/></c:barChart><c:catAx><c:axId val="1"/><c:scaling/><c:axPos '
        'val="b"/><c:crossAx val="2"/></c:catAx><c:valAx><c:axId val="2"/>'
        '<c:scaling/><c:axPos val="l"/><c:crossAx val="1"/></c:valAx>'
        '</c:plotArea></c:chart></c:chartSpace>',
  },
);

/// About a hundred pages with a camera's photo on every third.
Uint8List thickReport() {
  final photos = {
    for (var i = 0; i < 8; i++)
      'media/p$i.jpg': encodeJpeg(
        photo(3000 + 8 * i, 2000, noise: 24),
        quality: 88,
      ),
  };
  return docx(
    [
      for (var i = 0; i < 100; i++) ...[
        heading(1, 'Part ${i + 1}'),
        for (var k = 0; k < (i % 3 == 0 ? 5 : 11); k++)
          p(_filler[(i + k) % _filler.length], _both),
        if (i % 3 == 0) p(picture('rIdP${i ~/ 3 % 8}', 420, 280), _center),
        p('<w:r><w:br w:type="page"/></w:r>'),
      ],
    ].join(),
    links: {for (var i = 0; i < 8; i++) 'rIdP$i': ('image', 'media/p$i.jpg')},
    parts: photos,
  );
}

/// Every sample, by name.
Map<String, Uint8List Function()> get wordSamples => {
  'statement': statementOfPurpose,
  'letter': recommendationLetter,
  'cv': curriculumVitae,
  'form': applicationForm,
  'report': longReport,
  'hard': hardParts,
};

/// Where the text mentions footnote [id].
String noteMark(int id) =>
    '<w:r><w:rPr><w:rStyle w:val="FootnoteReference"/></w:rPr>'
    '<w:footnoteReference w:id="$id"/></w:r>';

/// What [docx] needs for [notes]: its links and parts.
({Map<String, (String, String)> links, Map<String, Object> parts}) footnotes(
  Map<int, String> notes,
) => (
  links: {'rIdNotes': ('footnotes', 'footnotes.xml')},
  parts: {
    'footnotes.xml':
        '$_xml<w:footnotes $_spaces>${[for (final MapEntry(:key, :value) in notes.entries) '<w:footnote w:id="$key">${p(value, '<w:pStyle w:val="FootnoteText"/>')}</w:footnote>'].join()}</w:footnotes>',
  },
);
