/// A file shared into the app: a copy of it, and what it's called.
typedef SharedFile = ({String path, String name});

/// What another app shared into this one: files, or text.
class SharedItems {
  const SharedItems({this.files = const [], this.text, this.leftOut = 0});

  final List<SharedFile> files;
  final String? text;

  /// How many files couldn't be taken (too big, too many, unreadable).
  final int leftOut;

  List<String> get paths => [for (final f in files) f.path];

  /// As Android hands it over; null: nothing in it.
  static SharedItems? of(Object? raw) {
    if (raw is! Map) return null;
    final text = (raw['text'] as String?)?.trim() ?? '';
    final items = SharedItems(
      files: [
        for (final f in (raw['files'] as List?) ?? const [])
          if (f is Map) (path: '${f['path']}', name: '${f['name']}'),
      ],
      text: text.isEmpty ? null : text,
      leftOut: (raw['left_out'] as num?)?.toInt() ?? 0,
    );
    return items.files.isEmpty && items.text == null && items.leftOut == 0
        ? null
        : items;
  }
}
