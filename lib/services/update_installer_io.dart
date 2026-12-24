import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'update_installer.dart';
import 'update_package.dart';

/// Windows: the installer (Inno Setup), run without its windows.
UpdateInstaller? windowsUpdateInstaller({
  required Future<String> Function() cacheFolder,
  required Future<bool> Function() installedCopy,
  required Future<void> Function() closeApp,
}) => Platform.isWindows
    ? WindowsUpdateInstaller(
        cacheFolder: cacheFolder,
        installedCopy: installedCopy,
        close: closeApp,
      )
    : null;

class WindowsUpdateInstaller implements UpdateInstaller {
  WindowsUpdateInstaller({
    required this.cacheFolder,
    required this.installedCopy,
    required this.close,
    http.Client Function()? client,
    Future<void> Function(String file, List<String> arguments)? run,
    this.startWait = const Duration(seconds: 30),
  }) : _client = client ?? http.Client.new,
       _run = run ?? _detached;

  final Future<String> Function() cacheFolder;
  final Future<bool> Function() installedCopy;
  final Future<void> Function() close;
  final http.Client Function() _client;
  final Future<void> Function(String file, List<String> arguments) _run;

  /// How long the installer may take to say it's running.
  final Duration startWait;

  /// A download that stops arriving for this long is given up.
  static const _stalled = Duration(seconds: 60);

  static Future<void> _detached(String file, List<String> arguments) async {
    await Process.start(file, arguments, mode: ProcessStartMode.detached);
  }

  static String _join(String a, String b) => '$a${Platform.pathSeparator}$b';

  Future<Directory> _folder() async =>
      Directory(_join(await cacheFolder(), 'updates'));

  static File _file(Directory folder, UpdatePackage p) =>
      File(_join(folder.path, 'SAHubSetup-${p.version}.exe'));

  /// The last install's log, kept beside the downloads for a closer look.
  static const _log = 'install.log';

  @override
  Future<bool> supported() => installedCopy();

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

  @override
  Future<void> start(UpdatePackage package) async {
    final folder = await _folder();
    final file = _file(folder, package);
    if (!await _genuine(file, package)) {
      await _delete(file);
      throw const UpdateNotGenuine('changed since it was downloaded');
    }
    final started = File(_join(folder.path, 'started'));
    await _delete(started);
    await _run(
      file.path,
      installerArguments(started: started.path, log: _join(folder.path, _log)),
    );
    final waited = Stopwatch()..start();
    while (!await started.exists()) {
      if (waited.elapsed > startWait) throw const UpdateNotStarted();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await _delete(started);
  }

  @override
  Future<void> closeApp() => close();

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

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
