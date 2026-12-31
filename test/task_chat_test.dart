import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/screens/daily_reports/chat/chat_style.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/services/voice.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'chat_fake.dart';
import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;
import 'test_helpers.dart';

/// A microphone that hears what it's told.
class _FakeRecorder implements VoiceRecorder {
  final _levels = StreamController<double>.broadcast();
  VoiceProblem? problem;
  bool cancelled = false;

  @override
  Stream<double> get levels => _levels.stream;
  @override
  Future<void> start() async {
    if (problem case final why?) throw why;
    _levels.add(.5);
  }

  @override
  Future<VoiceNote?> stop() async => VoiceNote(
    bytes: Uint8List.fromList([1, 2, 3]),
    ms: 4000,
    wave: const [20, 60, 100, 40],
  );
  @override
  Future<void> cancel() async => cancelled = true;
  @override
  Future<void> dispose() async {
    await _levels.close();
  }
}

class _FakePlayer implements VoicePlayer {
  final _at = StreamController<Duration>.broadcast();
  final _ended = StreamController<void>.broadcast();
  final did = <String>[];

  @override
  Stream<Duration> get positions => _at.stream;
  @override
  Stream<void> get ended => _ended.stream;
  @override
  Future<void> play(Uint8List bytes, {Duration from = Duration.zero}) async =>
      did.add('play ${bytes.length}');
  @override
  Future<void> pause() async => did.add('pause');
  @override
  Future<void> resume() async => did.add('resume');
  @override
  Future<void> seek(Duration to) async => did.add('seek');
  @override
  Future<void> speed(double rate) async => did.add('speed $rate');
  @override
  Future<void> dispose() async => did.add('dispose');
}

