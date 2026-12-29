import 'dart:convert';
import 'dart:typed_data';

import '../converter_problem.dart';
import '../deflate.dart';

const _damaged = ConverterProblem('This file is damaged and can’t be read.');

/// Where pictures for a PDF come from, by name.
abstract interface class PartSource {
  Uint8List? operator [](String name);

  /// It won't be asked for again.
  void forget(String name);
}

/// Pictures held in memory.
class HeldParts implements PartSource {
  HeldParts([Map<String, Uint8List>? parts]) : parts = parts ?? {};
  final Map<String, Uint8List> parts;

  @override
  Uint8List? operator [](String name) => parts[name];
  @override
  void forget(String name) {}
}

/// The parts of a Word or Excel file (a zip), each unpacked when it's asked for and
/// never past what the converter takes on.
class ZipParts implements PartSource {
  ZipParts(this._data) {
    _read();
  }

  final Uint8List _data;
  final _at = <String, (int offset, int packed, int method)>{};
  final _kept = <String, Uint8List>{};
  int _unpacked = 0;

  Iterable<String> get names => _at.keys;
  bool has(String name) => _at.containsKey(_key(name));

  static String _key(String name) =>
      (name.startsWith('/') ? name.substring(1) : name).toLowerCase();

  void _read() {
    final d = ByteData.sublistView(_data);
    // The list of files is at the end, before a comment of up to 64 KB.
    var end = -1;
    for (
      var i = _data.length - 22;
      i >= 0 && i > _data.length - 22 - 65536;
      i--
    ) {
      if (d.getUint32(i, Endian.little) == 0x06054b50) {
        end = i;
        break;
      }
    }
    if (end < 0) throw _damaged;
    final count = d.getUint16(end + 10, Endian.little);
    var p = d.getUint32(end + 16, Endian.little);
    for (var i = 0; i < count; i++) {
      if (p + 46 > _data.length ||
          d.getUint32(p, Endian.little) != 0x02014b50) {
        break;
      }
      final flags = d.getUint16(p + 8, Endian.little);
      final method = d.getUint16(p + 10, Endian.little);
      final packed = d.getUint32(p + 20, Endian.little);
      final n = d.getUint16(p + 28, Endian.little);
      final extra = d.getUint16(p + 30, Endian.little);
      final comment = d.getUint16(p + 32, Endian.little);
      final offset = d.getUint32(p + 42, Endian.little);
      if (p + 46 + n > _data.length) break;
      final name = utf8.decode(
        Uint8List.sublistView(_data, p + 46, p + 46 + n),
        allowMalformed: true,
      );
      if (flags & 1 != 0) {
        throw const ConverterProblem(
          'This file has a password. Open it, take the password off and '
          'save a copy first.',
        );
      }
      _at[_key(name.replaceAll(r'\', '/'))] = (offset, packed, method);
      p += 46 + n + extra + comment;
    }
    if (_at.isEmpty) throw _damaged;
  }

  /// Part [name], or null when there is none (or it can't be read).
  @override
  Uint8List? operator [](String name) {
    final key = _key(name);
    final done = _kept[key];
    if (done != null) return done;
    final at = _at[key];
    if (at == null) return null;
    final (offset, packed, method) = at;
    if (offset + 30 > _data.length) return null;
    final d = ByteData.sublistView(_data);
    if (d.getUint32(offset, Endian.little) != 0x04034b50) return null;
    final start =
        offset +
        30 +
        d.getUint16(offset + 26, Endian.little) +
        d.getUint16(offset + 28, Endian.little);
    if (start > _data.length) return null;
    final stop = start + packed > _data.length ? _data.length : start + packed;
    final raw = Uint8List.sublistView(_data, start, stop);
    final room = ConverterLimits.unpackedWord - _unpacked;
    final Uint8List out;
    switch (method) {
      case 0:
        out = raw;
      case 8:
        out = inflate(
          raw,
          max: room < ConverterLimits.unpackedPart
              ? (room < 0 ? 0 : room)
              : ConverterLimits.unpackedPart,
          raw: true,
        );
      default:
        return null;
    }
    _unpacked += out.length;
    return _kept[key] = out;
  }

  /// Part [name] forgotten: a picture already used.
  @override
  void forget(String name) => _kept.remove(_key(name));
}
