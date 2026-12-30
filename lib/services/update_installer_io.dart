import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'update_installer.dart';
import 'update_package.dart';

/// Windows: the installer (Inno Setup), run without its windows, kept in
/// [cacheFolder]. Android: the APK, kept in [ownFolder] (its cache may be
/// emptied by the phone).
UpdateInstaller? platformUpdateInstaller({
  required Future<String> Function() cacheFolder,
  required Future<String> Function() ownFolder,
  required Future<bool> Function() installedCopy,
  required Future<void> Function() closeApp,
}) => Platform.isWindows
    ? WindowsUpdateInstaller(
        cacheFolder: cacheFolder,
        installedCopy: installedCopy,
        close: closeApp,
      )
    : Platform.isAndroid
    ? AndroidUpdateInstaller(folder: ownFolder)
    : null;

/// Downloads a version to a folder and checks it. What's done with it then
/// is each system's own.
abstract class _FileInstaller implements UpdateInstaller {
  _FileInstaller(this._parent, http.Client Function()? client)
    : _client = client ?? http.Client.new;

  final Future<String> Function() _parent;
  final http.Client Function() _client;

  /// What [p]'s file is called here.
  String _name(UpdatePackage p);

  /// A download that stops arriving for this long is given up.
  static const _stalled = Duration(seconds: 60);

  static String _join(String a, String b) => '$a${Platform.pathSeparator}$b';

  Future<Directory> _folder() async =>
      Directory(_join(await _parent(), 'updates'));

  File _file(Directory folder, UpdatePackage p) =>
      File(_join(folder.path, _name(p)));

  /// The last install's log, kept beside the downloads for a closer look.
  static const _log = 'install.log';

  /// Whether [file] is exactly [p] (read on another thread: it's 20 MB).
  static Future<bool> _genuine(File file, UpdatePackage p) async {
    if (!await file.exists() || await file.length() != p.size) return false;
    final path = file.path;
    final sha = await Isolate.run(
      () async => '${await sha256.bind(File(path).openRead()).first}',
    );
    return sha == p.sha256;
  }

  @override
  Future<void> download(
    UpdatePackage package, {
    void Function(double done)? onProgress,
  }) async {
    final folder = await _folder();
    final file = _file(folder, package);
    if (await _genuine(file, package)) return;
    await cleanUp();
    await folder.create(recursive: true);
    // Under another name until it's been checked, so a download cut short
    // is never taken for an installer.
    final part = File('${file.path}.part');
    final client = _client();
    try {
      final answer = await _get(client, package.url);
      final length = answer.contentLength;
      if (length != null && length != package.size) {
        throw UpdateNotGenuine('$length bytes offered');
      }
      final digest = _DigestSink();
      final hash = sha256.startChunkedConversion(digest);
      final out = await part.open(mode: FileMode.write);
      var got = 0;
      try {
        await for (final chunk in answer.stream.timeout(_stalled)) {
          got += chunk.length;
          if (got > package.size) throw const UpdateNotGenuine('too long');
          hash.add(chunk);
          await out.writeFrom(chunk);
          onProgress?.call(got / package.size);
        }
        await out.flush();
      } finally {
        await out.close();
      }
      hash.close();
      if (got != package.size) throw UpdateNotGenuine('$got bytes arrived');
      if ('${digest.value}' != package.sha256) {
        throw const UpdateNotGenuine('its SHA-256 is different');
      }
      await part.rename(file.path);
    } catch (_) {
      await _delete(part);
      rethrow;
    } finally {
      client.close();
    }
  }

  /// Follows GitHub to its file servers, checking each address on the way.
  static Future<http.StreamedResponse> _get(http.Client client, Uri uri) async {
    var at = uri;
    for (var hop = 0; hop < 5; hop++) {
      if (!isUpdateAddress(at)) throw UpdateNotGenuine('sent to ${at.host}');
      final request = http.Request('GET', at)..followRedirects = false;
      final answer = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (answer.statusCode == 200) return answer;
      final next = answer.headers['location'];
      if (answer.statusCode ~/ 100 != 3 || next == null) {
        throw HttpException('Answered ${answer.statusCode}');
      }
      at = at.resolve(next);
    }
    throw const HttpException('Sent on too many times');
  }

  /// The file, checked once more just before it's used.
  Future<File> _checked(UpdatePackage package) async {
    final file = _file(await _folder(), package);
    if (!await _genuine(file, package)) {
      await _delete(file);
      throw const UpdateNotGenuine('changed since it was downloaded');
    }
    return file;
  }

  @override
  Future<void> cleanUp() async {
    final folder = await _folder();
    if (!await folder.exists()) return;
    await for (final f in folder.list(followLinks: false)) {
      if (f is File && !f.path.endsWith('${Platform.pathSeparator}$_log')) {
        await _delete(f);
      }
    }
  }

  static Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // In use (the installer just finishing, say): next time.
    }
  }
}

/// Windows: the installer, run without its windows. The app closes for it
/// and is opened again.
class WindowsUpdateInstaller extends _FileInstaller {
  WindowsUpdateInstaller({
    required Future<String> Function() cacheFolder,
    required this.installedCopy,
    required this.close,
    http.Client Function()? client,
    Future<void> Function(String file, List<String> arguments)? run,
    this.startWait = const Duration(seconds: 30),
  }) : _run = run ?? _detached,
       super(cacheFolder, client);

  final Future<bool> Function() installedCopy;
  final Future<void> Function() close;
  final Future<void> Function(String file, List<String> arguments) _run;

  /// How long the installer may take to say it's running.
  final Duration startWait;

