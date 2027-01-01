// How the app's use is counted: only the app's own names, only while it is
// switched on, time without the idle part, and nothing lost or counted twice
// without a connection. Then error reports that wait on the device, and a
// run that ended without being closed.
import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/services/error_reporter.dart';
import 'package:client_tracker/services/run_watch.dart';
import 'package:client_tracker/services/usage/feature_names.dart';
import 'package:client_tracker/services/usage/usage.dart';
import 'package:client_tracker/services/usage/usage_words.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('counting', () {
    final sent = <Map<String, Object?>>[];
    var clock = DateTime(2027, 1, 4, 9);
    Object? answer = {'on': true};
    bool offline = false;

    Future<Object?> send(Map<String, Object?> b) async {
      if (offline) throw const SocketException('none');
      sent.add(b);
      return answer;
    }

    void pass(Duration d) => clock = clock.add(d);
    List<Object?>? counted(Map<String, Object?> b, String kind, String name) =>
        (b['counts']! as List)
            .cast<List<Object?>>()
            .where((c) => c[0] == kind && c[1] == name)
            .firstOrNull;

    setUp(() {
      sent.clear();
      clock = DateTime(2027, 1, 4, 9);
      answer = {'on': true};
      offline = false;
      Usage.now = () => clock;
    });
    tearDown(() {
      Usage.stop();
      Usage.now = DateTime.now;
    });

    test('nothing at all until it is switched on', () async {
      Usage.page('revenue');
      Usage.tap('revenue-add');
      expect(await Usage.form('task', () async => 3), 3);
      await Usage.flush();
      expect(sent, isEmpty);
      expect(Usage.on, isFalse);
    });

    test('pages, time, presses and the way between them', () async {
      Usage.start(send, page: 'start');
      pass(const Duration(seconds: 20));
      Usage.touch();
      Usage.page('revenue');
      pass(const Duration(seconds: 5));
      Usage.tap('revenue-add');
      Usage.tap('revenue-add');
      await Usage.flush();
      final b = sent.single;
      expect(counted(b, 'page', 'start'), ['page', 'start', 1, 20]);
      expect(counted(b, 'page', 'revenue'), ['page', 'revenue', 1, 5]);
      expect(counted(b, 'move', 'start>revenue')![2], 1);
      expect(counted(b, 'feature', 'revenue/revenue-add')![2], 2);
      expect(b['steps'], [
        [0, 'page', 'start'],
        [20, 'page', 'revenue'],
        [25, 'tap', 'revenue-add'],
        [25, 'tap', 'revenue-add'],
      ]);
      expect(b['n'], 1);
      expect(b['code'], matches(RegExp(r'^[a-z0-9]{14}$')));
      // Nothing more to send: nothing is.
      await Usage.flush();
      expect(sent, hasLength(1));
    });

    test('a name or anything typed in a key stays on the device', () {
      expect(Usage.wordOf('board-card-42'), 'board-card');
      expect(Usage.wordOf('week-card-callmarlowe'), 'week-card');
      expect(Usage.wordOf('inbox-row-chat-7'), 'inbox-row');
      expect(Usage.wordOf('marlowe-hale'), isNull);
      expect(Usage.wordOf('marlowe'), isNull);
      // What the press landed on beside everything else says nothing.
      expect(Usage.wordOf('board-scroll'), isNull);
      for (final word in usageWords.trim().split('\n')) {
        expect(word, matches(RegExp(r'^[a-z][a-zA-Z0-9-]{1,49}$')));
      }
    });

    test('left alone: three minutes count, not the lunch break', () async {
      Usage.start(send, page: 'tables');
      pass(const Duration(hours: 1));
      Usage.touch();
      await Usage.flush();
      expect(counted(sent.single, 'page', 'tables')![3], 180);
      expect((sent.single['steps']! as List).skip(1), [
        [180, 'away', ''],
        [3600, 'back', ''],
      ]);
    });

    test('out of sight it sends, and the time there isn’t counted', () async {
      Usage.start(send, page: 'news');
      pass(const Duration(seconds: 30));
      Usage.away();
      await Usage.flush();
      expect(sent, hasLength(1));
      pass(const Duration(minutes: 2));
      Usage.touch();
      Usage.back();
      pass(const Duration(seconds: 10));
      Usage.touch();
      await Usage.flush();
      expect(counted(sent.first, 'page', 'news')![3], 30);
      expect(counted(sent.last, 'page', 'news')![3], 10);
    });

    test('forms: opened, saved or not, and how long', () async {
      Usage.start(send, page: 'start');
      await Usage.form('task', () async => 7);
      await Usage.form<int>('task', () async {
        pass(const Duration(seconds: 40));
        return null;
      });
      await Usage.form<bool>('todo', () async => false);
      await Usage.form<void>('link', () async => Usage.saved('link'));
      await Usage.flush();
      final b = sent.single;
      expect(counted(b, 'form', 'task'), ['form', 'task', 2, 40]);
      expect(counted(b, 'form_done', 'task')![2], 1);
      expect(counted(b, 'form_done', 'todo'), isNull);
      expect(counted(b, 'form_done', 'link')![2], 1);
    });

    test(
      'no connection: it waits, is sent once, then what came since',
      () async {
        Usage.start(send, page: 'start');
        offline = true;
        await Usage.flush();
        Usage.page('tables');
        await Usage.flush();
        expect(sent, isEmpty);
        offline = false;
        await Usage.flush();
        expect([for (final b in sent) b['n']], [1, 2]);
        expect(counted(sent.first, 'page', 'start')![2], 1);
        expect(counted(sent.last, 'page', 'tables')![2], 1);
      },
    );

    test('switched off by an admin: it stops at once', () async {
      Usage.start(send, page: 'start');
      answer = {'on': false};
      await Usage.flush();
      expect(Usage.on, isFalse);
      Usage.page('tables');
      await Usage.flush();
      expect(sent, hasLength(1));
    });

    test('it stays small, however busy', () async {
      Usage.start(send, page: 'start');
      final watch = Stopwatch()..start();
      for (var i = 0; i < 20000; i++) {
        Usage.touch();
        Usage.tap('board-card-$i');
      }
      watch.stop();
      // ignore: avoid_print
      print('A press: ${watch.elapsedMicroseconds / 20000} µs');
      await Usage.flush();
      expect((sent.single['steps']! as List).length, 400);
      expect(counted(sent.single, 'feature', 'start/board-card')![2], 20000);
      expect(jsonEncode(sent.single).length, lessThan(20000));
      expect(watch.elapsedMicroseconds / 20000, lessThan(1000));
    });

    test('the main features are all still in the app', () {
      for (final code in mainFeatures.keys) {
        expect(Usage.wordOf(code), code, reason: code);
      }
      expect(featureName('grid-filter'), 'Filter a table');
      expect(featureName('cost-rate'), 'Cost rate');
      expect(pageName('dailyReports'), 'Tasks');
      expect(formName('send-for-review'), 'Send for review');
    });
  });

  group('errors', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      ErrorReporter.reset();
      ErrorReporter.send = null;
    });
    tearDown(() => ErrorReporter.send = null);

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 20));

    test('one before signing in waits, and is sent with its time', () async {
      ErrorReporter.record(StateError('x'), StackTrace.current);
      await settle();
      await ErrorReporter.sendWaiting(); // (Nobody to send it yet.)
      final sent = <Map<String, Object?>>[];
      var taken = false;
      ErrorReporter.send = (r) async {
        if (taken) sent.add(r);
        return taken;
      };
      await ErrorReporter.sendWaiting();
      expect(sent, isEmpty);
      taken = true;
      await ErrorReporter.sendWaiting();
      await ErrorReporter.sendWaiting();
      expect(sent.single['message'], startsWith('StateError'));
      expect(
        sent.single['at'],
        closeTo(DateTime.now().millisecondsSinceEpoch ~/ 1000, 5),
      );
    });

    test('ten wait at most, the newest', () async {
      for (var i = 0; i < 14; i++) {
        ErrorReporter.endedUnexpectedly(version: '4.0.$i', at: null, trail: []);
      }
      await settle();
      final sent = <Object?>[];
      ErrorReporter.send = (r) async {
        sent.add(r['version']);
        return true;
      };
      await ErrorReporter.sendWaiting();
      expect(sent, [for (var i = 4; i < 14; i++) '4.0.$i']);
    });

    test('a run that wasn’t closed is reported at the next start', () async {
      final folder = Directory.systemTemp.createTempSync('run');
      addTearDown(() => folder.deleteSync(recursive: true));
      addTearDown(() => RunWatch.active = null);
      final file = File('${folder.path}/open_run');
      final sent = <Map<String, Object?>>[];
      ErrorReporter.send = (r) async {
        sent.add(r);
        return true;
      };
      RunWatch(file).start(const []);
      await settle();
      expect(sent, isEmpty);
      // Out of sight, then back, then closed: nothing unusual.
      RunWatch.active!
        ..closed()
        ..open()
        ..closed();
      RunWatch(file).start(const []);
      await settle();
      expect(sent, isEmpty);
      // (Ended here without being closed.)
      RunWatch(file).start(const ['09:00:01 Tapped: board-card']);
      await settle();
      expect(sent.single['source'], 'ended');
      expect(sent.single['context'], contains('board-card'));
    });
  });
}
