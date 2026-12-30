// Both versions in the Android update check
// (.github/workflows/android-update-check.yml): installs the APK that's been
// put in its updates folder with the app's own code, the way the file
// check.txt says, and nothing else. Never shipped.
import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/services/update_installer_io.dart';
import 'package:client_tracker/services/update_package.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Downloads the app as it's released now, with Android's download service.
/// (It's only downloaded: it's signed with another key.)
Future<void> _fetch(String folder, void Function(String) say) async {
  try {
    final answer = await http.get(
      Uri.https(
        'api.github.com',
        '/repos/$updateRepo/releases/tags/android-latest',
      ),
    );
    final package = UpdatePackage.from(
      (jsonDecode(answer.body) as Map).cast<String, Object?>(),
      tag: 'android-latest',
      file: 'SAHub.apk',
    )!;
    // Never by the app itself.
    final installer = AndroidUpdateInstaller(
      folder: () async => folder,
      client: () => throw StateError('the app downloads it itself'),
    );
    var begun = false;
    say('fetching');
    await installer.download(
      package,
      onProgress: (_) {
        if (!begun) say('some of it is in');
        begun = true;
      },
    );
    say('fetched and checked');
  } catch (e) {
    say('failed: $e');
  }
}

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
  if (how == 'fetch') return _fetch(folder, say);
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
