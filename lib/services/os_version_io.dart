import 'dart:io' show Platform;

/// The system's name and version, e.g. "Windows 11 Pro 10.0 (Build 26300)",
/// shortened.
String osVersion() {
  try {
    final v = Platform.operatingSystemVersion.replaceAll('"', '').trim();
    return v.length > 80 ? v.substring(0, 80) : v;
  } catch (_) {
    return '';
  }
}
