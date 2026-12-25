import 'dart:typed_data';

import 'package:archive/archive.dart' as archive;

import 'converter_problem.dart';

/// Unpacks [data] (with [raw], deflate without the zlib header, as in zip
/// files). Damaged data gives what could be read; more than [max] bytes is
/// refused.
Uint8List inflate(Uint8List data, {int? max, bool raw = false}) {
  final all = max ?? ConverterLimits.unpackedPart;
  final read = _Inflater(data, raw ? 0 : 2, all);
  try {
    read.run();
  } on ConverterProblem {
    rethrow;
  } catch (_) {
    // Cut short: keep what came out.
  }
  return read.result;
}

/// Packs [data] with a zlib header (or [raw], for zip files).
Uint8List deflate(Uint8List data, {bool raw = false}) => Uint8List.fromList(
  raw
      ? archive.Deflate(data).getBytes()
      : const archive.ZLibEncoder().encode(data),
);

class _Inflater {
  _Inflater(this.data, this.pos, this.max);

  final Uint8List data;
  final int max;
  int pos;
  int _bits = 0;
  int _count = 0;
  Uint8List _out = Uint8List(65536);
  int _length = 0;

  Uint8List get result => Uint8List.sublistView(_out, 0, _length);

  static const _lengthBase = [
    3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, //
    59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
  ];
  static const _lengthExtra = [
    0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, //
    5, 5, 5, 5, 0,
  ];
  static const _distBase = [
    1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, //
    513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
  ];
  static const _distExtra = [
    0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, //
    10, 11, 11, 12, 12, 13, 13,
  ];
  static const _order = [
    16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15, //
  ];

  int _take(int n) {
    while (_count < n) {
      _bits |= data[pos++] << _count;
      _count += 8;
    }
    final v = _bits & ((1 << n) - 1);
    _bits >>= n;
    _count -= n;
    return v;
  }

  int _symbol((List<int>, List<int>) table) {
    final (counts, symbols) = table;
    var code = 0, first = 0, index = 0;
    for (var len = 1; len < 16; len++) {
      code |= _take(1);
      final count = counts[len];
      if (code - count < first) return symbols[index + (code - first)];
      index += count;
      first = (first + count) << 1;
      code <<= 1;
    }
    throw const FormatException();
  }

  (List<int>, List<int>) _table(List<int> lengths) {
    final counts = List.filled(16, 0);
    for (final l in lengths) {
      counts[l]++;
    }
    counts[0] = 0;
    final offsets = List.filled(16, 0);
    for (var i = 1; i < 15; i++) {
      offsets[i + 1] = offsets[i] + counts[i];
    }
    final symbols = List.filled(lengths.length, 0);
    for (var i = 0; i < lengths.length; i++) {
      if (lengths[i] != 0) symbols[offsets[lengths[i]]++] = i;
    }
    return (counts, symbols);
  }

  void _room(int n) {
    if (_length + n > max) {
      throw const ConverterProblem(
        'This file unpacks to far more than it should, so it was stopped.',
      );
    }
    if (_length + n <= _out.length) return;
    var size = _out.length * 2;
    while (size < _length + n) {
      size *= 2;
    }
    _out = Uint8List(size)..setRange(0, _length, _out);
  }

  void run() {
    var last = false;
    while (!last) {
      last = _take(1) == 1;
      switch (_take(2)) {
        case 0:
          _bits = 0;
          _count = 0;
          final n = data[pos] | (data[pos + 1] << 8);
          pos += 4;
          _room(n);
          _out.setRange(_length, _length + n, data, pos);
          _length += n;
          pos += n;
        case 1:
          _codes(
            _table([
              for (var i = 0; i < 288; i++)
                i < 144
                    ? 8
                    : i < 256
                    ? 9
                    : i < 280
                    ? 7
                    : 8,
            ]),
            _table(List.filled(30, 5)),
          );
        case 2:
          final literals = _take(5) + 257;
          final distances = _take(5) + 1;
          final codes = _take(4) + 4;
          final lengths = List.filled(19, 0);
          for (var i = 0; i < codes; i++) {
            lengths[_order[i]] = _take(3);
          }
          final head = _table(lengths);
          final all = <int>[];
          while (all.length < literals + distances) {
            final s = _symbol(head);
            if (s < 16) {
              all.add(s);
            } else if (s == 16) {
              all.addAll(List.filled(3 + _take(2), all.last));
            } else if (s == 17) {
              all.addAll(List.filled(3 + _take(3), 0));
            } else {
              all.addAll(List.filled(11 + _take(7), 0));
            }
          }
          _codes(
            _table(all.sublist(0, literals)),
            _table(all.sublist(literals, literals + distances)),
          );
        default:
          throw const FormatException();
      }
    }
  }

  void _codes((List<int>, List<int>) literal, (List<int>, List<int>) distance) {
    while (true) {
      final s = _symbol(literal);
      if (s == 256) return;
      if (s < 256) {
        _room(1);
        _out[_length++] = s;
        continue;
      }
      final n = _lengthBase[s - 257] + _take(_lengthExtra[s - 257]);
      final d = _symbol(distance);
      final back = _distBase[d] + _take(_distExtra[d]);
      if (back > _length) throw const FormatException();
      _room(n);
      for (var i = 0; i < n; i++) {
        _out[_length] = _out[_length - back];
        _length++;
      }
    }
  }
}
