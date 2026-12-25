import 'dart:io';
import 'dart:typed_data';

import 'ttf.dart';

/// Windows' fonts, found by family name. Only each file's first pages are
/// read until one is wanted.
class InstalledFonts {
  Map<String, List<InstalledFont>>? _files;

  /// Every style of [family] (lower or upper case).
  List<InstalledFont> find(String family) {
    if (!Platform.isWindows) return const [];
    return (_files ??= _look())[family.toLowerCase()] ?? const [];
  }

  static Uint8List? _read(File file) {
    try {
      return file.readAsBytesSync();
    } on FileSystemException {
      return null;
    }
  }

  static Map<String, List<InstalledFont>> _look() {
    final out = <String, List<InstalledFont>>{};
    final local = Platform.environment['LOCALAPPDATA'];
    for (final folder in [
      '${Platform.environment['WINDIR'] ?? r'C:\Windows'}\\Fonts',
      if (local != null) ...[
        '$local\\Microsoft\\Windows\\Fonts',
        // Those Office fetches when they're first used (Aptos).
        '$local\\Microsoft\\FontCache\\4\\CloudFonts',
      ],
    ]) {
      final List<FileSystemEntity> list;
      try {
        final dir = Directory(folder);
        if (!dir.existsSync()) continue;
        list = dir.listSync(recursive: folder.endsWith('CloudFonts'));
      } on FileSystemException {
        continue;
      }
      for (final f in list) {
        final p = f.path.toLowerCase();
        if (f is! File || !(p.endsWith('.ttf') || p.endsWith('.ttc'))) continue;
        for (final (name, font) in _fonts(f)) {
          (out[name.toLowerCase()] ??= []).add(font);
        }
      }
    }
    return out;
  }

  static List<(String, InstalledFont)> _fonts(File file) =>
      _open(file, (at) {
        final head = at(0, 12);
        final starts = head.getUint32(0) == 0x74746366
            ? () {
                final n = head.getUint32(8).clamp(0, 32);
                final d = at(12, 4 * n);
                return [for (var i = 0; i < n; i++) d.getUint32(4 * i)];
              }()
            : [0];
        final out = <(String, InstalledFont)>[];
        for (final (i, start) in starts.indexed) {
          final n = at(start + 4, 2).getUint16(0).clamp(0, 100);
          final d = at(start + 12, 16 * n);
          final tables = {
            for (var k = 0; k < n; k++)
              d.getUint32(16 * k): (
                d.getUint32(16 * k + 8),
                d.getUint32(16 * k + 12),
              ),
          };
          final names = tables[0x6e616d65]; // name
          if (names == null || names.$2 > 1 << 20) continue;
          final name = Ttf.nameIn(at(names.$1, names.$2), {
            'name': (0, names.$2),
          });
          if (name == null) continue;
          final style = switch (tables[0x68656164]) {
            (final o, _)? => at(o + 44, 2).getUint16(0), // head
            _ => 0,
          };
          final bold = style & 1 != 0;
          out.add((
            name,
            InstalledFont(
              index: i,
              bold: bold,
              italic: style & 2 != 0,
              weight: switch (tables[0x4f532f32]) {
                (final o, _)? => at(o + 4, 2).getUint16(0), // OS/2
                _ => bold ? 700 : 400,
              },
              read: () => _read(file),
              letters: () => _open(file, (at) {
                final map = tables[0x636d6170]; // cmap
                final most = tables[0x6d617870]; // maxp
                if (map == null || most == null || map.$2 > 1 << 23) {
                  return null;
                }
                return CharMap(
                  at(map.$1, map.$2),
                  0,
                  at(most.$1 + 4, 2).getUint16(0),
                );
              }),
            ),
          ));
        }
        return out;
      }) ??
      const [];

  /// [what] of [file], which reads a few bytes at a time from it; null when
  /// it's damaged or can't be read.
  static T? _open<T>(File file, T? Function(ByteData Function(int, int)) what) {
    RandomAccessFile? f;
    try {
      f = file.openSync();
      return what((from, n) {
        f!.setPositionSync(from);
        final b = f.readSync(n);
        if (b.length < n) throw const FormatException();
        return ByteData.sublistView(b);
      });
    } on Exception {
      return null;
    } on RangeError {
      return null;
    } finally {
      f?.closeSync();
    }
  }
}
