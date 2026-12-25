import 'dart:convert';

import '../models/notify_settings.dart';
import '../state/app_state.dart';

/// A person's notification settings as last seen on this device: for quiet
/// hours and what may pop up while there's no internet (null: never seen).
NotifySettings? keptNotifySettings(UiPrefs prefs, int? user) {
  final kept = user == null ? null : prefs.get('notify.settings.$user');
  if (kept == null) return null;
  try {
    return NotifySettings.fromJson(
      (jsonDecode(kept) as Map).cast<String, Object?>(),
    );
  } catch (_) {
    return null;
  }
}

void keepNotifySettings(UiPrefs prefs, int user, NotifySettings settings) =>
    prefs.set('notify.settings.$user', jsonEncode(settings.toJson()));
