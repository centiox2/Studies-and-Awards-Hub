/// Shows one notification in the corner of the screen (Windows) or in the
/// phone's list (Android). [link]: what a tap opens (a sahub:// link).
/// [sound]: Android plays its channel's sound; Windows' are silent, the app
/// plays its own (alert_sound.dart).
typedef DesktopToaster = Future<void> Function(
  int id,
  String title,
  String body, {
  String? link,
  bool sound,
});
