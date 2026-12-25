import 'word_styles.dart';
import 'xml.dart';

/// How letters look, everything worked out.
class RunStyle {
  RunStyle(Props p)
    : font = p['font'] as String? ?? 'Times New Roman',
      fontHigh = p['fontHigh'] as String?,
      fontEast = p['fontEast'] as String?,
      fontComplex = p['fontComplex'] as String?,
      size = p['size'] as double? ?? 10,
      bold = p['b'] == true,
      italic = p['i'] == true,
      caps = p['caps'] == true,
      smallCaps = p['smallCaps'] == true,
      strike = p['strike'] == true,
      doubleStrike = p['dstrike'] == true,
      hidden = p['vanish'] == true,
      color = _or(p['color']),
      under = p['under'] as String? ?? 'none',
      underColor = p['underColor'] as int?,
      highlight = _or(p['highlight']),
      shade = _or(p['shade']),
      vert = p['vert'] as String? ?? 'baseline',
      raise = p['raise'] as double? ?? 0,
      spacing = p['spacing'] as double? ?? 0,
      scale = p['scale'] as double? ?? 1,
      box = p['box'] as Edge? ?? Edge.none;

  /// The same for styles that look the same.
  late final String key = [
    font, fontHigh, fontEast, fontComplex, size, bold, italic, caps, //
    smallCaps, strike, doubleStrike, hidden, color, under, underColor,
    highlight, shade, vert, raise, spacing, scale, identityHashCode(box),
  ].join('|');

  static int? _or(Object? v) => v is int && v >= 0 ? v : null;

  final String font;
  final String? fontHigh;
  final String? fontEast;
  final String? fontComplex;
  final double size;
  final bool bold;
  final bool italic;
  final bool caps;
  final bool smallCaps;
  final bool strike;
  final bool doubleStrike;
  final bool hidden;

  /// Null: black, or white on something dark.
  final int? color;
  final String under;
  final int? underColor;
  final int? highlight;
  final int? shade;
  final String vert;
  final double raise;
  final double spacing;
  final double scale;
  final Edge box;
}

/// What's in a paragraph, in order.
sealed class Inline {
  const Inline();
}

class TextInline extends Inline {
  const TextInline(this.text, this.style, {this.link});
  final String text;
  final RunStyle style;

  /// A web address, or "#place" in the document.
  final String? link;
}

class TabInline extends Inline {
  const TabInline(this.style);
  final RunStyle style;
}

/// A Tab to a fixed place in the line (`w:ptab`).
class PlaceTabInline extends Inline {
  const PlaceTabInline(this.style, this.align, this.leader);
  final RunStyle style;
  final String align;
  final String leader;
}

enum BreakKind { line, page, column }

class BreakInline extends Inline {
  const BreakInline(this.kind, this.style);
  final BreakKind kind;
  final RunStyle style;
}

/// A page number or count, filled in once the page is known.
class PageInline extends Inline {
  const PageInline(this.what, this.style);

  /// "page", "pages" or "section".
  final String what;
  final RunStyle style;
}

class NoteInline extends Inline {
  const NoteInline(this.number, this.note, this.style);
  final String number;
  final List<Block> note;
  final RunStyle style;
}

/// A place links go to.
class MarkInline extends Inline {
  const MarkInline(this.name);
  final String name;
}

/// A picture, shape or text box: in the line, or placed on the page.
class DrawingInline extends Inline {
  const DrawingInline(this.drawing, this.style, {this.link});
  final Drawing drawing;
  final RunStyle style;
  final String? link;
}

/// Where a floating drawing goes.
class Anchor {
  const Anchor({
    this.fromX = 'column',
    this.fromY = 'paragraph',
    this.x = 0,
    this.y = 0,
    this.alignX,
    this.alignY,
    this.partX,
    this.partY,
    this.wrap = 'none',
    this.side = 'bothSides',
    this.behind = false,
    this.left = 0,
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
  });

  final String fromX;
  final String fromY;
  final double x;
  final double y;
  final String? alignX;
  final String? alignY;

  /// Placed at a part of the page or margin (0 to 1).
  final double? partX;
  final double? partY;

  /// "none", "square" or "topAndBottom".
  final String wrap;

  /// "bothSides", "left", "right" or "largest".
  final String side;
  final bool behind;

  /// Room kept round it.
  final double left;
  final double top;
  final double right;
  final double bottom;
}

