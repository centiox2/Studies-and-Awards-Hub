import 'dart:async';
import 'dart:isolate';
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

/// Asks the screen's side for what only it can do.
class _FromWorker implements ConvertHost {
  _FromWorker(this._to) {
    _answers.listen((m) {
      final (int id, Object? value, String? problem) =
          m as (int, Object?, String?);
      final c = _waiting.remove(id);
      problem == null
          ? c?.complete(value)
          : c?.completeError(ConverterProblem(problem));
    });
  }

  final SendPort _to;
  final _answers = ReceivePort();
  final _waiting = <int, Completer<Object?>>{};
  int _next = 0;
  var _said = DateTime(0);

  Future<Object?> _ask(String what, List<Object?> with_) {
    final id = _next++;
    final c = _waiting[id] = Completer<Object?>();
    _to.send((what, id, _answers.sendPort, with_));
    return c.future;
  }

  Pixels _pixels(Object? o) {
    final (int w, int h, TransferableTypedData d) =
        o! as (int, int, TransferableTypedData);
    return Pixels(w, h, d.materialize().asUint8List());
  }

  @override
  Future<Pixels> decode(Uint8List bytes, {int? maxSide}) async => _pixels(
    await _ask('decode', [
      TransferableTypedData.fromList([bytes]),
      maxSide,
    ]),
  );

  @override
  Future<int> openPdf(Uint8List bytes) async =>
      (await _ask('open', [
            TransferableTypedData.fromList([bytes]),
          ]))!
          as int;

  @override
  Future<Pixels> render(int pdf, int page, double scale) async =>
      _pixels(await _ask('render', [pdf, page, scale]));

  @override
  Future<(Pixels, double, double, double)> words(
    String text, {
    bool bold = false,
    bool italic = false,
    int color = 0,
  }) async {
    final (Object? p, double w, double up, double down) =
        (await _ask('words', [text, bold, italic, color]))!
            as (Object?, double, double, double);
    return (_pixels(p), w, up, down);
  }

  @override
  Future<Uint8List> font(String name) async =>
      ((await _ask('font', [name]))! as TransferableTypedData)
          .materialize()
          .asUint8List();

  @override
  Future<List<List<ReadLine>>> read(List<Uint8List> jpegs) async =>
      (await _ask('read', [
            for (final j in jpegs) TransferableTypedData.fromList([j]),
          ]))!
          as List<List<ReadLine>>;

  @override
  void progress(double done, String doing) {
    final now = DateTime.now();
    if (now.difference(_said).inMilliseconds < 60) return;
    _said = now;
    _to.send((done, doing));
  }

  void close() => _answers.close();
}

Future<void> _work((SendPort, ConvertJob) start) async {
  final (to, job) = start;
  final host = _FromWorker(to);
  Object? answer;
  try {
    answer = await job.run(host);
  } on ConverterProblem catch (e) {
    answer = e;
  } on OutOfMemoryError {
    answer = const ConverterProblem(
      'There isn’t enough free memory for this file. Close other apps, or '
      'do fewer at a time.',
    );
  } catch (e, s) {
    answer = ConverterProblem(
      'This file couldn’t be converted: it may be damaged.',
      detail: '${e.runtimeType}\n$s',
    );
  }
  host.close();
  Isolate.exit(to, answer);
}

ConvertRun startConvert(
  ConvertJob job,
  ConvertHost host, {
  void Function(double done, String doing)? onProgress,
}) {
  final done = Completer<List<ConvertedFile>>();
  final port = ReceivePort();
  Isolate? isolate;
  var stopped = false;

  void finish(void Function() how) {
    if (done.isCompleted) return;
    port.close();
    how();
  }

  Future<void> answer(String what, int id, SendPort to, List<Object?> w) async {
    Uint8List bytes(Object? o) =>
        (o! as TransferableTypedData).materialize().asUint8List();
    Object? sendable(Pixels p) =>
        (p.width, p.height, TransferableTypedData.fromList([p.rgba]));
    try {
      final value = switch (what) {
        'decode' => sendable(
          await host.decode(bytes(w[0]), maxSide: w[1] as int?),
        ),
        'open' => await host.openPdf(bytes(w[0])),
        'words' => await () async {
          final (p, wide, up, down) = await host.words(
            w[0]! as String,
            bold: w[1]! as bool,
            italic: w[2]! as bool,
            color: w[3]! as int,
          );
          return (sendable(p), wide, up, down);
        }(),
        'font' => TransferableTypedData.fromList([
          await host.font(w[0]! as String),
        ]),
        'read' => await host.read([for (final j in w) bytes(j)]),
        _ => sendable(
          await host.render(w[0]! as int, w[1]! as int, w[2]! as double),
        ),
      };
      if (!stopped) to.send((id, value, null));
    } on ConverterProblem catch (e) {
      to.send((id, null, e.message));
    } catch (_) {
      to.send((id, null, 'A picture or page in it couldn’t be read.'));
    }
  }

  port.listen((m) {
    switch (m) {
      case (final double d, final String s):
        if (!stopped) onProgress?.call(d, s);
      case (final String what, final int id, final SendPort to, final List w):
        unawaited(answer(what, id, to, w.cast<Object?>()));
      case final List<ConvertedFile> files:
        finish(() => done.complete(files));
      case final ConverterProblem p:
        finish(() => done.completeError(p));
      case final List<Object?> _ || null:
        // An error nothing caught, or it ended without an answer.
        finish(
          () => done.completeError(
            const ConverterProblem('This file couldn’t be converted.'),
          ),
        );
    }
  });
  Isolate.spawn(
    _work,
    (port.sendPort, job),
    onError: port.sendPort,
    onExit: port.sendPort,
    debugName: 'converter',
  ).then(
    (i) {
      isolate = i;
      if (stopped) i.kill(priority: Isolate.immediate);
    },
    onError: (Object _) => finish(
      () => done.completeError(
        const ConverterProblem('This file couldn’t be converted.'),
      ),
    ),
  );
  return ConvertRun(done.future, () {
    stopped = true;
    isolate?.kill(priority: Isolate.immediate);
    finish(() => done.completeError(const ConvertCancelled()));
  });
}
