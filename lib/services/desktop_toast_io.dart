import 'dart:convert';
import 'dart:io' show File, Platform;

import 'package:flutter_local_notifications_windows/flutter_local_notifications_windows.dart';

import 'desktop_shell.dart';
import 'phone_alerts_io.dart';
import 'toaster.dart';

FlutterLocalNotificationsWindows? _windows;

/// Windows: notifications in the corner of the screen (and the Action
/// Centre). Null elsewhere, or when Windows refuses them. [onTap]: one was
/// clicked while the app runs, with its link.
Future<DesktopToaster?> openDesktopToaster({
  void Function(String? link)? onTap,
}) async {
  // Android: the phone's notifications.
  if (Platform.isAndroid) {
    try {
      return await phoneNotifications() == null ? null : showOnPhone;
    } catch (_) {
      return null;
    }
  }
  if (!Platform.isWindows) return null;
  final plugin = FlutterLocalNotificationsWindows();
  try {
    final ok = await plugin.initialize(
      settings: const WindowsInitializationSettings(
        appName: 'S&A Hub',
        appUserModelId: 'StudiesAndAwards.SAHub',
        // Fixed for this app: Windows knows the app's notifications by it.
        guid: 'c4248508-1458-4f7c-8db0-e35a1c931a3f',
      ),
      // Clicked: the window comes up, even from the tray.
      onDidReceiveNotificationResponse: (r) {
        DesktopShell.show();
        onTap?.call(r.payload);
      },
    );
    if (!ok) return null;
  } catch (_) {
    return null;
  }
  _windows = plugin;
  // The installed copy opens sahub:// links: clicking one works later too,
  // when the app was closed or restarted since.
  final linked = await DesktopShell.isInstalledCopy();
  final logo = _logo();
  return (id, title, body, {link, sound = true}) => linked && link != null
      ? plugin.showRawXml(
          id: id,
          xml: toastXml(title, body, link, logo: logo),
        )
      : plugin.show(
          id: id,
          title: title,
          body: body,
          payload: link,
          notificationDetails: WindowsNotificationDetails(
            audio: WindowsNotificationAudio.silent(),
          ),
        );
}

/// The company's logo as installed beside the app (null: not there).
Uri? _logo() {
  try {
    final file = File(
      '${File(Platform.resolvedExecutable).parent.path}\\data\\'
      'flutter_assets\\assets\\branding\\logo-square.png',
    );
    return file.existsSync() ? file.uri : null;
  } catch (_) {
    return null;
  }
}

/// A notification with the company's [logo], which opens [link] when it or
/// its button is clicked, without Windows' sound.
String toastXml(String title, String body, String link, {Uri? logo}) {
  String attribute(String s) =>
      const HtmlEscape(HtmlEscapeMode.attribute).convert(s);
  // Characters XML can't hold would make Windows refuse the lot.
  String text(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(
    s.replaceAll(RegExp('[\u0000-\u0008\u000b\u000c\u000e-\u001f]'), ''),
  );
  return '<toast launch="${attribute(link)}" activationType="protocol">'
      '<visual><binding template="ToastGeneric">'
      '${logo == null ? '' : '<image placement="appLogoOverride" src="${attribute('$logo')}"/>'}'
      '<text>${text(title)}</text>'
      '${body.isEmpty ? '' : '<text>${text(body)}</text>'}'
      '</binding></visual>'
      '<actions><action content="Open" activationType="protocol" '
      'arguments="${attribute(link)}"/></actions>'
      '<audio silent="true"/></toast>';
}

/// Takes them all out of the Action Centre (read, or signed out).
Future<void> clearDesktopToasts() async {
  try {
    await _windows?.cancelAll();
  } catch (_) {
    // They stay until dismissed.
  }
}
