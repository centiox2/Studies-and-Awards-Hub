import 'dart:io' show Platform;

import 'package:flutter_local_notifications_windows/flutter_local_notifications_windows.dart';

import 'desktop_shell.dart';
import 'phone_alerts_io.dart';

/// Windows: notifications in the corner of the screen (and the Action
/// Centre). Null elsewhere, or when Windows refuses them.
Future<Future<void> Function(int id, String title, String body)?>
openDesktopToaster() async {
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
      onDidReceiveNotificationResponse: (_) => DesktopShell.show(),
    );
    if (!ok) return null;
  } catch (_) {
    return null;
  }
  return (id, title, body) => plugin.show(id: id, title: title, body: body);
}
