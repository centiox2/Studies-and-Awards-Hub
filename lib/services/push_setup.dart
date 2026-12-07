import 'package:flutter/services.dart';

import 'phone_alerts.dart';

/// Firebase's details for this build (given when it's built, like
/// Supabase's: --dart-define=FIREBASE_API_KEY=… and so on). Not secret:
/// every Android app carries them. Without them there are no instant
/// notifications, and phones keep their 15-minute check.
class FirebaseConfig {
  static const apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const appId = String.fromEnvironment('FIREBASE_APP_ID');
  static const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const senderId = String.fromEnvironment('FIREBASE_SENDER_ID');

  static bool get configured =>
      apiKey != '' && appId != '' && projectId != '' && senderId != '';
}

/// Android: this phone's Firebase token (android/…/PushSetup.kt), or null.
class PushSetup {
  static const channel = MethodChannel('sahub/push');

  /// Tests set this to stand in for a build with Firebase's details.
  static bool? configuredForTests;

  static bool get configured => configuredForTests ?? FirebaseConfig.configured;

  static Future<String?> token() async {
    if (!PhoneAlerts.enabled || !configured) return null;
    try {
      return await channel.invokeMethod<String>('token', {
        'apiKey': FirebaseConfig.apiKey,
        'appId': FirebaseConfig.appId,
        'projectId': FirebaseConfig.projectId,
        'senderId': FirebaseConfig.senderId,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