class Drawing {
  const Drawing({
    required this.width,
    required this.height,
    this.picture,
    this.crop = const [0, 0, 0, 0],
    this.turn = 0,
    this.flipX = false,
    this.flipY = false,
    this.shape,
    this.fill,
    this.line,
    this.lineWidth = .75,
    this.dash = false,
    this.blocks = const [],
    this.inset = const [7.2, 3.6, 7.2, 3.6],
    this.valign = 'top',
    this.grows = false,
    this.parts = const [],
    this.anchor,
    this.missing,
    this.arrowStart = false,
    this.arrowEnd = false,
  });

  final double width;
  final double height;

  /// The part of the file the picture is in.
  final String? picture;

  /// Cut off left, top, right and bottom, as parts of the picture.
  final List<double> crop;
  final double turn;
  final bool flipX;
  final bool flipY;

  /// "rect", "ellipse", "roundRect", "line" ...
  final String? shape;
  final int? fill;
  final int? line;
  final double lineWidth;
  final bool dash;

  /// Text in it.
  final List<Block> blocks;
  final List<double> inset;
  final String valign;

  /// As tall as its text needs.
  final bool grows;

  /// Drawings in a group, each at its own place in it.
  final List<(double x, double y, Drawing d)> parts;
  final Anchor? anchor;

  /// What it is, when it can't be drawn here ("a chart").
  final String? missing;
  final bool arrowStart;
  final bool arrowEnd;
}

sealed class Block {
  const Block();
}

/// A list's number or bullet.
class ListLabel {
  const ListLabel(this.text, this.style, this.suffix, this.align);
  final String text;
  final RunStyle style;
  final String suffix;
  final String align;
}

class ParagraphBlock extends Block {
  ParagraphBlock(
    this.props,
    this.items, {
    required this.mark,
    this.label,
    this.styleId,
    this.heading,
    this.math = false,
  }) : align = props['align'] as String? ?? 'left',
       left = _n(props['left']),
       right = _n(props['right']),
       first = _n(props['first']),
       before = props['beforeAuto'] == true ? 14 : _n(props['before']),
       after = props['afterAuto'] == true ? 14 : _n(props['after']),
       line = props['line'] as double? ?? 1,
       lineRule = props['lineRule'] as String? ?? 'auto',
       contextual = props['contextualSpacing'] == true,
       keepNext = props['keepNext'] == true,
       keepLines = props['keepLines'] == true,
       widow = props['widowControl'] != false,
       pageBefore = props['pageBreakBefore'] == true,
       rtl = props['bidi'] == true,
       shade = switch (props['shade']) {
         final int c when c >= 0 => c,
         _ => null,
       },
       borders = props['edges'] as Map<String, Edge>? ?? const {},
       tabs = [
         for (final t
             in (props['tabs'] as Map<int, TabStop>? ?? const {}).values)
           if (t.kind != 'clear' && t.kind != 'bar') t,
       ]..sort((a, b) => a.at.compareTo(b.at));

  static double _n(Object? v) => v is double ? v.clamp(-1600.0, 1600.0) : 0;

  final Props props;
  final List<Inline> items;

  /// The look of the paragraph's end: how tall an empty one is.
  final RunStyle mark;
  final ListLabel? label;
  final String? styleId;

  /// 1 to 9 for headings.
  final int? heading;
  final bool math;

  final String align;
  final double left;
  final double right;
  final double first;
  final double before;
  final double after;
  final double line;
  final String lineRule;
  final bool contextual;
  final bool keepNext;
  final bool keepLines;
  final bool widow;
  final bool pageBefore;
  final bool rtl;
  final int? shade;
  final Map<String, Edge> borders;
  final List<TabStop> tabs;

  bool get boxed => shade != null || borders.values.any((e) => e.shown);

  /// Whether [o]'s box and this one's are drawn as one.
  bool sameBox(ParagraphBlock o) {
    if (shade != o.shade || left != o.left || right != o.right) return false;
    for (final k in const ['top', 'bottom', 'left', 'right', 'between']) {
      if ((borders[k] ?? Edge.none) != (o.borders[k] ?? Edge.none)) {
        return false;
      }
    }
    return true;
  }
}

class CellBlock {
  CellBlock({
    required this.column,
    required this.span,
    required this.blocks,
    required this.padding,
    required this.borders,
    this.shade,
    this.valign = 'top',
    this.merge,
    this.turn = 0,
    this.width,
  });

  final int column;
  final int span;
  final List<Block> blocks;

  /// Left, top, right, bottom.
  final List<double> padding;
  final Map<String, Edge> borders;
  final int? shade;
  final String valign;

  /// "restart" or "continue" of a cell merged down.
  final String? merge;

  /// Text turned 90 or 270 degrees.
  final int turn;

  /// Asked for, in points.
  final double? width;
}

