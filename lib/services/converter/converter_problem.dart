/// Why a file couldn't be converted, in words for the person.
class ConverterProblem implements Exception {
  const ConverterProblem(this.message, {this.detail});
  final String message;

  /// What went wrong inside, for the diagnostics only.
  final String? detail;

  @override
  String toString() => message;
}

/// How much the converter takes on, so a broken or hostile file can't fill
/// the memory of a phone.
abstract final class ConverterLimits {
  /// One file.
  static const int fileBytes = 150 * 1024 * 1024;

  /// A Word file, and the text in it once unpacked (thousands of pages).
  static const int wordBytes = 60 * 1000 * 1000;
  static const int wordText = 20 * 1024 * 1024;

  static const wordTooBig = ConverterProblem(
    'This Word file is over 60 MB, too big for this page. In Word: Save as › '
    'Tools › Compress Pictures, or split it in two.',
  );

  /// A table.
  static const int sheetBytes = 30 * 1000 * 1000;
  static const sheetTooBig = ConverterProblem(
    'this table is over 30 MB, too big for this page. Save the sheet you '
    'need as a file of its own.',
  );

  /// Everything chosen together.
  static const int allBytes = 300 * 1024 * 1024;

  /// One part of a file once unpacked (a page's text, a picture).
  static const int unpackedPart = 200 * 1024 * 1024;

  /// All parts of a Word file once unpacked.
  static const int unpackedWord = 200 * 1024 * 1024;

  /// Pictures: width x height.
  static const int pixels = 120 * 1000 * 1000;

  static const int pages = 3000;
}

/// "820 KB", "2.4 MB".
String sizeInWords(int bytes) {
  if (bytes < 1000) return '$bytes B';
  if (bytes < 999500) return '${(bytes / 1000).round()} KB';
  final mb = (bytes / 1000000).toStringAsFixed(1);
  return '${mb.endsWith('.0') ? mb.substring(0, mb.length - 2) : mb} MB';
}
