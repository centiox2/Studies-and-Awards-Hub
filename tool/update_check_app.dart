// The "old version" in the Windows update check
// (.github/workflows/windows-update-check.yml): the app's real window, which
// installs the file named in SAHUB_CHECK_SETUP the way Restart does, with
// the app's own code, and nothing else. Never shipped.
import 'dart:io';

import 'package:client_tracker/services/desktop_shell.dart';
import 'package:client_tracker/services/update_installer_io.dart';
import 'package:client_tracker/services/update_package.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: Scaffold()));
  final setup = Platform.environment['SAHUB_CHECK_SETUP'];
  final cache = Platform.environment['SAHUB_CHECK_CACHE'];
  if (setup == null || cache == null) return;
  final report = File('$cache${Platform.pathSeparator}report.txt');
  void say(String line) =>
      report.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
  try {
    DesktopShell.enabled = true;
    // Closing goes to the tray, as it does for everyone by default.
    await DesktopShell.channel.invokeMethod<void>('configure', {
      'keepInTray': true,
    });
    final installer = WindowsUpdateInstaller(
      cacheFolder: () async => cache,
      installedCopy: DesktopShell.isInstalledCopy,
      close: DesktopShell.quit,
    );
    say('installed copy: ${await installer.supported()}');
    final bytes = await File(setup).readAsBytes();
    final package = UpdatePackage(
      version: '1.0.1',
      url: releaseDownload('installer-latest', 'SAHubSetup.exe'),
      size: bytes.length,
      sha256: '${sha256.convert(bytes)}',
    );
    // Where a finished download is.
    final file = File(
      [cache, 'updates', 'SAHubSetup-1.0.1.exe'].join(Platform.pathSeparator),
    );
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    await installer.start(package);
    say('installer running');
    if (Platform.environment['SAHUB_CHECK_STAY'] == '1') return;
    await installer.closeApp();
  } catch (e) {
    say('failed: $e');
  }
}
