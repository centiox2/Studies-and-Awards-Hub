import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'client_files_none.dart' if (dart.library.io) 'client_files_io.dart';
import 'converter/converter_files.dart' show shareConverted, sharesFiles;
import 'converter/converter_jobs.dart' show ConvertedFile;

/// Puts a file or a picture on its way to a client. Tests give their own.
class ClientFiles {
  const ClientFiles();

  /// Android hands it to WhatsApp (or another app) itself.
  bool get shares => sharesFiles;

  /// Windows: WhatsApp there takes nothing from another app, so it's copied,
  /// to be pasted in the chat.
  bool get copies => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  Future<bool> share(String name, Uint8List bytes) =>
      shareConverted([ConvertedFile(name, bytes)]);

  Future<bool> copyFile(String name, Uint8List bytes) =>
      copyFileOut(name, bytes);

  Future<bool> copyPicture(Uint8List png) => copyPictureOut(png);

  /// WhatsApp, where they choose who it's for.
  Future<bool> openWhatsApp() async {
    try {
      return await launchUrl(
        Uri.parse('https://wa.me/'),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }
}

@visibleForTesting
ClientFiles clientFilesNow = const ClientFiles();
ClientFiles get clientFiles => clientFilesNow;

/// Sends [bytes], called [name], to a client on WhatsApp. [picture]: it's a
/// PNG, pasted as a picture and not as a file.
Future<void> sendToClient(
  BuildContext context,
  String name,
  Uint8List bytes, {
  bool picture = false,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) =>
      messenger?.showSnackBar(SnackBar(content: Text(text)));
  final out = clientFiles;
  try {
    if (out.shares) {
      if (!await out.share(name, bytes)) say('Nothing here can take the file.');
      return;
    }
    if (!out.copies ||
        !(picture
            ? await out.copyPicture(bytes)
            : await out.copyFile(name, bytes))) {
      return say('It couldn’t be copied. Save it, then attach it in WhatsApp.');
    }
    final opened = await out.openWhatsApp();
    say(
      '${picture ? 'The picture' : name} is copied. '
      '${opened ? 'In WhatsApp, open' : 'Open'} the client’s chat and press '
      'Ctrl+V.',
    );
  } catch (_) {
    say('That didn’t work. Try again.');
  }
}
