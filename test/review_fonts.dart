import 'dart:io';

import 'package:flutter/services.dart';

/// Review screenshots (UI_REVIEW_CAPTURE=1 … --update-goldens): the app's
/// font and icons, so the pictures look like the app.
final reviewCapture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';

///
/// [always]: also in a test that measures the page as it really is.
Future<void> loadReviewFonts({bool always = false}) async {
  if (!reviewCapture && !always) return;
  final geist = FontLoader('Geist');
  for (final weight in [400, 500, 600, 700]) {
    geist.addFont(rootBundle.load('assets/fonts/Geist-$weight.ttf'));
  }
  await geist.load();
  await (FontLoader(
    'Inter',
  )..addFont(rootBundle.load('assets/fonts/Inter-400.ttf'))).load();
  final root =
      Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  await (FontLoader('MaterialIcons')..addFont(
        Future.value(
          ByteData.sublistView(
            File(
              '$root/bin/cache/artifacts/material_fonts/'
              'MaterialIcons-Regular.otf',
            ).readAsBytesSync(),
          ),
        ),
      ))
      .load();
}
