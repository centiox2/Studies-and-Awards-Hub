import '../jpeg.dart';
import 'word_fonts.dart';

/// Something drawn on a page; places are in points from its top left.
sealed class Op {
  Op(this.x, this.y);
  double x;
  double y;
}

class TextOp extends Op {
  TextOp(
    super.x,
    super.y,
    this.face,
    this.size,
    this.glyphs,
    this.widths,
    this.text,
    this.color, {
    this.scale = 1,
  });

  /// [y] is the line the letters stand on.
  final Face face;
  final double size;
  final List<int> glyphs;

  /// How far each goes, all told.
  final List<double> widths;
  final String text;
  final int color;
  final double scale;

  double get width => widths.fold(0, (a, b) => a + b);
}

class FillOp extends Op {
  FillOp(super.x, super.y, this.width, this.height, this.color);
  final double width;
  final double height;
  final int color;
}

class LineOp extends Op {
  LineOp(
    super.x,
    super.y,
    this.dx,
    this.dy,
    this.width,
    this.color, {
    this.style = 'single',
  });
  final double dx;
  final double dy;
  final double width;
  final int color;
  final String style;
}

class PictureOp extends Op {
  PictureOp(
    super.x,
    super.y,
    this.width,
    this.height,
    this.part, {
    this.crop = const [0, 0, 0, 0],
    this.flipX = false,
    this.flipY = false,
  });
  final double width;
  final double height;
  final String part;
  final List<double> crop;
  final bool flipX;
  final bool flipY;
}

class ShapeOp extends Op {
  ShapeOp(
    super.x,
    super.y,
    this.width,
    this.height,
    this.kind, {
    this.fill,
    this.line,
    this.lineWidth = .75,
    this.dash = false,
    this.flipX = false,
    this.flipY = false,
    this.arrowStart = false,
    this.arrowEnd = false,
  });
  final double width;
  final double height;
  final String kind;
  final int? fill;
  final int? line;
  final double lineWidth;
  final bool dash;
  final bool flipX;
  final bool flipY;
  final bool arrowStart;
  final bool arrowEnd;
}

/// A tick or box no font here has: drawn. [y] is the line it stands on.
class SignOp extends Op {
  SignOp(super.x, super.y, this.sign, this.size, this.color);
  final String sign;
  final double size;
  final int color;
}

/// Letters no font here has, or that join up in ways this can't: drawn by
/// the device as a picture.
class WordPicture {
  const WordPicture(this.pixels, this.width, this.ascent, this.descent);
  final Pixels pixels;

  /// As parts of the letters' size.
  final double width;
  final double ascent;
  final double descent;
}

class WordPictureOp extends Op {
  WordPictureOp(super.x, super.y, this.picture, this.size, this.text);
  final WordPicture picture;
  final double size;
  final String text;
}

class LinkOp extends Op {
  LinkOp(super.x, super.y, this.width, this.height, this.to);
  final double width;
  final double height;
  final String to;
}

/// A place links go to.
class MarkOp extends Op {
  MarkOp(super.x, super.y, this.name);
  final String name;
}

/// [ops], placed from the middle of a box and turned about it.
class TurnOp extends Op {
  TurnOp(super.x, super.y, this.degrees, this.ops);
  final double degrees;
  final List<Op> ops;
}

class WordPage {
  WordPage(this.width, this.height);
  final double width;
  final double height;

  /// Behind the text, the text, and over it.
  final back = <Op>[];
  final main = <Op>[];
  final front = <Op>[];

  Iterable<Op> get all => [...back, ...main, ...front];
}
