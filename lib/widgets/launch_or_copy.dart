import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;

import '../services/open_outside.dart';

/// Opens [uri] in the app for it. No such app here (a computer without a
/// phone app): [text] is copied instead, and it says so ([what] in place
/// of a long text). True: it opened.
Future<bool> openOrCopy(
  BuildContext context,
  Uri uri,
  String text, {
  LaunchMode mode = LaunchMode.platformDefault,
  String? what,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  var opened = false;
  try {
    opened = await openOutside(uri, mode: mode);
  } catch (_) {
    opened = false;
  }
  if (opened) return true;
  await Clipboard.setData(ClipboardData(text: text));
  messenger?.showSnackBar(SnackBar(content: Text('Copied ${what ?? text}')));
  return false;
}
