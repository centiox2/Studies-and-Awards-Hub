import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens [uri] in the app for it. No such app here (a computer without a
/// phone app): [text] is copied instead, and it says so.
Future<void> openOrCopy(
  BuildContext context,
  Uri uri,
  String text, {
  LaunchMode mode = LaunchMode.platformDefault,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  var opened = false;
  try {
    opened = await launchUrl(uri, mode: mode);
  } catch (_) {
    opened = false;
  }
  if (opened) return;
  await Clipboard.setData(ClipboardData(text: text));
  messenger?.showSnackBar(SnackBar(content: Text('Copied $text')));
}
