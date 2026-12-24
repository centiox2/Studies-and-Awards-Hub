import 'update_installer.dart';

/// Browsers always have the latest version: nothing to install.
UpdateInstaller? platformUpdateInstaller({
  required Future<String> Function() cacheFolder,
  required Future<String> Function() ownFolder,
  required Future<bool> Function() installedCopy,
  required Future<void> Function() closeApp,
}) => null;
