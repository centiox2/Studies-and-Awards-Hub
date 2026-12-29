// The Android scan check (.github/workflows/android-scan-check.yml): asks
// Google's parts of the app (reading text, notifications, the scanner) for
// something, in a build shrunk as the published one is, and says in the log
// how each went. Never shipped.
import 'dart:ui' as ui;

import 'package:client_tracker/services/converter/converter_problem.dart';
import 'package:client_tracker/services/converter/page_scanner_io.dart';
import 'package:client_tracker/services/photo_text_io.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void _say(String line) => debugPrint('SCANCHECK $line');

/// A picture of a sheet of paper with a word on it.
Future<Uint8List> _paper() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(const Color(0xFFFFFFFF), BlendMode.src);
  final text = TextPainter(
    text: const TextSpan(
      text: 'EASTVALE',
      style: TextStyle(color: Color(0xFF000000), fontSize: 90),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  text.paint(canvas, const Offset(80, 120));
  final image = await recorder.endRecording().toImage(800, 400);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: Scaffold()));
  await WidgetsBinding.instance.endOfFrame;

  try {
    final path = await savePastedPhoto(await _paper());
    final read = await readPhotoTexts([path!]);
    _say('text: ${read.first.text?.trim()} ${read.first.error ?? ''}');
  } catch (e) {
    _say('text: failed $e');
  }

  // Made-up details: Firebase has to start and then be refused.
  try {
    final token = await const MethodChannel('sahub/push')
        .invokeMethod<String>('token', {
          'apiKey': 'AIzaSyA-made-up-key-for-a-check-0000000',
          'appId': '1:123456789012:android:0123456789abcdef',
          'projectId': 'made-up-check',
          'senderId': '123456789012',
        });
    _say('push: token ${token != null}');
  } on PlatformException catch (e) {
    _say('push: ${e.code} ${e.message}');
  }

  // Its parts may still be on their way to a phone that is this new.
  for (var i = 0; i < 4; i++) {
    _say('scan: asked');
    try {
      final pages = await scanPages();
      _say('scan: ${pages.length} pages');
      return;
    } on ConverterProblem catch (e) {
      _say('scan: failed ${e.detail}');
    }
    await Future<void>.delayed(const Duration(seconds: 30));
  }
  _say('scan: gave up');
}
