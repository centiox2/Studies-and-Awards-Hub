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

/// Lines as Windows hands them over: where it is, then the words.
List<ReadLine> placedLines(String text) {
  final line = RegExp(r'^(-?\d+) (-?\d+) (\d+) (\d+) (.*)$');
  return [
    for (final l in text.split('\n'))
      if (line.firstMatch(l.trimRight()) case final m?)
        ReadLine(
          m[5]!,
          int.parse(m[1]!) / 10000,
          int.parse(m[2]!) / 10000,
          int.parse(m[3]!) / 10000,
          int.parse(m[4]!) / 10000,
        ),
  ];
}
