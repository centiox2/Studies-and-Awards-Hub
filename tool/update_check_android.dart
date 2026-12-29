// Both versions in the Android update check
// (.github/workflows/android-update-check.yml): installs the APK that's been
// put in its updates folder with the app's own code, the way the file
// check.txt says, and nothing else. Never shipped.
import 'dart:io';

import 'package:client_tracker/services/update_installer_io.dart';
import 'package:client_tracker/services/update_package.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: Scaffold()));
  final folder = (await getApplicationSupportDirectory()).path;
  final report = File('$folder/report.txt');
  void say(String line) =>
      report.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
  final check = File('$folder/check.txt');
  if (!check.existsSync()) return say('opened with nothing to do');
  final how = check.readAsStringSync().trim();
  // Once: the new version opens with the same files.
  check.deleteSync();
  try {
    final bytes = await File('$folder/updates/SAHub-9.9.9.apk').readAsBytes();
    final package = UpdatePackage(
      version: '9.9.9',
      url: releaseDownload('android-latest', 'SAHub.apk'),
      size: bytes.length,
      sha256: '${sha256.convert(bytes)}',
    );
    final installer = AndroidUpdateInstaller(folder: () async => folder);
    say('quiet: ${await installer.quiet()}');
    switch (how) {
      case 'now':
        await installer.start(package);
        say('asked: quiet is now ${await installer.quiet()}');
      case 'away':
        // Each time it goes out of sight, as the app does.
        AppLifecycleListener(
          onHide: () async {
            await installer.whenAway(package);
            say('left to the phone');
          },
        );
        // Refused while it can be seen.
        await installer.whenAway(package);
        say('waiting');
    }
  } catch (e) {
    say('failed: $e');
  }
}
