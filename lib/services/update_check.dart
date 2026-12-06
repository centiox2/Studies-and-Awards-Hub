import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../state/app_state.dart';
import '../state/app_visibility.dart';
import 'app_info.dart';

/// A newer version is out: which, and where this device downloads it.
class AvailableUpdate {
  const AvailableUpdate(this.version, this.download);
  final String version;
  final Uri download;
}

/// Where each kind of device gets the app: the public release that CI
/// replaces on every release to main (its name carries the version, e.g.
/// "S&A Hub for Windows 3.0.0 (abc1234)").
const _repo = 'centiox2/Studies-and-Awards-Hub';
({String tag, String file})? get _channel {
  if (kIsWeb) return null;
  return switch (defaultTargetPlatform) {
    TargetPlatform.windows => (tag: 'installer-latest', file: 'SAHubSetup.exe'),
    TargetPlatform.android => (tag: 'android-latest', file: 'SAHub.apk'),
    _ => null,
  };
}

/// Reads the name of the release with [tag] (null when it can't be read).
/// Tests replace it.
final releaseNameReaderProvider = Provider<Future<String?> Function(String)>(
  (ref) => (tag) async {
    try {
      final r = await http
          .get(
            Uri.https('api.github.com', '/repos/$_repo/releases/tags/$tag'),
            headers: {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      final body = jsonDecode(r.body);
      return body is Map ? body['name'] as String? : null;
    } catch (_) {
      return null; // offline, or GitHub busy: asked again later
    }
  },
);

/// The version in a release name ("… 3.0.1 (…)"), or null.
String? versionIn(String? name) =>
    name == null ? null : RegExp(r'\b(\d+\.\d+\.\d+)\b').firstMatch(name)?[1];

/// Whether [a] is a later version than [b] ("3.0.1" > "2.9.7").
bool isNewer(String a, String b) {
  List<int> parts(String v) => [
    for (final p in v.split('.')) int.tryParse(p) ?? 0,
  ];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d > 0;
  }
  return false;
}

/// A newer version for this device, or null. Checked at start and every
/// six hours while the window can be seen (the real app only: tests and
/// browsers never ask). "Later" hides that version on this device.
final updateCheckProvider =
    NotifierProvider<UpdateCheckNotifier, AvailableUpdate?>(
      UpdateCheckNotifier.new,
    );

class UpdateCheckNotifier extends Notifier<AvailableUpdate?> {
  static const every = Duration(hours: 6);
  static const _laterKey = 'update.later';

  /// Set by main() for the real app.
  static bool enabled = false;

  Timer? _timer;

  @override
  AvailableUpdate? build() {
    ref.onDispose(() => _timer?.cancel());
    if (!enabled || _channel == null) return null;
    _timer = Timer.periodic(every, (_) {
      if (ref.read(appVisibleProvider)) check();
    });
    Future.microtask(check);
    return null;
  }

  Future<void> check() async {
    final channel = _channel;
    if (channel == null) return;
    final name = await ref.read(releaseNameReaderProvider)(channel.tag);
    if (!ref.mounted) return;
    final latest = versionIn(name);
    if (latest == null || !isNewer(latest, AppInfo.version)) {
      state = null;
      return;
    }
    if (ref.read(uiPrefProvider).get(_laterKey) == latest) return;
    state = AvailableUpdate(
      latest,
      Uri.https(
        'github.com',
        '/$_repo/releases/download/${channel.tag}/${channel.file}',
      ),
    );
  }

  /// Not now: this version isn't offered again on this device.
  void later() {
    final update = state;
    if (update == null) return;
    ref.read(uiPrefProvider).set(_laterKey, update.version);
    state = null;
  }
}
