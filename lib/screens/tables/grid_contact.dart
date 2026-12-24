import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;

import '../../services/grid_tables.dart';
import '../../widgets/launch_or_copy.dart';

/// Something a cell's contents can be used for: a number called, an email
/// written, a link opened.
typedef GridAction = ({
  String key,
  IconData icon,
  String label,
  void Function(BuildContext context) run,
});

final _link = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);
final _email = RegExp(r'^[^\s@,;<>]+@[^\s@,;<>]+\.[^\s@,;<>]+$');

/// The first phone number in [text], as WhatsApp takes it: digits with the
/// country first (Kenya's when none is given). Null: there isn't one.
String? gridWhatsApp(String text) {
  final found = RegExp(r'\+?\d[\d\s().-]{7,}\d').firstMatch(text)?.group(0);
  if (found == null) return null;
  final digits = found.replaceAll(RegExp(r'\D'), '');
  if (digits.length > 15) return null;
  if (found.startsWith('+')) return digits;
  if (digits.startsWith('00')) return digits.substring(2);
  if (RegExp(r'^0[17]\d{8}$').hasMatch(digits)) {
    return '254${digits.substring(1)}';
  }
  if (RegExp(r'^[17]\d{8}$').hasMatch(digits)) return '254$digits';
  // Another country's number, or one that starts with it already.
  return digits.length >= 11 && !digits.startsWith('0') ? digits : null;
}

/// What can be done with [v], held by a cell of [f].
List<GridAction> gridActions(GridField f, Object? v) {
  if (v is! String) return const [];
  final text = v.trim();
  if (f.type == GridType.phone) {
    final number = RegExp(r'\+?\d[\d\s().-]{4,}\d').firstMatch(text)?.group(0);
    if (number == null) return const [];
    final call = number.replaceAll(RegExp(r'[^\d+]'), '');
    final chat = gridWhatsApp(text);
    return [
      (
        key: 'call',
        icon: Icons.phone_outlined,
        label: 'Call',
        run: (context) =>
            openOrCopy(context, Uri(scheme: 'tel', path: call), number),
      ),
      if (chat != null)
        (
          key: 'whatsapp',
          icon: Icons.chat_outlined,
          label: 'WhatsApp',
          run: (context) => openOrCopy(
            context,
            Uri.https('wa.me', '/$chat'),
            number,
            mode: LaunchMode.externalApplication,
          ),
        ),
    ];
  }
  if (f.type != GridType.email &&
      f.type != GridType.text &&
      f.type != GridType.longText) {
    return const [];
  }
  if (_email.hasMatch(text)) {
    return [
      (
        key: 'email',
        icon: Icons.mail_outline,
        label: 'Write an email',
        run: (context) =>
            openOrCopy(context, Uri(scheme: 'mailto', path: text), text),
      ),
    ];
  }
  // Full stops and brackets after it belong to the sentence.
  final link = _link
      .firstMatch(text)
      ?.group(0)
      ?.replaceFirst(RegExp(r'[.,;:!?)\]]+$'), '');
  final uri = link == null ? null : Uri.tryParse(link);
  return [
    if (uri != null && uri.host.isNotEmpty)
      (
        key: 'link',
        icon: Icons.open_in_new,
        label: 'Open link',
        run: (context) => openOrCopy(
          context,
          uri,
          link!,
          mode: LaunchMode.externalApplication,
        ),
      ),
  ];
}
