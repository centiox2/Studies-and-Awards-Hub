import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/services/app_info.dart';
import 'package:client_tracker/services/update_check.dart';
import 'package:client_tracker/services/update_installer.dart';
import 'package:client_tracker/services/update_installer_io.dart';
import 'package:client_tracker/services/update_package.dart';
import 'package:client_tracker/services/uploads.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/unfinished.dart';
import 'package:client_tracker/widgets/attention_line.dart';
import 'package:client_tracker/widgets/typed_text.dart';
import 'package:client_tracker/widgets/update_prompt.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'review_fonts.dart';
import 'test_helpers.dart';

/// Updating: what a release offers, downloading and checking it, installing
/// it with one click, and what's said meanwhile. The installer's side runs
/// for real in .github/workflows/windows-update-check.yml.

final _sha = 'a' * 64;

Map<String, Object?> _release(
  String version, {
  String file = 'SAHubSetup.exe',
  Object? size = 1000,
  String? digest,
}) => {
  'name': 'S&A Hub for Windows $version (abc1234)',
  'assets': [
    {
      'name': file,
      'state': 'uploaded',
      'size': size,
      'digest': digest ?? 'sha256:$_sha',
      'browser_download_url': 'https://elsewhere.example/SAHubSetup.exe',
    },
  ],
};

class _FakeInstaller implements UpdateInstaller {
  bool installed = true;
  Object? downloadError;
  Object? startError;
  Completer<void>? hold;
  bool mobileData = false;
  @override
  bool restarts = true;
  final did = <String>[];

  @override
  Future<bool> supported() async => installed;

  /// Android 12 and later: nobody is asked.
  bool silent = false;

  /// The phone asked after all.
  bool askedAnyway = false;

  @override
  Future<bool> quiet() async => silent;

  @override
  Future<bool> costly() async => mobileData;

  @override
  Future<void> whenAway(UpdatePackage package) async =>
      did.add('away ${package.version}');

  @override
  Future<void> download(
    UpdatePackage package, {
    void Function(double done)? onProgress,
  }) async {
    did.add('download ${package.version}');
    onProgress?.call(.5);
    if (downloadError != null) throw downloadError!;
  }

  @override
  Future<void> start(UpdatePackage package) async {
    did.add('start ${package.version}');
    await hold?.future;
    if (startError != null) throw startError!;
    if (silent && !askedAnyway) await Completer<void>().future;
    if (askedAnyway) silent = false;
  }

  @override
  Future<void> closeApp() async {
    did.add('close');
    // The real one ends here.
    await Completer<void>().future;
  }

  @override
  Future<void> cleanUp() async => did.add('clean up');
}

class _Fixed extends UpdateCheckNotifier {
  _Fixed(this.fixed);
  final UpdateState fixed;
  @override
  UpdateState build() => fixed;
}