void main() {
  setUpAll(loadShotFonts);

  final today = DateUtils.dateOnly(DateTime.now());
  String iso(DateTime t) => t.toUtc().toIso8601String();
  DateTime at(int daysAgo, int hour, int minute) =>
      DateTime(today.year, today.month, today.day - daysAgo, hour, minute);

  Map<String, Object?> msg(
    int id,
    int user,
    String body,
    DateTime when, {
    String kind = 'comment',
    Map<String, Object?> more = const {},
  }) => {
    'id': id,
    'report_id': 1,
    'user_id': user,
    'user_name': switch (user) {
      1 => 'Amina Wanjiku',
      2 => 'Ellis Ndegwa',
      _ => 'Grace Otieno',
    },
    'kind': kind,
    'body': body,
    'created_at': iso(when),
    'parent_id': null,
    'reactions': const <Object?>[],
    ...more,
  };

  Map<String, Object?> file(
    int id,
    String name, {
    int size = 655360,
    int? ms,
  }) => {
    'id': id,
    'report_id': 1,
    'name': name,
    'size': size,
    'mime': '',
    'user_id': 2,
    'user_name': 'Ellis Ndegwa',
    'created_at': iso(at(1, 9, 0)),
    'voice_ms': ms,
    'wave': ms == null
        ? null
        : [for (var i = 0; i < 40; i++) 20 + (i * 37) % 80],
  };

  List<Map<String, Object?>> talk() => [
    msg(
      39,
      1,
      'Ellis Ndegwa, Grace Otieno',
      at(3, 9, 0),
      kind: 'helpers_added',
    ),
    msg(
      40,
      1,
      'Morning team. @ellis can you prepare the Germany application?',
      at(3, 9, 2),
    ),
    msg(
      41,
      2,
      'Good morning 👋 Yes, starting now',
      at(3, 9, 4),
      more: {
        'reactions': [
          {
            'emoji': '👍',
            'user_ids': [1],
            'names': ['Amina Wanjiku'],
          },
        ],
      },
    ),
    msg(
      42,
      2,
      'They have signed the form',
      at(3, 9, 31),
      more: {
        'files': [file(1, 'form.png')],
      },
    ),
    msg(
      43,
      2,
      '',
      at(3, 9, 32),
      more: {
        'files': [file(2, 'Transcript_2026.pdf')],
      },
    ),
    msg(44, 1, 'Perfect, thank you!', at(3, 9, 40), more: {'parent_id': 43}),
    msg(45, 1, '', at(3, 9, 41), more: {'deleted': true, 'deleted_by': 1}),
    msg(
      46,
      3,
      'Here is the page with the dates https://www.example.org/visa',
      at(1, 10, 5),
      more: {
        'link': {
          'url': 'https://www.example.org/visa',
          'title': 'Student visa: what to bring',
          'about': 'The papers, the fees and how long it takes.',
          'image': false,
        },
      },
    ),
    msg(
      47,
      3,
      '',
      at(1, 10, 9),
      more: {
        'files': [file(3, 'Voice message.m4a', size: 90000, ms: 18000)],
      },
    ),
    msg(
      48,
      1,
      'I moved the appointment to Thursday',
      at(1, 11, 0),
      more: {'edited_at': iso(at(1, 11, 4))},
    ),
    msg(
      49,
      3,
      'The bank statement is ready',
      at(0, 0, 1),
      more: {
        'forwarded': true,
        'files': [file(4, 'Bank_statement.xlsx', size: 48000)],
      },
    ),
  ];

  late FakeChat chat;
  late List<(String, Map<String, Object?>?)> calls;
  late _FakeRecorder recorder;
  late _FakePlayer player;
  late Uint8List picture;

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    double ratio = 1,
    Brightness brightness = Brightness.light,
    List<Map<String, Object?>>? messages,
    int? upto,
  }) async {
    calls = [];
    recorder = _FakeRecorder();
    player = _FakePlayer();
    chat = FakeChat(messages ?? talk(), upto: upto)
      ..people = [
        {'id': 1, 'name': 'Amina Wanjiku', 'upto': 49},
        {'id': 2, 'name': 'Ellis Ndegwa', 'upto': 49},
        {'id': 3, 'name': 'Grace Otieno', 'upto': 45, 'got': 49},
      ];
    SharedPreferences.setMockInitialValues({
      'themeMode':
          (brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light)
              .index,
    });
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.dailyReports)),
          accountsEnabledProvider.overrideWithValue(true),
          reportViewProvider.overrideWithValue(sampleReportsStart()),
          voiceRecorderProvider.overrideWithValue(() => recorder),
          voicePlayerProvider.overrideWithValue(() => player),
          inboxServiceProvider.overrideWithValue(
            InboxService((name, [p]) async {
              calls.add((name, p));
              return const <String, Object?>{};
            }),
          ),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              calls.add((name, p));
              if (FakeChat.isChat(name)) return chat.call(name, p!);
              if (name == 'report_files') return <Object?>[];
              if (name == 'report_file_get') {
                // In lines of 76, as Postgres writes it.
                return {
                  'data': base64Encode(picture)
                      .replaceAllMapped(RegExp('.{76}'), (m) => '${m[0]}\n'),
                };
              }
              return sampleReportCalls(name, p);
            }),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('board-card-1')).first;
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-detail')), findsOne);
  }

  setUpAll(() async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..drawColor(const Color(0xFF8A7050), BlendMode.src);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(130, 20, 150, 220),
        const Radius.circular(6),
      ),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    final image = await recorder.endRecording().toImage(410, 260);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    picture = png!.buffer.asUint8List();
  });

  Finder key(String k) => find.byKey(ValueKey(k));
  Future<void> tap(WidgetTester tester, String k) async {
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  Future<void> write(WidgetTester tester, String text) async {
    await tester.enterText(key('comment-field'), text);
    await tester.pump();
  }

  Map<String, Object?> last(String name) =>
      calls.lastWhere((c) => c.$1 == name).$2!;

  testWidgets('who is in it, what happened, and each kind of message', (
    tester,
  ) async {
    // Upright, the window is as tall as the screen: all of it shows.
    await pump(tester, size: const Size(800, 2600));
    await openTalkTab(tester);
    expect(
      find.textContaining('You, Ellis and Grace', findRichText: true),
      findsOne,
    );
    expect(find.text('You added Ellis and Grace'), findsOne);
    expect(find.textContaining('You deleted this message'), findsWidgets);
    expect(key('quote-44'), findsOne);
    expect(key('chat-file-2'), findsOne);
    expect(key('link-card-46'), findsOne);
    expect(find.text('Student visa: what to bring'), findsOne);
    expect(find.text('Forwarded'), findsOne);
    // Seen by both, and by one of the two: it has reached the other.
    expect(key('tick-seen-40'), findsOne);
    expect(key('tick-got-48'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('someone typing shows by the names, and yours is told', (
    tester,
  ) async {
    await pump(tester);
    chat.typing = [
      {'id': 2, 'name': 'Ellis Ndegwa'},
    ];
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    expect(
      find.textContaining('Ellis is typing…', findRichText: true),
      findsOne,
    );
    await write(tester, 'On');
    expect(last('task_chat')['p_typing'], true);
    await write(tester, '');
    expect(last('task_chat')['p_typing'], false);
  });

  testWidgets('new ones: a line over the first, then told as seen', (
    tester,
  ) async {
    await pump(tester, upto: 46);
    expect(find.text('2 new messages'), findsOne);
    expect(chat.upto, 49);
  });

  test('a check on its way while a message is sent never hides it', () async {
    for (final checkFirst in [true, false]) {
      final check = Completer<Object?>();
      final sent = Completer<Object?>();
      final before = msg(1, 2, 'Before', at(0, 0, 1));
      var checks = 0;
      final old = chatReply([before]);
      final all = chatReply([before, msg(2, 1, 'After', at(0, 0, 2))]);
      final service = DailyReportsService((name, [p]) {
        if (name == 'task_chat_send') return sent.future;
        return switch (++checks) {
          1 => Future.value(old),
          2 => check.future,
          // Asked again after it was sent: it's there.
          _ => Future.value(all),
        };
      });
      await service.chat(1);
      final sending = service.sendMessage(1, 'After');
      final checking = service.chat(1);
      if (checkFirst) {
        check.complete(old);
        await checking;
        sent.complete(all);
        expect((await sending).messages, hasLength(2));
      } else {
        sent.complete(all);
        await sending;
        check.complete(old);
        expect((await checking).messages, hasLength(2));
      }
      expect(service.cachedChat(1)!.messages, hasLength(2));
    }
  });

  testWidgets('phone: two tabs; new messages counted until looked at', (
    tester,
  ) async {
    await pump(tester, size: const Size(390, 844), upto: 46);
    expect(key('tab-conversation-new'), findsOne);
    expect(
      find.descendant(
        of: key('tab-conversation-new'),
        matching: find.text('2'),
      ),
      findsOne,
    );
    expect(key('comment-field'), findsNothing);
    expect(chat.upto, 46, reason: 'not seen yet');
    await openTalkTab(tester);
    expect(key('comment-field'), findsOne);
    expect(chat.upto, 49);
    await write(tester, 'Half a thought');
    await tap(tester, 'tab-details');
    expect(key('tab-conversation-new'), findsNothing);
    expect(key('detail-status-to_do'), findsOne);
    // Kept as it was.
    await openTalkTab(tester);
    expect(find.text('Half a thought'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: a keyboard sliding in only moves the conversation', (
    tester,
  ) async {
    await pump(tester, size: const Size(390, 844));
    await openTalkTab(tester);
    await tester.showKeyboard(key('comment-field'));
    await tester.pumpAndSettle();
    final before = tester.getBottomLeft(key('comment-field')).dy;
    final built = <String>{};
    debugOnRebuildDirtyWidget = (e, _) => built.add('${e.widget.runtimeType}');
    try {
      for (var i = 1; i <= 10; i++) {
        tester.view.viewInsets = FakeViewPadding(bottom: 30.0 * i);
        await tester.pump(const Duration(milliseconds: 16));
      }
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    // Neither the task's page nor the messages were built again.
    expect(built.intersection({'_TaskDetail', 'TaskConversation'}), isEmpty);
    expect(
      built.intersection({'ChatBubble', 'ChatComposer', 'ChecklistEditor'}),
      isEmpty,
    );
    expect(
      tester.getBottomLeft(key('comment-field')).dy,
      closeTo(before - 300, 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('changed, deleted and forwarded from its menu', (tester) async {
    await pump(tester);
    await openMessageMenu(tester, 48);
    expect(key('chat-seen-by'), findsOne);
    expect(find.text('Seen by Ellis'), findsOne);
    await tap(tester, 'chat-edit-48');
    expect(key('chat-editing'), findsOne);
    expect(
      tester.widget<TextField>(key('comment-field')).controller!.text,
      'I moved the appointment to Thursday',
    );
    await write(tester, 'I moved the appointment to Friday');
    await tap(tester, 'comment-send');
    expect(last('task_chat_edit')['p_body'], contains('Friday'));
    expect(key('chat-editing'), findsNothing);
    expect(
      find.textContaining('appointment to Friday', findRichText: true),
      findsWidgets,
    );

    await openMessageMenu(tester, 48);
    await tap(tester, 'chat-delete-48');
    await tap(tester, 'chat-delete-go');
    expect(last('task_chat_delete')['p_comment'], 48);
    expect(find.textContaining('You deleted this message'), findsWidgets);

    await openMessageMenu(tester, 49);
    await tap(tester, 'chat-forward-49');
    expect(key('forward-dialog'), findsOne);
    // Never to the task it's on.
    expect(key('forward-1'), findsNothing);
    final other = find.byWidgetPredicate(
      (w) => switch (w.key) {
        ValueKey<String>(:final value) => RegExp(
          r'^forward-\d+$',
        ).hasMatch(value),
        _ => false,
      },
    );
    await tester.tap(other.first);
    await tester.pumpAndSettle();
    await tap(tester, 'forward-send');
    final sent = last('inbox_forward_many');
    expect(sent['p_from'], 'task');
    expect(sent['p_messages'], [49]);
    expect(sent['p_tasks'], hasLength(1));
    expect(sent['p_key'], hasLength(24));
    expect(find.textContaining('Forwarded to'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('someone else’s can’t be changed by a colleague', (tester) async {
    await pump(tester);
    await openMessageMenu(tester, 49);
    expect(key('chat-edit-49'), findsNothing);
    expect(key('chat-reply-49'), findsOne);
  });

  testWidgets('a quote goes to what it answers', (tester) async {
    await pump(tester, size: const Size(1440, 800));
    await tester.dragUntilVisible(
      key('quote-44'),
      key('chat-list'),
      const Offset(0, 120),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'quote-44');
    await tester.pump(const Duration(milliseconds: 300));
    expect(key('message-43').hitTestable(), findsOne);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a voice message: recorded, sent and played', (tester) async {
    await pump(tester);
    await tap(tester, 'chat-record');
    expect(key('chat-recording'), findsOne);
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(key('chat-record-send'));
    await tester.pumpAndSettle();
    final sent = last('task_chat_file');
    expect(sent['p_voice_ms'], 4000);
    expect(sent['p_wave'], [20, 60, 100, 40]);
    expect(last('task_chat_send')['p_files'], hasLength(1));
    expect(key('chat-recording'), findsNothing);

    final play = key('voice-play-60');
    expect(play, findsOne);
    await tester.tap(play);
    await tester.pumpAndSettle();
    expect(player.did.first, startsWith('play'));
    await tester.tap(play);
    await tester.pumpAndSettle();
    expect(player.did.last, 'pause');
    await tap(tester, 'detail-close');
    expect(player.did.last, 'dispose');
  });

  testWidgets('no microphone: it says so', (tester) async {
    await pump(tester);
    recorder.problem = VoiceProblem.denied;
    await tap(tester, 'chat-record');
    expect(key('chat-recording'), findsNothing);
    expect(key('chat-problem'), findsOne);
  });

  test('a voice message’s bars', () {
    expect(voiceWave(const []), isEmpty);
    expect(voiceWave(const [0, 0]), [6, 6]);
    final bars = voiceWave([for (var i = 0; i < 1000; i++) i / 1000]);
    expect(bars, hasLength(voiceBars));
    expect(bars.last, 100);
    expect(bars.every((b) => b >= 6 && b <= 100), isTrue);
    expect(loudness(double.negativeInfinity), 0);
    expect(loudness(0), 1);
  });

  test('a message in a few words', () {
    String of(
      String body, [
      List<({String name, bool photo, int? voiceMs})> files = const [],
    ]) => shortMessage(body: body, files: files);
    expect(of('Hello'), 'Hello');
    expect(of('', [(name: 'a.pdf', photo: false, voiceMs: null)]), 'a.pdf');
    expect(
      of('', [(name: 'v.m4a', photo: false, voiceMs: 18000)]),
      contains('0:18'),
    );
  });

  testWidgets('the + menu is the Inbox’s, and a card goes with a message', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'chat-attach');
    // Its rows are taller than the tiles in them, all in sight.
    final row = tester.getRect(key('chat-share-page'));
    expect(row.height, greaterThanOrEqualTo(44));
    expect(row.bottom, lessThanOrEqualTo(1000));
    await tap(tester, 'chat-share-page');
    await tap(tester, 'share-revenue');
    expect(key('chat-sharing'), findsOne);
    await tap(tester, 'comment-send');
    expect(last('task_chat_send')['p_card'], startsWith('sahub://page/'));
    expect(key('chat-sharing'), findsNothing);
    // Without one it isn't mentioned: a database from before this knows
    // nothing of cards.
    await write(tester, 'Only words');
    await tap(tester, 'comment-send');
    expect(last('task_chat_send').containsKey('p_card'), isFalse);
    expect(tester.takeException(), isNull);
  });

  // UI_REVIEW_CAPTURE=1: the panel as it is on each screen.
  for (final (mode, size, scale, ratio, brightness) in shotModes) {
    testWidgets('pictures: $mode', skip: !captureShots, (tester) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-panel-$name.png'),
      );
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(
        tester,
        size: size,
        ratio: ratio,
        brightness: brightness,
        upto: 48,
      );
      final tabs = size.width / ratio < 868;
      await shot('details');
      if (tabs) {
        await tester.drag(key('detail-main'), const Offset(0, -500));
        await tester.pumpAndSettle();
        await shot('details-lower');
        await openTalkTab(tester);
      } else {
        await openTaskRow(tester, 'helpers');
        await shot('helpers');
        await openTaskRow(tester, 'helpers');
        await tap(tester, 'detail-edit');
        await shot('editing');
        await tap(tester, 'detail-edit');
      }
      // Its photos are read from their bytes.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      await shot('talk');
      await tester.drag(key('chat-list'), const Offset(0, 460));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      await shot('talk-up');
      await openMessageMenu(tester, 44);
      await shot('menu');
      await tap(tester, 'chat-reply-44');
      await write(tester, 'Shall I send it today?');
      await tester.pumpAndSettle();
      await shot('answer');
      await tap(tester, 'chat-attach');
      await shot('plus');
      expect(tester.takeException(), isNull);
    });
  }
}
