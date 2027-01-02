import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// What the app opens outside itself: web pages, and an e-mail, call or
/// WhatsApp message to someone. An address comes from messages, news, tables
/// and Drive, so nothing else ever is: not a file on this computer, nor
/// another program's own kind of address. (tool/injection_check.mjs: nobody
/// calls launchUrl themselves.)
@visibleForTesting
bool mayOpenOutside(Uri uri) => switch (uri.scheme) {
  'https' || 'http' => uri.host.isNotEmpty,
  'mailto' || 'tel' || 'sms' || 'whatsapp' => true,
  _ => false,
};

/// Whether it opened. Throws when the device says it can't.
Future<bool> openOutside(
  Uri uri, {
  LaunchMode mode = LaunchMode.externalApplication,
}) async => mayOpenOutside(uri) && await launchUrl(uri, mode: mode);