void main() {
  setUpAll(loadReviewFonts);

  group('what a release offers', () {
    UpdatePackage? read(Map<String, Object?> r) =>
        UpdatePackage.from(r, tag: 'installer-latest', file: 'SAHubSetup.exe');

    test('its version, size and SHA-256, from this project only', () {
      final p = read(_release('3.32.0'))!;
      expect(p.version, '3.32.0');
      expect(p.size, 1000);
      expect(p.sha256, _sha);
      expect(
        '${p.url}',
        'https://github.com/centiox2/Studies-and-Awards-Hub/releases/'
            'download/installer-latest/SAHubSetup.exe',
        reason: 'never the address in the answer',
      );
    });

    test('nothing to install without all of them', () {
      expect(read(_release('3.32.0', digest: '')), isNull);
      expect(read(_release('3.32.0', digest: 'sha1:abc')), isNull);
      expect(read(_release('3.32.0', digest: 'sha256:12')), isNull);
      expect(read(_release('3.32.0', size: 0)), isNull);
      expect(read(_release('3.32.0', size: null)), isNull);
      expect(read(_release('3.32.0', size: 1 << 40)), isNull);
      expect(read(_release('3.32.0', file: 'Other.exe')), isNull);
      expect(read({'name': 'S&A Hub for Windows 3.32.0'}), isNull);
      expect(read({..._release('3.32.0'), 'name': 'S&A Hub'}), isNull);
    });

    test('downloads come from GitHub over https', () {
      bool ok(String s) => isUpdateAddress(Uri.parse(s));
      expect(ok('https://github.com/a/b'), isTrue);
      expect(ok('https://release-assets.githubusercontent.com/x?y=1'), isTrue);
      expect(ok('http://github.com/a/b'), isFalse);
      expect(ok('https://github.com.example.com/a'), isFalse);
      expect(ok('https://evilgithubusercontent.com/a'), isFalse);
      expect(ok('https://github.com@example.com/a'), isFalse);
      expect(ok('https://github.com:8443/a'), isFalse);
    });

    test(
      'the installer runs without windows, questions or an administrator',
      () {
        final a = installerArguments(started: r'C:\a b\started', log: r'C:\l');
        expect(
          a,
          containsAll(['/VERYSILENT', '/SUPPRESSMSGBOXES', '/CURRENTUSER']),
        );
        expect(a.last, r'/SAHUBUPDATE=C:\a b\started');
      },
    );
  });

  group('downloading', () {
    late Directory cache;
    final bytes = Uint8List.fromList(List.generate(5000, (i) => i % 251));
    final package = UpdatePackage(
      version: '3.32.0',
      url: releaseDownload('installer-latest', 'SAHubSetup.exe'),
      size: bytes.length,
      sha256: '${sha256.convert(bytes)}',
    );
    final storage = Uri.https('release-assets.githubusercontent.com', '/x');

    setUp(() => cache = Directory.systemTemp.createTempSync('sahub update'));
    tearDown(() => cache.deleteSync(recursive: true));

    WindowsUpdateInstaller installer(
      Future<http.StreamedResponse> Function(http.BaseRequest) answer, {
      Future<void> Function(String, List<String>)? run,
    }) => WindowsUpdateInstaller(
      cacheFolder: () async => cache.path,
      installedCopy: () async => true,
      close: () async {},
      client: () => MockClient.streaming((r, _) => answer(r)),
      run: run ?? (_, _) async {},
      startWait: const Duration(milliseconds: 300),
    );

    /// GitHub sends on to its file server, which sends [body] in pieces.
    Future<http.StreamedResponse> Function(http.BaseRequest) github(
      List<int> body, {
      Uri? to,
      List<Uri>? asked,
    }) => (r) async {
      asked?.add(r.url);
      if (r.url.host == 'github.com') {
        return http.StreamedResponse(
          const Stream.empty(),
          302,
          headers: {'location': '${to ?? storage}'},
        );
      }
      return http.StreamedResponse(
        Stream.fromIterable([
          body.take(2000).toList(),
          body.skip(2000).toList(),
        ]),
        200,
      );
    };

    List<String> files() => [
      for (final f in Directory('${cache.path}/updates').listSync())
        f.uri.pathSegments.last,
    ]..sort();

    test(
      'kept once its size and SHA-256 are right; not fetched twice',
      () async {
        Directory('${cache.path}/updates').createSync();
        File('${cache.path}/updates/SAHubSetup-3.31.0.exe')
            .writeAsStringSync('x');
        File('${cache.path}/updates/SAHubSetup-3.32.0.exe.part')
            .writeAsStringSync('cut short');
        final asked = <Uri>[];
        final done = <double>[];
        final i = installer(github(bytes, asked: asked));
        await i.download(package, onProgress: done.add);
        expect(files(), ['SAHubSetup-3.32.0.exe'], reason: 'older ones go');
        expect(asked, [package.url, storage]);
        expect(done.last, 1);
        await i.download(package);
        expect(asked, hasLength(2), reason: 'already here');
      },
    );

    test('anything else is deleted unopened', () async {
      Future<void> refused(
        Future<http.StreamedResponse> Function(http.BaseRequest) answer,
      ) async {
        await expectLater(
          installer(answer).download(package),
          throwsA(isA<UpdateNotGenuine>()),
        );
        expect(files(), isEmpty);
      }

      await refused(github([...bytes]..[4999] ^= 1)); // changed
      await refused(github(bytes.sublist(0, 4000))); // cut short
      await refused(github([...bytes, 0])); // more than published
      await refused(github(bytes, to: Uri.http('github.com', '/x')));
      await refused(github(bytes, to: Uri.https('example.com', '/x')));
    });

    test('offline or refused: nothing is kept', () async {
      await expectLater(
        installer((_) async => throw const SocketException('offline'))
            .download(package),
        throwsA(isA<SocketException>()),
      );
      await expectLater(
        installer((_) async => http.StreamedResponse(const Stream.empty(), 404))
            .download(package),
        throwsA(isA<HttpException>()),
      );
      expect(files(), isEmpty);
    });

    test('starts only the genuine file, and waits until it runs', () async {
      final ran = <String>[];
      final i = installer(
        github(bytes),
        run: (file, arguments) async {
          ran.add(file);
          final started = arguments.last.split('=').last;
          Timer(
            const Duration(milliseconds: 50),
            () => File(started).writeAsStringSync('started'),
          );
        },
      );
      await i.download(package);
      await i.start(package);
      expect(ran.single, endsWith('SAHubSetup-3.32.0.exe'));
      expect(files(), ['SAHubSetup-3.32.0.exe']);

      // Swapped after the download: the same size, other contents.
      File(ran.single).writeAsBytesSync(Uint8List(bytes.length));
      await expectLater(i.start(package), throwsA(isA<UpdateNotGenuine>()));
      expect(ran, hasLength(1));
      expect(files(), isEmpty);
    });

    test('an installer that doesn’t get going leaves the app open', () async {
      final i = installer(github(bytes));
      await i.download(package);
      await expectLater(i.start(package), throwsA(isA<UpdateNotStarted>()));
    });
  });

  group('by itself', () {
    late AppDatabase db;
    late _FakeInstaller installer;
    Map<String, Object?>? answer;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      db = openWorkspaceTestDatabase();
      installer = _FakeInstaller();
      answer = _release('99.0.0');
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      db.close();
    });

    ProviderContainer open() {
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          releaseReaderProvider.overrideWithValue((_) async => answer),
          updateInstallerProvider.overrideWithValue(installer),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test(
      'downloaded quietly, then ready; nothing is installed unasked',
      () async {
        final c = open();
        final phases = <UpdatePhase>[];
        c.listen(updateCheckProvider, (_, s) => phases.add(s.phase));
        await c.read(updateCheckProvider.notifier).check();
        final s = c.read(updateCheckProvider);
        expect(s.phase, UpdatePhase.ready);
        expect(s.version, '99.0.0');
        expect(phases, contains(UpdatePhase.downloading));
        expect(installer.did, ['download 99.0.0']);
        await c.read(updateCheckProvider.notifier).check();
        expect(installer.did, hasLength(1), reason: 'the same one');
      },
    );

    test('finding the new version doesn\'t hang on GitHub\'s API', () async {
      final asked = <String>[];
      MockClient client(Map<String, http.Response? Function()> answers) =>
          MockClient((r) async {
            asked.add(r.url.host);
            return answers[r.url.host]?.call() ??
                (throw http.ClientException('no connection'));
          });
      final facts = jsonEncode(_release('99.0.0'));
      http.Response busy() => http.Response('{"message":"rate limit"}', 403);

      // The build's own file is enough.
      final got = await readRelease(
        client({
          'github.com': () => http.Response(facts, 200),
          'api.github.com': busy,
        }),
        'installer-latest',
      );
      expect(got!['name'], contains('99.0.0'));
      expect(asked, ['github.com']);
      // A release from before it had one: GitHub's API.
      expect(
        (await readRelease(
          client({
            'github.com': () => http.Response('Not Found', 404),
            'api.github.com': () => http.Response(facts, 200),
          }),
          'installer-latest',
        ))!['name'],
        contains('99.0.0'),
      );
      // Answered, but not with that: not the connection's fault.
      expect(
        await readRelease(
          client({
            'github.com': () => http.Response('<html>', 200),
            'api.github.com': busy,
          }),
          'installer-latest',
        ),
        isNull,
      );
      await expectLater(
        readRelease(client(const {}), 'installer-latest'),
        throwsA(isA<http.ClientException>()),
      );
    });

    test('offline, or a download that fails: quiet, and tried again', () async {
      answer = null;
      final c = open();
      final n = c.read(updateCheckProvider.notifier);
      await n.check();
      expect(c.read(updateCheckProvider).phase, UpdatePhase.none);
      expect(c.read(updateCheckProvider).problem, UpdateProblem.check);
      expect(c.read(updateCheckProvider).offered, isFalse);

      answer = _release('99.0.0');
      installer.downloadError = const SocketException('offline');
      await n.check();
      expect(c.read(updateCheckProvider).phase, UpdatePhase.none);
      expect(c.read(updateCheckProvider).problem, UpdateProblem.download);
      expect(c.read(updateCheckProvider).offered, isFalse);

      installer.downloadError = null;
      await n.check();
      expect(c.read(updateCheckProvider).phase, UpdatePhase.ready);
      answer = null;
      await n.check();
      expect(c.read(updateCheckProvider).phase, UpdatePhase.ready);
      expect(c.read(updateCheckProvider).problem, isNull);
    });

    test('nothing newer: earlier downloads go', () async {
      answer = _release(AppInfo.version);
      final c = open();
      await c.read(updateCheckProvider.notifier).check();
      expect(c.read(updateCheckProvider).phase, UpdatePhase.none);
      expect(c.read(updateCheckProvider).checkedAt, isNotNull);
      expect(installer.did, ['clean up']);
    });

    test('a copy the installer didn’t put here, or a file that can’t be '
        'checked: the download is offered instead', () async {
      installer.installed = false;
      final c = open();
      await c.read(updateCheckProvider.notifier).check();
      expect(c.read(updateCheckProvider).phase, UpdatePhase.available);

      installer.installed = true;
      answer = _release('99.0.0', digest: '');
      await c.read(updateCheckProvider.notifier).check();
      expect(c.read(updateCheckProvider).phase, UpdatePhase.available);
      expect(installer.did, isEmpty);
    });

    test('Restart: the installer starts, then the app closes', () async {
      final c = open();
      final n = c.read(updateCheckProvider.notifier);
      await n.install();
      expect(installer.did, isEmpty, reason: 'nothing ready yet');
      await n.check();
      unawaited(n.install());
      await pumpEventQueue();
      expect(c.read(updateCheckProvider).phase, UpdatePhase.restarting);
      expect(installer.did, ['download 99.0.0', 'start 99.0.0', 'close']);
      await n.check();
      expect(installer.did, hasLength(3), reason: 'left alone meanwhile');
    });

    test('installing fails twice: left to the person', () async {
      installer.startError = const UpdateNotStarted();
      final c = open();
      final n = c.read(updateCheckProvider.notifier);
      await n.check();
      await n.install();
      expect(c.read(updateCheckProvider).phase, UpdatePhase.ready);
      expect(c.read(updateCheckProvider).problem, UpdateProblem.install);
      expect(installer.did, isNot(contains('close')));

      // The app was opened again, still the old version: said, and offered.
      final again = open();
      await again.read(updateCheckProvider.notifier).check();
      expect(again.read(updateCheckProvider).phase, UpdatePhase.ready);
      expect(again.read(updateCheckProvider).problem, UpdateProblem.install);
      await again.read(updateCheckProvider.notifier).install();
      expect(again.read(updateCheckProvider).phase, UpdatePhase.available);
      await again.read(updateCheckProvider.notifier).check();
      expect(again.read(updateCheckProvider).phase, UpdatePhase.available);

      // The next version starts afresh.
      answer = _release('99.1.0');
      await again.read(updateCheckProvider.notifier).check();
      expect(again.read(updateCheckProvider).phase, UpdatePhase.ready);
      expect(again.read(updateCheckProvider).problem, isNull);
    });

    test('mobile data: offered with its size, downloaded when asked or on '
        'Wi-Fi', () async {
      installer
        ..restarts = false
        ..mobileData = true;
      final c = open();
      final n = c.read(updateCheckProvider.notifier);
      UpdateState now() => c.read(updateCheckProvider);
      await n.check();
      expect(now().phase, UpdatePhase.available);
      expect(now().size, 1000);
      expect(now().offered, isTrue);
      expect(installer.did, isEmpty);
      await n.download();
      expect(now().phase, UpdatePhase.ready);
      expect(installer.did, ['download 99.0.0']);

      final next = open();
      installer.mobileData = false;
      await next.read(updateCheckProvider.notifier).check();
      expect(next.read(updateCheckProvider).phase, UpdatePhase.ready);
    });

    test('Android: the phone installs it; saying no there leaves it '
        'offered', () async {
      installer.restarts = false;
      final c = open();
      final n = c.read(updateCheckProvider.notifier);
      UpdateState now() => c.read(updateCheckProvider);
      await n.check();
      expect(now().restarts, isFalse);
      for (var i = 0; i < 3; i++) {
        await n.install();
        expect(now().phase, UpdatePhase.ready);
        expect(now().problem, isNull);
      }
      expect(installer.did, isNot(contains('close')));
      installer.startError = const UpdateNotStarted();
      await n.install();
      expect(now().phase, UpdatePhase.available);
      expect(now().problem, UpdateProblem.install);
      installer.startError = null;
      await n.check();
      expect(now().phase, UpdatePhase.ready, reason: 'tried afresh');
    });

    group('Android, without asking', () {
      TestWidgetsFlutterBinding.ensureInitialized();
      var left = false;
      setUp(() {
        left = false;
        installer
          ..restarts = false
          ..silent = true;
      });

      ProviderContainer openWith(bool Function() unfinished) {
        final c = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            releaseReaderProvider.overrideWithValue((_) async => answer),
            updateInstallerProvider.overrideWithValue(installer),
            unfinishedProvider.overrideWithValue(unfinished),
          ],
        );
        addTearDown(c.dispose);
        // As the line above the page does.
        c.listen(updateCheckProvider, (_, _) {});
        return c;
      }

      void see(bool visible) {
        final states = visible
            ? [AppLifecycleState.inactive, AppLifecycleState.resumed]
            : [AppLifecycleState.inactive, AppLifecycleState.hidden];
        for (final s in states) {
          TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(s);
        }
      }

      setUp(() => UpdateCheckNotifier.enabled = true);
      tearDown(() {
        UpdateCheckNotifier.enabled = false;
        see(true);
      });

      test('left to the phone each time the app goes out of sight', () async {
        final c = openWith(() => left);
        await c.read(updateCheckProvider.notifier).check();
        await pumpEventQueue();
        expect(c.read(updateCheckProvider).quiet, isTrue);
        expect(installer.did, ['download 99.0.0'], reason: 'in sight');
        see(false);
        await pumpEventQueue();
        expect(installer.did.last, 'away 99.0.0');
        see(true);
        await pumpEventQueue();
        see(false);
        await pumpEventQueue();
        expect(installer.did.where((d) => d.startsWith('away')), hasLength(2));
      });

      test('never over something unfinished', () async {
        left = true;
        final c = openWith(() => left);
        await c.read(updateCheckProvider.notifier).check();
        see(false);
        await pumpEventQueue();
        expect(installer.did, ['download 99.0.0']);
        see(true);
        await pumpEventQueue();
        left = false;
        see(false);
        await pumpEventQueue();
        expect(installer.did.last, 'away 99.0.0');
      });

      test('not where the phone asks', () async {
        installer.silent = false;
        final c = openWith(() => false);
        await c.read(updateCheckProvider.notifier).check();
        see(false);
        await pumpEventQueue();
        expect(installer.did, ['download 99.0.0']);
        // Allowed in the phone's settings meanwhile.
        installer.silent = true;
        see(true);
        await pumpEventQueue();
        expect(c.read(updateCheckProvider).quiet, isTrue);
      });

      test('the phone asks after all: offered as before', () async {
        installer.askedAnyway = true;
        final c = openWith(() => false);
        final n = c.read(updateCheckProvider.notifier);
        await n.check();
        await n.install();
        final s = c.read(updateCheckProvider);
        expect(s.phase, UpdatePhase.ready);
        expect(s.quiet, isFalse);
        expect(s.problem, isNull);
      });
    });

    test('Not now: that version stays in Settings only', () async {
      final c = open();
      await c.read(updateCheckProvider.notifier).check();
      bool said() => c.read(updateCheckProvider).offered;
      expect(said(), isTrue);
      c.read(updateCheckProvider.notifier).later();
      expect(said(), isFalse);
      expect(c.read(updateCheckProvider).phase, UpdatePhase.ready);

      final next = open();
      await next.read(updateCheckProvider.notifier).check();
      expect(next.read(updateCheckProvider).hidden, isTrue);
    });
  });

  group('Android', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Directory folder;
    final bytes = Uint8List.fromList(List.generate(3000, (i) => i % 251));
    final package = UpdatePackage(
      version: '3.33.0',
      url: releaseDownload('android-latest', 'SAHub.apk'),
      size: bytes.length,
      sha256: '${sha256.convert(bytes)}',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() => folder = Directory.systemTemp.createTempSync('sahub apk'));
    tearDown(() {
      messenger.setMockMethodCallHandler(AndroidUpdateInstaller.channel, null);
      folder.deleteSync(recursive: true);
    });

    AndroidUpdateInstaller installer() => AndroidUpdateInstaller(
      folder: () async => folder.path,
      client: () => MockClient((_) async => http.Response.bytes(bytes, 200)),
    );

    test('the checked file goes to the phone’s installer', () async {
      final asked = <(String, Object?)>[];
      messenger.setMockMethodCallHandler(AndroidUpdateInstaller.channel, (
        call,
      ) async {
        asked.add((call.method, call.arguments));
        return call.method == 'install' ? null : true;
      });
      final i = installer();
      expect(i.restarts, isFalse);
      expect(await i.supported(), isTrue);
      expect(await i.costly(), isTrue);
      await i.download(package);
      await i.start(package);
      expect(asked.last.$1, 'install');
      final file = File('${asked.last.$2}');
      expect(file.path, endsWith('SAHub-3.33.0.apk'));
      expect(file.parent.path, endsWith('updates'));

      // Changed since: never handed over.
      file.writeAsBytesSync(Uint8List(bytes.length));
      await expectLater(i.start(package), throwsA(isA<UpdateNotGenuine>()));
      expect(asked.where((a) => a.$1 == 'install'), hasLength(1));
    });

    test('the phone downloads it, also while another app is used', () async {
      final asked = <String>[];
      var looks = 0;
      Uint8List arrived = bytes;
      messenger.setMockMethodCallHandler(AndroidUpdateInstaller.channel, (
        call,
      ) async {
        asked.add(call.method);
        switch (call.method) {
          case 'fetch':
            expect((call.arguments as Map)['sha256'], package.sha256);
            return true;
          case 'fetched':
            return ++looks < 3 ? ['going', looks * 1000] : ['done', 3000];
          case 'takeFetched':
            File('${call.arguments}').writeAsBytesSync(arrived);
        }
        return null;
      });
      final i = AndroidUpdateInstaller(
        folder: () async => folder.path,
        client: () => throw StateError('not by the app itself'),
        look: Duration.zero,
      );
      arrived = Uint8List(bytes.length);
      await expectLater(i.download(package), throwsA(isA<UpdateNotGenuine>()));
      arrived = bytes;
      looks = 0;
      final done = <double>[];
      await i.download(package, onProgress: done.add);
      expect(done, [closeTo(.33, .01), closeTo(.67, .01)]);
      expect(asked.last, 'takeFetched');
      expect(
        File('${folder.path}/updates/SAHub-3.33.0.apk').readAsBytesSync(),
        bytes,
      );
      // Here already: nothing is asked.
      asked.clear();
      await i.download(package);
      expect(asked, isEmpty);
      // Nothing newer: neither the app's file nor the phone's stays.
      await i.cleanUp();
      expect(asked, ['dropFetched']);
      expect(
        File('${folder.path}/updates/SAHub-3.33.0.apk').existsSync(),
        isFalse,
      );
    });

    test('while the app isn’t used: the checked file too', () async {
      final asked = <(String, Object?)>[];
      messenger.setMockMethodCallHandler(AndroidUpdateInstaller.channel, (
        call,
      ) async {
        asked.add((call.method, call.arguments));
        return call.method == 'quiet' ? true : null;
      });
      final i = installer();
      expect(await i.quiet(), isTrue);
      await i.download(package);
      await i.whenAway(package);
      expect(asked.last.$1, 'whenAway');
      File('${asked.last.$2}').writeAsBytesSync(Uint8List(bytes.length));
      await expectLater(i.whenAway(package), throwsA(isA<UpdateNotGenuine>()));
    });

    test('Android neither closes the app nor answers: said', () async {
      messenger.setMockMethodCallHandler(
        AndroidUpdateInstaller.channel,
        (call) async =>
            call.method == 'install' ? await Completer<Object?>().future : null,
      );
      final i = AndroidUpdateInstaller(
        folder: () async => folder.path,
        client: () => MockClient((_) async => http.Response.bytes(bytes, 200)),
        closeWait: const Duration(milliseconds: 20),
      );
      await i.download(package);
      await expectLater(i.start(package), throwsA(isA<UpdateNotStarted>()));
    });

    test('a phone that can’t: said, and nothing by itself', () async {
      final i = installer();
      expect(await i.supported(), isFalse);
      expect(await i.quiet(), isFalse);
      expect(await i.costly(), isTrue);
      await i.download(package);
      messenger.setMockMethodCallHandler(
        AndroidUpdateInstaller.channel,
        (_) async => throw PlatformException(code: 'not_started'),
      );
      await expectLater(i.start(package), throwsA(isA<UpdateNotStarted>()));
    });
  });

  test('Settings says how it stands', () {
    final now = DateTime(2026, 12, 24, 15);
    String say(UpdateState s) => updateStatusText(s, now);
    expect(
      say(UpdateState(checkedAt: DateTime(2026, 12, 24, 14, 5))),
      'You have the latest version. Checked 14:05.',
    );
    expect(
      say(UpdateState(checkedAt: DateTime(2026, 12, 23, 14, 5))),
      'You have the latest version. Checked 23 Dec, 14:05.',
    );
    expect(say(const UpdateState(checking: true)), startsWith('Checking'));
    expect(
      say(const UpdateState(problem: UpdateProblem.offline)),
      contains('Check the internet'),
    );
    // Online, only GitHub didn't say: never "offline".
    expect(
      say(const UpdateState(problem: UpdateProblem.check)),
      allOf(contains('busy'), isNot(contains('internet'))),
    );
    expect(
      say(
        const UpdateState(
          phase: UpdatePhase.downloading,
          version: '3.32.0',
          progress: .456,
        ),
      ),
      'Downloading version 3.32.0: 46%.',
    );
  });

  group('the prompt', () {
    late AppDatabase db;
    late _FakeInstaller installer;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = openWorkspaceTestDatabase();
      installer = _FakeInstaller();
    });
    tearDown(() {
      TypedText.stop();
      db.close();
    });

    /// The line above a page with a field, once 99.0.0 is ready.
    Future<void> pump(WidgetTester tester, {String? hint}) async {
      TypedText.watch();
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          releaseReaderProvider.overrideWithValue(
            (_) async => _release('99.0.0', file: 'SAHub.apk'),
          ),
          updateInstallerProvider.overrideWithValue(installer),
        ],
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: Column(
                children: [
                  const AttentionLine(),
                  TextField(decoration: InputDecoration(hintText: hint)),
                  const UpdateRow(),
                ],
              ),
            ),
          ),
        ),
      );
      await c.read(updateCheckProvider.notifier).check();
      await tester.pumpAndSettle();
    }

    final restart = find.byKey(const ValueKey('attention-action-update'));
    final restarting = find.byKey(const ValueKey('update-restarting'));

    testWidgets('one click: it says it’s closing, and does', (tester) async {
      await pump(tester);
      expect(find.text('Update ready: S&A Hub 99.0.0.'), findsOneWidget);
      expect(find.byKey(const ValueKey('update-restart')), findsOneWidget);
      await tester.tap(restart);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(restarting, findsOneWidget);
      expect(installer.did.last, 'close');
    });

    testWidgets('didn’t start: the app carries on and says so', (tester) async {
      installer
        ..hold = Completer()
        ..startError = const UpdateNotStarted();
      await pump(tester);
      await tester.tap(restart);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(restarting, findsOneWidget);
      installer.hold!.complete();
      await tester.pumpAndSettle();
      expect(restarting, findsNothing);
      expect(
        find.text('S&A Hub 99.0.0 didn’t finish installing.'),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets('Android: Install goes to the phone, and the app stays '
        'usable', (tester) async {
      installer.restarts = false;
      await pump(tester);
      expect(find.text('Install'), findsOneWidget);
      expect(find.text('Install update'), findsOneWidget);
      expect(find.textContaining('when your phone asks'), findsOneWidget);
      await tester.tap(restart);
      await tester.pumpAndSettle();
      expect(installer.did.last, 'start 99.0.0');
      expect(restarting, findsNothing);
      expect(find.text('Install'), findsOneWidget);
    });

    testWidgets('Android 12: one tap, and nothing to agree to', (tester) async {
      installer
        ..restarts = false
        ..silent = true;
      await pump(tester);
      expect(find.textContaining('It installs by itself'), findsNWidgets(2));
      expect(
        find.text('Update ready. It installs by itself when you’re away.'),
        findsOneWidget,
      );
      expect(find.text('Update now'), findsNWidgets(2));
      await tester.tap(restart);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(restarting, findsOneWidget);
      expect(installer.did.last, 'start 99.0.0');
    });

    testWidgets('something typed: asked first, and Not yet keeps it', (
      tester,
    ) async {
      await pump(tester);
      await tester.enterText(find.byType(TextField), '12,000');
      await tester.tap(restart);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('update-typed')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('update-not-yet')));
      await tester.pumpAndSettle();
      expect(installer.did, ['download 99.0.0']);
      expect(find.text('12,000'), findsOneWidget);

      await tester.tap(restart);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('update-restart-anyway')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(installer.did.last, 'close');
    });

    testWidgets('a search isn’t something to save', (tester) async {
      await pump(tester, hint: 'Search tasks');
      await tester.enterText(find.byType(TextField), 'visa');
      await tester.tap(restart);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('update-typed')), findsNothing);
      expect(installer.did.last, 'close');
    });

    testWidgets('a file still uploading: waits', (tester) async {
      await pump(tester);
      final sending = Completer<void>();
      final sent = Uploads.track(() => sending.future);
      await tester.tap(restart);
      await tester.pump();
      expect(find.textContaining('still being saved'), findsOneWidget);
      expect(installer.did, ['download 99.0.0']);
      sending.complete();
      await sent;
      expect(Uploads.busy, isFalse);
      await tester.pumpAndSettle();
    });

    testWidgets('fits a phone with large text', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(restart);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });
  });

  // UI_REVIEW_CAPTURE=1: pictures of the line, the window and Settings.
  for (final (mode, size, ratio, scale, theme) in [
    ('desktop-light', const Size(1440, 900), 1.0, 1.0, ThemeMode.light),
    ('desktop-dark', const Size(1440, 900), 1.0, 1.0, ThemeMode.dark),
    ('tablet-dark', const Size(720, 1152), 1.0, 1.15, ThemeMode.dark),
    ('phone', const Size(390, 844), 1.0, 1.0, ThemeMode.light),
    ('phone-quiet', const Size(390, 844), 1.0, 1.0, ThemeMode.light),
    ('hi-res', const Size(3000, 2000), 2.0, 1.0, ThemeMode.light),
  ]) {
    testWidgets('pictures at $mode', skip: !reviewCapture, (tester) async {
      SharedPreferences.setMockInitialValues({'themeMode': theme.index});
      final db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final phone = mode == 'phone';
      final quiet = mode == 'tablet-dark' || mode == 'phone-quiet';
      final state = UpdateState(
        phase: phone ? UpdatePhase.available : UpdatePhase.ready,
        size: phone ? 24600000 : null,
        restarts: !phone && !quiet,
        quiet: quiet,
        version: '3.32.0',
        download: releaseDownload('android-latest', 'SAHub.apk'),
        checkedAt: DateTime(2026, 12, 24, 9),
      );
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          updateCheckProvider.overrideWith(() => _Fixed(state)),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ClientTrackerApp(),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-update-$name.png'),
      );
      await shot('line');
      container.read(settingsCategoryRequestProvider.notifier).open('updates');
      container.read(navTabProvider.notifier).set(AppTab.settings);
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('update-row'));
      if (row.evaluate().isNotEmpty) {
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
      }
      await shot('settings');
      if (!state.restarts) return;
      // The window up to the moment it closes.
      showUpdating(tester.element(find.byType(AttentionLine).first));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await shot('restarting');
    });
  }
}
