import 'dart:io';
import 'dart:typed_data';

import 'ttf.dart';

/// Windows' fonts, found by family name. Only each file's first pages are
/// read until one is wanted.
class InstalledFonts {
  Map<String, List<(String path, int index)>>? _files;

  /// Every style of [family] (lower or upper case).
  List<(Uint8List bytes, int index)> find(String family) {
    if (!Platform.isWindows) return const [];
    final files = _files ??= _look();
    return [
      for (final (path, index)
          in files[family.toLowerCase()] ?? const <(String, int)>[])
        ?_read(path, index),
    ];
  }

  (Uint8List, int)? _read(String path, int index) {
    try {
      return (File(path).readAsBytesSync(), index);
    } on FileSystemException {
      return null;
    }
  }

  static Map<String, List<(String, int)>> _look() {
    final out = <String, List<(String, int)>>{};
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
        for (final (name, index) in _names(f)) {
          (out[name.toLowerCase()] ??= []).add((f.path, index));
        }
      }
    }
    return out;
  }

  static List<(String, int)> _names(File file) {
    RandomAccessFile? f;
    try {
      f = file.openSync();
      ByteData at(int from, int n) {
        f!.setPositionSync(from);
        final b = f.readSync(n);
        if (b.length < n) throw const FormatException();
        return ByteData.sublistView(b);
      }

      final head = at(0, 12);
      final starts = head.getUint32(0) == 0x74746366
          ? () {
              final n = head.getUint32(8).clamp(0, 32);
              final d = at(12, 4 * n);
              return [for (var i = 0; i < n; i++) d.getUint32(4 * i)];
            }()
          : [0];
      final out = <(String, int)>[];
      for (final (i, start) in starts.indexed) {
        final n = at(start + 4, 2).getUint16(0).clamp(0, 100);
        final d = at(start + 12, 16 * n);
        for (var k = 0; k < n; k++) {
          if (d.getUint32(16 * k) != 0x6e616d65) continue;
          final size = d.getUint32(16 * k + 12);
          if (size > 1 << 20) break;
          final name = Ttf.nameIn(at(d.getUint32(16 * k + 8), size), {
            'name': (0, size),
          });
          if (name != null) out.add((name, i));
        }
      }
      return out;
    } on Exception {
      return const [];
    } on RangeError {
      return const [];
    } finally {
      f?.closeSync();
    }
  }
}
