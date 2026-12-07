import 'dart:io';

import 'package:flutter/services.dart';

/// Review screenshots (UI_REVIEW_CAPTURE=1 … --update-goldens): the app's
/// font and icons, so the pictures look like the app.
final reviewCapture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';

Future<void> loadReviewFonts() async {
  if (!reviewCapture) return;
  final inter = FontLoader('Inter');
  for (final weight in [400, 500, 600, 700]) {
    inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
  }
  await inter.load();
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
