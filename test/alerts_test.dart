import 'dart:convert';
import 'dart:typed_data';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/services/account_services.dart';
import 'package:client_tracker/services/alert_sound.dart';
import 'package:client_tracker/services/app_links.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/desktop_alerts.dart';
import 'package:client_tracker/services/desktop_toast_io.dart';
import 'package:client_tracker/services/inbox_service.dart'
    show openTaskTalkProvider;
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/app_visibility.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

class _Person extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 7,
    username: 'ellis',
    fullName: 'Ellis Wanjiru',
    role: UserRole.admin,
  );
}

class _Front extends AppInFront {
  _Front(this.front);
  final bool front;
  @override
  bool build() => front;
}

/// What's new is said once, in the right place, with one sound.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late List<Map<String, Object?>> notes;
  late List<String> shown;
  late List<bool> sounds;
  late List<double> played;
  late int asked;
  var offline = false;
  Map<String, Object?> settings = {};

  Map<String, Object?> note(int id, String kind, {String? title}) => {
    'id': id,
    'kind': kind,
    'created_at': '2026-12-07T08:00:00Z',
    'actor_name': 'Jem',
    'task': 'Visa file $id',
    'title': title,
  };

  setUp(() {
    db = openWorkspaceTestDatabase();
    notes = [];
    shown = [];
    sounds = [];
    played = [];
    asked = 0;
    offline = false;
    settings = {};
    // Monday 10:00 in the office.
    DesktopAlerts.clock = () => DateTime.utc(2026, 12, 7, 7);
  });
  tearDown(() {
    DesktopAlerts.clock = DateTime.now;
    db.close();
  });

  ProviderContainer app({required bool front}) {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountsEnabledProvider.overrideWithValue(true),
        currentUserProvider.overrideWith(_Person.new),
        appInFrontProvider.overrideWith(() => _Front(front)),
        desktopToasterProvider.overrideWith(
          (ref) async => (id, title, body, {link, sound = true}) async {
            shown.add('$title|$link');
            sounds.add(sound);
          },
        ),
        alertPlayerProvider.overrideWithValue((
          sound, {
          volume = 1,
          anyway = false,
        }) async {
          played.add(volume);
          return true;
        }),
        dailyReportsProvider.overrideWithValue(
          DailyReportsService((name, [params]) async {
            if (name == 'report_notifications') {
              asked++;
              if (offline) throw Exception('offline');
              return [...notes];
            }
            return null;
          }),
        ),
        notifyPrefsProvider.overrideWithValue(
          NotifyPrefsService((name, [params]) async => settings),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> look(ProviderContainer c) async {
    await c.read(desktopAlertsProvider.notifier).checkReports();
    await pumpEventQueue();
  }

  test('the very first notification shows, with its link', () async {
    final c = app(front: false);
    await look(c);
    notes = [note(4, 'assigned')];
    await look(c);
    expect(shown, ['Tasks: Jem assigned you a task|sahub://notification/4']);
    expect(played, [1]);
  });

  test('in front: said in the app only, softly', () async {
    final c = app(front: true);
    await look(c);
    notes = [note(4, 'assigned')];
    await look(c);
    expect(shown, isEmpty);
    expect(c.read(appAlertProvider)?.single?.id, 4);
    expect(played, [AlertSounds.frontVolume]);

    // The switch for it.
    c.read(uiPrefProvider).set(alertSoundInFrontPref, 'off');
    notes = [note(5, 'assigned'), ...notes];
    await look(c);
    expect(c.read(appAlertProvider)?.single?.id, 5);
    expect(played, hasLength(1));
  });

  test('a burst: one sound', () async {
    final c = app(front: false);
    await look(c);
    notes = [note(3, 'returned'), note(2, 'mention'), note(1, 'assigned')];
    await look(c);
    expect(shown, hasLength(3));
    expect(sounds, [true, false, false]);
    expect(played, hasLength(1));
    // Another straight after: the same burst.
    notes = [note(4, 'assigned'), ...notes];
    await look(c);
    expect(shown, hasLength(4));
    expect(played, hasLength(1));
  });

  test('one that came during a check is not missed', () async {
    final c = app(front: false);
    await look(c);
    notes = [note(1, 'assigned')];
    final alerts = c.read(desktopAlertsProvider.notifier);
    final first = alerts.checkReports();
    // Asked already; this one comes just after.
    await Future<void>.delayed(Duration.zero);
    notes = [note(2, 'assigned'), ...notes];
    await alerts.checkReports();
    await first;
    expect(shown, hasLength(2));
  });

  test('no internet just then: shown a minute later', () async {
    final c = app(front: false);
    await look(c);
    notes = [note(1, 'assigned')];
    offline = true;
    await look(c);
    expect(shown, isEmpty);
    offline = false;
    c.read(desktopAlertsProvider.notifier).tick();
    await pumpEventQueue();
    expect(shown, hasLength(1));
    // Nothing missed: nothing asked for.
    final before = asked;
    c.read(desktopAlertsProvider.notifier).tick();
    await pumpEventQueue();
    expect(asked, before);
  });

  test('quiet hours: nothing, and nothing later either', () async {
    final c = app(front: false);
    await look(c);
    settings = {'quiet_from': 9 * 60, 'quiet_to': 11 * 60};
    notes = [note(1, 'assigned')];
    await look(c);
    settings = {};
    await look(c);
    expect(shown, isEmpty);
    expect(played, isEmpty);
    expect(c.read(appAlertProvider), isNull);
  });

  test('a message on a task pops up', () async {
    final c = app(front: false);
    await look(c);
    notes = [note(4, 'comment')];
    await look(c);
    expect(shown, ['Tasks: Jem commented on a task|sahub://notification/4']);
  });

  test('the conversation being read: its messages are not said, other '
      'news of the task is', () async {
    final c = app(front: true);
    c.read(openTaskTalkProvider.notifier).set(9);
    await look(c);
    notes = [
      {...note(5, 'mention'), 'report_id': 9},
      {...note(4, 'comment'), 'report_id': 9},
    ];
    await look(c);
    expect(c.read(appAlertProvider), isNull);
    notes = [
      {...note(7, 'returned'), 'report_id': 9},
      {...note(6, 'comment'), 'report_id': 8},
      ...notes,
    ];
    await look(c);
    expect(c.read(appAlertProvider)?.items.map((n) => n.id), [7, 6]);
  });

  test('a kind switched off for pop-ups is not said in the app', () async {
    settings = {
      'push_off': ['assigned'],
    };
    final c = app(front: true);
    await look(c);
    notes = [note(1, 'assigned')];
    await look(c);
    expect(c.read(appAlertProvider), isNull);
    expect(played, isEmpty);
  });

  test('switched off here: old ones do not all come once it is on', () async {
    final c = app(front: false);
    await look(c);
    c.read(uiPrefProvider).set(desktopAlertsPref, 'off');
    notes = [note(1, 'assigned')];
    await look(c);
    expect(played, isEmpty);
    c.read(uiPrefProvider).remove(desktopAlertsPref);
    await look(c);
    expect(shown, isEmpty);
    notes = [note(2, 'assigned'), ...notes];
    await look(c);
    expect(shown, hasLength(1));
  });

  test(
    'a kind this version does not know shows as the server wrote it',
    () async {
      final c = app(front: false);
      await look(c);
      notes = [note(1, 'something_new', title: 'Tori answered you')];
      await look(c);
      expect(shown.single, startsWith('Tori answered you|'));
    },
  );

  test('no sound: shown, not heard', () async {
    final c = app(front: false);
    c.read(uiPrefProvider).set(alertSoundPref, AlertSound.off.name);
    await look(c);
    notes = [note(1, 'assigned')];
    await look(c);
    expect(shown, hasLength(1));
    expect(played, isEmpty);
    expect(asked, 2);
  });

  test('nothing plays in tests by itself', () {
    final c = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(c.dispose);
    expect(AlertSounds.enabled, isFalse);
    expect(c.read(alertPlayerProvider), isNull);
  });

  test('the sounds: every choice has its file, quieter at half', () async {
    for (final s in AlertSound.values) {
      if (s == AlertSound.off) continue;
      final wav = Uint8List.sublistView(await rootBundle.load(s.asset));
      expect(ascii.decode(wav.sublist(0, 4)), 'RIFF');
      expect(wav.length, lessThan(60000), reason: s.name);
      int peak(Uint8List w) {
        final d = ByteData.sublistView(w);
        var most = 0;
        for (var i = 44; i + 1 < w.length; i += 2) {
          final v = d.getInt16(i, Endian.little).abs();
          if (v > most) most = v;
        }
        return most;
      }

      expect(peak(wav), closeTo(16383, 200));
      final half = atVolume(wav, .5);
      expect(half.length, wav.length);
      expect(peak(half), closeTo(8192, 100));
      expect(peak(wav), closeTo(16383, 200), reason: 'the original stays');
    }
    expect(AlertSound.of('gone'), AlertSound.system);
    expect(AlertSound.of(null), AlertSound.system);
    // The names push-sender and the database accept.
    for (final s in AlertSound.values) {
      expect(s.channel, matches(RegExp(r'^sahub_[a-z0-9_]{1,40}$')));
    }
  });

  test('Windows: the words are safe in its format, the link opens it', () {
    expect(
      toastXml('A & B <c>', 'x\u0007y', AppLink.notification(5).url),
      '<toast launch="sahub://notification/5" activationType="protocol">'
      '<visual><binding template="ToastGeneric"><text>A &amp; B &lt;c&gt;</text>'
      '<text>xy</text></binding></visual>'
      '<actions><action content="Open" activationType="protocol" '
      'arguments="sahub://notification/5"/></actions>'
      '<audio silent="true"/></toast>',
    );
    expect(
      toastXml(
        'A',
        '',
        AppLink.notification(5).url,
        logo: Uri.file(r'C:\S&A Hub\logo.png', windows: true),
      ),
      contains(
        '<image placement="appLogoOverride" '
        'src="file:///C:/S&amp;A%20Hub/logo.png"/><text>A</text>',
      ),
    );
  });
}