class RowBlock {
  RowBlock(
    this.cells, {
    this.height = 0,
    this.exact = false,
    this.whole = false,
    this.header = false,
  });

  final List<CellBlock> cells;
  final double height;
  final bool exact;

  /// Never split over two pages.
  final bool whole;

  /// Repeated on every page.
  final bool header;
}

class TableBlock extends Block {
  TableBlock(
    this.rows, {
    required this.grid,
    required this.borders,
    this.align = 'left',
    this.indent = 0,
    this.width,
    this.part,
    this.fixed = false,
    this.anchor,
    this.rtl = false,
  });

  final List<RowBlock> rows;

  /// Column widths as the file has them; zeros when it doesn't say.
  final List<double> grid;
  final Map<String, Edge> borders;
  final String align;
  final double indent;

  /// Asked for: points, or [part] of the room there is.
  final double? width;
  final double? part;
  final bool fixed;
  final Anchor? anchor;
  final bool rtl;
}

/// Pages laid out alike.
class Section {
  Section(Xml? x)
    : pageWidth = _size(x?.child('w:pgSz')?['w:w'], 612),
      pageHeight = _size(x?.child('w:pgSz')?['w:h'], 792),
      left = _m(x, 'left', 72).abs(),
      right = _m(x, 'right', 72).abs(),
      top = _m(x, 'top', 72),
      bottom = _m(x, 'bottom', 72),
      headerAt = _m(x, 'header', 36).abs(),
      footerAt = _m(x, 'footer', 36).abs(),
      gutter = _m(x, 'gutter', 0).abs(),
      start = x?.val('w:type') ?? 'nextPage',
      titlePage = x?.child('w:titlePg') != null && isOn(x!.child('w:titlePg')!),
      valign = x?.val('w:vAlign') ?? 'top',
      numberFrom = int.tryParse(x?.child('w:pgNumType')?['w:start'] ?? ''),
      numberFormat = x?.child('w:pgNumType')?['w:fmt'] ?? 'decimal',
      borders = edges(x?.child('w:pgBorders')),
      bordersFrom = x?.child('w:pgBorders')?['w:offsetFrom'] ?? 'text' {
    final c = x?.child('w:cols');
    final n = (int.tryParse(c?['w:num'] ?? '') ?? 1).clamp(1, 12);
    final gap = (twips(c?['w:space']) ?? 36).clamp(0.0, 400.0);
    line = const {'1', 'true', 'on'}.contains(c?['w:sep']);
    final room = pageWidth - left - right - gutter;
    final own = c?.all('w:col').toList() ?? const <Xml>[];
    if (own.length > 1 &&
        const {'0', 'false', 'off'}.contains(c?['w:equalWidth'])) {
      var at = 0.0;
      columns = [];
      for (final o in own) {
        final w = (twips(o['w:w']) ?? room / own.length).clamp(12.0, 2000.0);
        columns.add((at, w));
        at += w + (twips(o['w:space']) ?? 0);
      }
    } else {
      final w = (room - gap * (n - 1)) / n;
      columns = w < 12
          ? [(0, room < 12 ? 12 : room)]
          : [for (var i = 0; i < n; i++) (i * (w + gap), w)];
    }
  }

  static double _size(String? s, double normal) {
    final v = twips(s);
    return v == null || v < 36 ? normal : v.clamp(36.0, 3200.0);
  }

  static double _m(Xml? x, String side, double normal) =>
      (twips(x?.child('w:pgMar')?['w:$side']) ?? normal).clamp(-1500, 1500);

  final double pageWidth;
  final double pageHeight;
  final double left;
  final double right;
  final double top;
  final double bottom;
  final double headerAt;
  final double footerAt;
  final double gutter;
  final String start;
  final bool titlePage;
  final String valign;
  final int? numberFrom;
  final String numberFormat;
  final Map<String, Edge> borders;
  final String bordersFrom;

  /// Left edge (from the margin) and width of each column.
  late final List<(double, double)> columns;

  /// A line between columns.
  late final bool line;

  final blocks = <Block>[];

  /// By "default", "first" and "even".
  final headers = <String, List<Block>>{};
  final footers = <String, List<Block>>{};
}

/// A Word file, read and ready to lay out.
class WordDocument {
  final sections = <Section>[];
  final endnotes = <Block>[];
  bool evenAndOdd = false;
  double defaultTab = 36;

  /// The version of Word it behaves like (15: 2013 and later).
  int mode = 12;

  /// The space after a paragraph and before the next are both kept.
  bool addsSpace = false;
  String? title;

  /// What may look different, in plain words.
  final warnings = <String>{};

  /// Page counts inside the text: they need a second go.
  bool countsPages = false;
}
