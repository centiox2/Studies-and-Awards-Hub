import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'converter_problem.dart';

class _Capped extends ByteConversionSink {
  _Capped(this.max);
  final int max;
  final out = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (out.length + chunk.length > max) {
      throw const ConverterProblem(
        'This file unpacks to far more than it should, so it was stopped.',
      );
    }
    out.add(chunk);
  }

  @override
  void close() {}
}

/// Unpacks [data] (with [raw], deflate without the zlib header, as in zip
/// files). Damaged data gives what could be read; more than [max] bytes is
/// refused.
Uint8List inflate(Uint8List data, {int? max, bool raw = false}) {
  final sink = _Capped(max ?? ConverterLimits.unpackedPart);
  final input = ZLibDecoder(raw: raw).startChunkedConversion(sink);
  try {
    // Small pieces: each can grow a thousandfold before it is counted.
    const step = 8192;
    for (var i = 0; i < data.length; i += step) {
      input.add(
        Uint8List.sublistView(
          data,
          i,
          i + step < data.length ? i + step : data.length,
        ),
      );
    }
    input.close();
  } on ConverterProblem {
    rethrow;
  } catch (_) {
    // Cut short or a wrong checksum: keep what came out.
  }
  return sink.out.takeBytes();
}

/// Packs [data] with a zlib header (or [raw], for zip files).
Uint8List deflate(Uint8List data, {bool raw = false}) {
  final out = ZLibEncoder(level: 7, raw: raw).convert(data);
  return out is Uint8List ? out : Uint8List.fromList(out);
}
