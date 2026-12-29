import 'dart:async';
import 'dart:typed_data';

import 'convert_host.dart';
import 'converter_jobs.dart';
import 'converter_problem.dart';
import 'jpeg.dart';
import 'text_reader.dart' show ReadLine;

/// The person pressed Cancel.
class ConvertCancelled implements Exception {
  const ConvertCancelled();
}

/// A job under way.
class ConvertRun {
  ConvertRun(this.result, this._cancel);
  final Future<List<ConvertedFile>> result;
  final void Function() _cancel;

  /// Stops it; [result] ends with [ConvertCancelled].
  void cancel() => _cancel();
}

class _Turns implements ConvertHost {
  _Turns(this.inner, this.onProgress);
  final ConvertHost inner;
  final void Function(double, String) onProgress;
  bool stopped = false;

  Future<T> _then<T>(Future<T> Function() f) async {
    // Lets the screen draw (and Cancel be pressed) between steps.
    await Future<void>.delayed(const Duration(milliseconds: 1));
    if (stopped) throw const ConvertCancelled();
    return f();
  }

  @override
  Future<Pixels> decode(Uint8List bytes, {int? maxSide}) =>
      _then(() => inner.decode(bytes, maxSide: maxSide));
  @override
  Future<int> openPdf(Uint8List bytes) => _then(() => inner.openPdf(bytes));
  @override
  Future<Pixels> render(int pdf, int page, double scale) =>
      _then(() => inner.render(pdf, page, scale));
  @override
  Future<(Pixels, double, double, double)> words(
    String text, {
    bool bold = false,
    bool italic = false,
    int color = 0,
  }) =>
      _then(() => inner.words(text, bold: bold, italic: italic, color: color));
  @override
  Future<Uint8List> font(String name) => _then(() => inner.font(name));
  @override
  Future<List<List<ReadLine>>> read(List<Uint8List> jpegs) =>
      _then(() => inner.read(jpegs));
  @override
  void progress(double done, String doing) {
    if (stopped) throw const ConvertCancelled();
    onProgress(done, doing);
  }
}

ConvertRun startConvert(
  ConvertJob job,
  ConvertHost host, {
  void Function(double done, String doing)? onProgress,
}) {
  final turns = _Turns(host, onProgress ?? (_, _) {});
  Future<List<ConvertedFile>> go() async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (turns.stopped) throw const ConvertCancelled();
    try {
      return await job.run(turns);
    } on ConvertCancelled {
      rethrow;
    } on ConverterProblem {
      rethrow;
    } catch (e, s) {
      throw ConverterProblem(
        'This file couldn’t be converted: it may be damaged.',
        detail: '${e.runtimeType}\n$s',
      );
    }
  }

  return ConvertRun(go(), () => turns.stopped = true);
}
