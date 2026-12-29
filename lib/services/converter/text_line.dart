/// A line of writing in a picture, and where it is: parts (0 to 1) of the
/// picture's width and height.
class ReadLine {
  const ReadLine(this.text, this.left, this.top, this.width, this.height);
  final String text;
  final double left;
  final double top;
  final double width;
  final double height;
}
