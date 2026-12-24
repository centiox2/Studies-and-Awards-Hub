import 'update_installer.dart';

/// Browsers always have the latest version: nothing to install.
UpdateInstaller? windowsUpdateInstaller({
  required Future<String> Function() cacheFolder,
  required Future<bool> Function() installedCopy,
  required Future<void> Function() closeApp,
}) => null;
