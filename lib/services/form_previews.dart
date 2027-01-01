import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart' show UiPrefs, uiPrefProvider;
import 'converter/app_convert_host.dart' show decodePicture;
import 'converter/converter_jobs.dart';
import 'converter/converter_state.dart';
import 'converter/jpeg.dart';
import 'converter/pictures.dart';
import 'office_forms.dart';

/// How large the picture of a form is: the top of its first page.
const _wide = 640;
const _high = 420;

/// Small pictures of the office's forms, to be told apart by.
///
/// A form is read once for its picture, which is then kept on the device
/// (in its own database, as everything else here), so looking at the forms
/// doesn't read them all again. One at a time, and only those in sight: a
/// form that's being drawn takes room for a moment.
class FormPreviews {
  FormPreviews(this._prefs, this._file, this._draw);

  final UiPrefs _prefs;
  final Future<Uint8List> Function(int id) _file;
  final Future<Uint8List?> Function(String name, Uint8List bytes) _draw;

  static const _key = 'forms.picture.';

  /// Those that can't be drawn, until the app is opened again.
  final _never = <String>{};
  final _waiting = <(OfficeForm, bool Function(), Completer<Uint8List?>)>[];
  bool _busy = false;

  /// Whether there may be one at all: of a page online there isn't, nor of
  /// a file the app can't open.
  static bool has(OfficeForm f) =>
      f.link == null &&
      const {
        'PDF', 'DOCX', 'DOCM', 'XLSX', 'XLSM', 'CSV', //
        'JPG', 'JPEG', 'PNG', 'HEIC', 'WEBP',
      }.contains(f.kind);

  /// The file it's of: another one takes its place with another picture.
  static String _mark(OfficeForm f) => '${f.size}.${f.fileName}';

  /// The one there is already.
  Uint8List? now(OfficeForm f) {
    final kept = _prefs.get('$_key${f.id}');
    if (kept == null) return null;
    try {
      final j = jsonDecode(kept) as Map;
      return j['of'] == _mark(f) ? base64Decode(j['jpg'] as String) : null;
    } catch (_) {
      return null;
    }
  }

  /// The picture of [f]; null when there's none to be had now, or nobody
  /// [wanted] it any more when its turn came.
  Future<Uint8List?> get(OfficeForm f, {required bool Function() wanted}) {
    if (!has(f) || _never.contains('${f.id}.${_mark(f)}')) {
      return Future.value();
    }
    if (now(f) case final kept?) return Future.value(kept);
    final to = Completer<Uint8List?>();
    _waiting.add((f, wanted, to));
    unawaited(_work());
    return to.future;
  }

  Future<void> _work() async {
    if (_busy) return;
    _busy = true;
    while (_waiting.isNotEmpty) {
      final (f, wanted, to) = _waiting.removeAt(0);
      Uint8List? made;
      if (wanted()) {
        // (The same one may have been asked for twice.)
        made = now(f) ?? await _make(f);
      }
      to.complete(made);
    }
    _busy = false;
  }

  Future<Uint8List?> _make(OfficeForm f) async {
    final Uint8List bytes;
    try {
      bytes = await _file(f.id);
    } catch (_) {
      // No internet: the next time it's looked at.
      return null;
    }
    Uint8List? made;
    try {
      made = await _draw(f.fileName!, bytes);
    } catch (_) {
      // Shown as the kind of file it is.
    }
    if (made == null) {
      _never.add('${f.id}.${_mark(f)}');
    } else {
      _prefs.set(
        '$_key${f.id}',
        jsonEncode({'of': _mark(f), 'jpg': base64Encode(made)}),
      );
    }
    return made;
  }

  /// Another file may have taken its place.
  void forget(int id) => _prefs.remove('$_key$id');
}

/// The top of the first page of a form, as a small JPEG. Null: it can't be
/// shown.
Future<Uint8List?> drawForm(
  ConverterTools tools,
  String name,
  Uint8List bytes,
) async {
  final kind = kindOfFile(bytes, name);
  Pixels page;
  if (kind.picture) {
    page = await decodePicture(bytes, maxSide: 1400);
  } else {
    var pdf = bytes;
    if (kind == FileKind.word || kind.table) {
      // A long one takes a while and much room, only to be looked at.
      if (bytes.length > 3 * 1024 * 1024) return null;
      final made = await tools
          .start(
            BuildPdfJob(
              [SourceFile(name, bytes, kind)],
              const [
                ('form', [PageChoice(0)]),
              ],
            ),
            (_, _) {},
          )
          .result;
      pdf = made.single.bytes;
    } else if (kind != FileKind.pdf) {
      return null;
    }
    final item = await tools.look(0, 'form.pdf', pdf);
    if (item.locked || item.pages.isEmpty) return null;
    page = await tools.drawPage(pdf, 0, _wide / item.pages.first.$1 * 72);
  }
  return kIsWeb ? _topOf(page) : compute(_topOf, page);
}

Uint8List _topOf(Pixels page) {
  page.onWhite();
  final share = page.width / _wide;
  final top = page.resized(
    _wide,
    _high,
    fromW: page.width.toDouble(),
    fromH: _high * share,
  );
  return encodeJpeg(top, quality: 72, gray: top.gray);
}

final formPreviewsProvider = Provider<FormPreviews>((ref) {
  final tools = ref.read(converterToolsProvider);
  return FormPreviews(
    ref.read(uiPrefProvider),
    (id) => ref.read(officeFormsServiceProvider).file(id),
    (name, bytes) => drawForm(tools, name, bytes),
  );
});