  static Future<void> _detached(String file, List<String> arguments) async {
    await Process.start(file, arguments, mode: ProcessStartMode.detached);
  }

  @override
  String _name(UpdatePackage p) => 'SAHubSetup-${p.version}.exe';

  @override
  Future<bool> supported() => installedCopy();

  @override
  bool get restarts => true;

  @override
  Future<bool> quiet() async => false;

  @override
  Future<bool> costly() async => false;

  @override
  Future<void> whenAway(UpdatePackage package) async {}

  @override
  Future<void> start(UpdatePackage package) async {
    final file = await _checked(package);
    final folder = file.parent.path;
    final started = File(_FileInstaller._join(folder, 'started'));
    await _FileInstaller._delete(started);
    await _run(
      file.path,
      installerArguments(
        started: started.path,
        log: _FileInstaller._join(folder, _FileInstaller._log),
      ),
    );
    final waited = Stopwatch()..start();
    while (!await started.exists()) {
      if (waited.elapsed > startWait) throw const UpdateNotStarted();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await _FileInstaller._delete(started);
  }

  @override
  Future<void> closeApp() => close();
}

/// Android: the APK, handed to the phone, which checks that it's signed with
/// the same key as this one and closes the app to replace it
/// (UpdateInstall.kt). From Android 12 without a question; before that, or
/// until S&A Hub may install apps, the phone's installer asks the person.
class AndroidUpdateInstaller extends _FileInstaller {
  AndroidUpdateInstaller({
    required Future<String> Function() folder,
    http.Client Function()? client,
    this.closeWait = const Duration(minutes: 2),
    this.look = const Duration(milliseconds: 700),
  }) : super(folder, client);

  /// How often the phone is asked how far its download is.
  final Duration look;

  /// Asked this often without anything new arriving, it's left for later
  /// (about three minutes). Counted, not timed: a phone stops the app while
  /// another one is used, and that's no reason to give up.
  static const _patience = 260;

  /// How long Android may take to close the app, or to answer.
  final Duration closeWait;

  static const channel = MethodChannel('sahub/update');

  @override
  String _name(UpdatePackage p) => 'SAHub-${p.version}.apk';

  static Future<bool> _ask(String what, {required bool otherwise}) async {
    try {
      return await channel.invokeMethod<bool>(what) ?? otherwise;
    } on PlatformException {
      return otherwise;
    } on MissingPluginException {
      return otherwise;
    }
  }

  @override
  Future<bool> supported() => _ask('supported', otherwise: false);

  /// Android's own download service fetches it: that goes on while another
  /// app is used, or this one is closed, and over a connection that comes
  /// and goes. A download of the app's own is cut off then. Where the phone
  /// has the service switched off, the app does it itself.
  @override
  Future<void> download(
    UpdatePackage package, {
    void Function(double done)? onProgress,
  }) async {
    final folder = await _folder();
    final file = _file(folder, package);
    if (await _FileInstaller._genuine(file, package)) return;
    final part = File('${file.path}.part');
    if (!await _fetched(package, part, onProgress)) {
      return super.download(package, onProgress: onProgress);
    }
    if (!await _FileInstaller._genuine(part, package)) {
      await _FileInstaller._delete(part);
      throw const UpdateNotGenuine('its SHA-256 is different');
    }
    await part.rename(file.path);
  }

  /// The phone's download of [package], put in [part]. False when the phone
  /// doesn't do it.
  Future<bool> _fetched(
    UpdatePackage package,
    File part,
    void Function(double done)? onProgress,
  ) async {
    try {
      // One begun before this (the app was closed meanwhile) carries on.
      final going = await channel.invokeMethod<Object?>('fetch', {
        'url': '${package.url}',
        'sha256': package.sha256,
      });
      if (going != true) return false;
      var got = 0, still = 0;
      while (true) {
        final how = await channel.invokeMethod<Object?>('fetched');
        if (how is! List || how.length != 2) return false;
        final [state, bytes] = how;
        if (state == 'done') break;
        if (state != 'going' || bytes is! int) return false;
        if (bytes > package.size) {
          await channel.invokeMethod<void>('dropFetched');
          throw const UpdateNotGenuine('too long');
        }
        if (bytes > got) {
          got = bytes;
          still = 0;
          onProgress?.call(got / package.size);
        } else if (++still > _patience) {
          throw TimeoutException('The phone’s download stands still');
        }
        await Future<void>.delayed(look);
      }
      await super.cleanUp();
      await part.parent.create(recursive: true);
      await channel.invokeMethod<void>('takeFetched', part.path);
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// What the phone downloaded goes too.
  @override
  Future<void> cleanUp() async {
    await super.cleanUp();
    try {
      await channel.invokeMethod<void>('dropFetched');
    } on PlatformException {
      // Nothing of it is there, or the next one takes its place.
    } on MissingPluginException {
      // The same.
    }
  }

  @override
  bool get restarts => false;

  @override
  Future<bool> quiet() => _ask('quiet', otherwise: false);

  @override
  Future<bool> costly() => _ask('costly', otherwise: true);

  @override
  Future<void> whenAway(UpdatePackage package) async {
    final file = await _checked(package);
    await channel.invokeMethod<void>('whenAway', file.path);
  }

  @override
  Future<void> start(UpdatePackage package) async {
    final file = await _checked(package);
    try {
      await channel.invokeMethod<void>('install', file.path).timeout(closeWait);
    } on PlatformException {
      throw const UpdateNotStarted();
    } on TimeoutException {
      throw const UpdateNotStarted();
    }
  }

  /// The phone does.
  @override
  Future<void> closeApp() async {}
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
