import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/daily_reports/chat/chat_composer.dart';
import 'package:client_tracker/screens/daily_reports/chat/chat_controller.dart';
import 'package:client_tracker/screens/daily_reports/task_detail.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/voice.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'chat_fake.dart';
import 'grid_fake.dart' show captureShots, loadShotFonts;

/// The task panel through a working day, as the staff use it: a task they
/// were given, one that came back, one with the reviewer, one they help
/// with, one they review, and a new one; long names, long words and a busy
/// conversation. With UI_REVIEW_CAPTURE=1 each step is a picture.
class _Staff extends AdminSessionNotifier {
  @override
  UserRole? build() => UserRole.team;
}

class _Mic implements VoiceRecorder {
  final _levels = StreamController<double>.broadcast();
  void hear(double level) => _levels.add(level);
  @override
  Stream<double> get levels => _levels.stream;
  @override
  Future<void> start() async {}
  @override
  Future<VoiceNote?> stop() async =>
      VoiceNote(bytes: Uint8List(3), ms: 4000, wave: const [20, 90, 50]);
  @override
  Future<void> cancel() async {}
  @override
  Future<void> dispose() => _levels.close();
}

class _Speaker implements VoicePlayer {
  final at = StreamController<Duration>.broadcast();
  @override
  Stream<Duration> get positions => at.stream;
  @override
  Stream<void> get ended => const Stream.empty();
  @override
  Future<void> play(Uint8List bytes, {Duration from = Duration.zero}) async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> seek(Duration to) async {}
  @override
  Future<void> speed(double rate) async {}
  @override
  Future<void> dispose() => at.close();
}

void main() {
  final today = DateUtils.dateOnly(DateTime.now());
  DateTime at(int daysAgo, int hour, int minute) =>
      DateTime(today.year, today.month, today.day - daysAgo, hour, minute);

  const people = [
    MentionPerson(2, 'Ellis Ndegwa', 'ellis'),
    MentionPerson(3, 'Grace Otieno', 'grace'),
    MentionPerson(4, 'Bartholomew Kiprotich-Wainaina', 'bartholomew'),
    MentionPerson(5, 'Tori Achieng', 'tori'),
  ];
  final meta = ReportsMeta(
    today: today,
    myId: 1,
    myName: 'Amina Wanjiku',
    myDepartmentId: 1,
    scope: ReportScope.own,
    canAssign: true,
    mentionable: people,
    people: const [],
    departments: const [
      Department(
        id: 1,
        name: 'Applications',
        outputs: [
          OutputField('applications_submitted', 'Applications submitted'),
          OutputField('offers_received', 'Offers received'),
        ],
      ),
    ],
  );

  final given = ActivityReport(
    id: 1,
    userId: 1,
    userName: 'Amina Wanjiku',
    departmentId: 1,
    departmentName: 'Applications',
    description:
        'Prepare the University of Technology and Applied Sciences '
        'application for Brian Sample',
    details:
        'Brian wants the February intake. Please check the transcripts with '
        '@grace first, then fill in the form at '
        'https://www.example.org/apply/international/2027 and upload:\n'
        '• passport copy\n• both transcripts\n• the bank statement\n'
        'He is travelling on Friday, so call before 4 pm.',
    reference: 'Brian Sample',
    countries: const ['australia'],
    status: ReportStatus.waiting,
    blocker: 'The school hasn’t stamped the second transcript yet',
    urgency: TaskUrgency.urgent,
    dueDate: today.subtract(const Duration(days: 1)),
    dueMinute: 16 * 60,
    createdAt: at(3, 8, 30),
    assignedBy: 2,
    assignedByName: 'Ellis Ndegwa',
    reviewerId: 2,
    reviewerName: 'Ellis Ndegwa',
    helpers: [people[1], people[2]],
    fileCount: 3,
    paymentIds: const [11],
    checklist: const [
      CheckItem(id: 'a', text: 'Collect the passport copy', done: true),
      CheckItem(
        id: 'b',
        text:
            'Ask @grace to check that both transcripts are stamped and signed '
            'by the school before they are scanned',
      ),
      CheckItem(id: 'c', text: 'Bank statement', students: ['Brian Sample']),
      CheckItem(id: 'd', text: 'Pay the application fee'),
    ],
  );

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
    'user_name': user == 1
        ? 'Amina Wanjiku'
        : people.firstWhere((p) => p.id == user).fullName,
    'kind': kind,
    'body': body,
    'created_at': when.toUtc().toIso8601String(),
    'parent_id': null,
    'reactions': const <Object?>[],
    ...more,
  };

  Map<String, Object?> file(int id, String name, {int? ms}) => {
    'id': id,
    'report_id': 1,
    'name': name,
    'size': 655360,
    'mime': '',
    'user_id': 2,
    'user_name': 'Ellis Ndegwa',
    'created_at': at(1, 9, 0).toUtc().toIso8601String(),
    'voice_ms': ms,
    'wave': ms == null
        ? null
        : [for (var i = 0; i < 48; i++) 12 + (i * 37) % 88],
  };

  Map<String, Object?> liked(String emoji, List<int> ids) => {
    'emoji': emoji,
    'user_ids': ids,
    'names': [for (final _ in ids) ''],
  };

  List<Map<String, Object?>> busy() => [
    msg(20, 2, 'Grace Otieno', at(3, 8, 31), kind: 'helpers_added'),
    msg(
      21,
      2,
      'Morning @amina, this one is urgent. The university closes the February '
      'intake at the end of the week, so we need everything in by Thursday. '
      'Grace can help with the transcripts and Bartholomew knows the portal '
      'well if you get stuck on the second page.',
      at(3, 8, 40),
      more: {
        'reactions': [
          liked('👍', [1, 3, 4]),
          liked('❤️', [3]),
        ],
      },
    ),
    msg(22, 1, 'On it 👍', at(3, 8, 44)),
    msg(23, 1, 'I’ll call him now', at(3, 8, 44)),
    msg(24, 4, 'The portal is slow today', at(3, 9, 10)),
    msg(
      25,
      4,
      'https://www.example.org/apply/international/2027/february/'
      'undergraduate/form?step=2&language=en&country=kenya',
      at(3, 9, 11),
    ),
    msg(
      26,
      3,
      'All of the pages',
      at(2, 11, 2),
      more: {
        'files': [
          file(1, 'page 1.png'),
          file(2, 'page 2.png'),
          file(3, 'page 3.png'),
        ],
      },
    ),
    msg(
      27,
      3,
      '',
      at(2, 11, 4),
      more: {
        'files': [
          file(
            4,
            'Brian_Sample_academic_transcript_certified_copy_final_2.pdf',
          ),
        ],
      },
    ),
    msg(
      28,
      1,
      'Thank you! The second page isn’t stamped, can you ask the school?',
      at(2, 11, 20),
      more: {'parent_id': 27},
    ),
    msg(29, 2, 'Thu 24 Dec, 4:00 pm', at(2, 12, 0), kind: 'due_changed'),
    msg(
      30,
      1,
      '',
      at(1, 15, 10),
      more: {
        'files': [file(5, 'Voice message.m4a', ms: 74000)],
      },
    ),
    msg(
      31,
      3,
      '',
      at(1, 15, 30),
      more: {
        'files': [file(6, 'Voice message.m4a', ms: 9000)],
        'reactions': [
          liked('😂', [1]),
        ],
      },
    ),
    msg(32, 3, '', at(1, 15, 31), more: {'deleted': true, 'deleted_by': 3}),
    msg(33, 2, 'Any news? 🙏', at(0, 0, 1)),
    msg(
      34,
      1,
      'The school stamps it today. I’ll send it before lunch.',
      at(0, 0, 2),
      more: {'parent_id': 33},
    ),
  ];

  late FakeChat chat;
  late _Mic mic;
  late _Speaker speaker;
  late Uint8List photo;
  bool offline = false;

  setUpAll(() async {
    await loadShotFonts();
    if (captureShots) {
      final emoji = File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf');
      if (emoji.existsSync()) {
        await (FontLoader('Emoji')..addFont(
              Future.value(ByteData.sublistView(emoji.readAsBytesSync())),
            ))
            .load();
      }
    }
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..drawColor(const Color(0xFF8A7050), BlendMode.src)
      ..drawRect(
        const Rect.fromLTWH(60, 30, 180, 340),
        Paint()..color = const Color(0xFFFFFFFF),
      );
    final image = await recorder.endRecording().toImage(300, 400);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    photo = png!.buffer.asUint8List();
  });

  Finder key(String k) => find.byKey(ValueKey(k));

  Future<void> open(
    WidgetTester tester,
    ActivityReport task, {
    required Size size,
    double text = 1,
    Brightness brightness = Brightness.light,
    List<Map<String, Object?>>? messages,
    List<Map<String, Object?>> files = const [],
    bool talk = false,
    bool alone = false,
  }) async {
    offline = false;
    mic = _Mic();
    speaker = _Speaker();
    chat = FakeChat(messages ?? busy())
      ..people = [
        {'id': 1, 'name': 'Amina Wanjiku', 'upto': 34},
        for (final p in people.take(alone ? 0 : 3))
          {'id': p.id, 'name': p.fullName, 'upto': p.id == 4 ? 28 : 33},
      ];
    SharedPreferences.setMockInitialValues({});
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final base = buildAppTheme(brightness);
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(_Staff.new),
          accountsEnabledProvider.overrideWithValue(true),
          voiceRecorderProvider.overrideWithValue(() => mic),
          voicePlayerProvider.overrideWithValue(() => speaker),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              if (offline) throw TimeoutException('offline');
              if (FakeChat.isChat(name)) return chat.call(name, p!);
              if (name == 'report_files') return files;
              if (name == 'report_file_get') {
                return {'data': base64Encode(photo)};
              }
              return sampleReportCalls(name, p);
            }),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: base.copyWith(
            textTheme: base.textTheme.apply(
              fontFamilyFallback: const ['Emoji'],
            ),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showReportDetails(
                    context,
                    meta: meta,
                    report: task,
                    talk: talk,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    // Photos are read from their bytes.
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  // Laptop screens are 768 high; many are scaled to less.
  const laptop = Size(1366, 768);
  const small = Size(1093, 614);
  const phone = Size(360, 740);

  void step(
    String name,
    Future<void> Function(
      WidgetTester tester,
      Future<void> Function(String) shot,
    )
    walk,
  ) => testWidgets(
    'pictures: $name',
    // Laptops as Windows (mouse, scrollbars, Enter sends), the rest as
    // Android.
    variant: TargetPlatformVariant.only(
      name.contains('phone') || name.contains('tablet')
          ? TargetPlatform.android
          : TargetPlatform.windows,
    ),
    (tester) async {
      await walk(tester, (part) async {
        expect(tester.takeException(), isNull, reason: '$name, $part');
        if (!captureShots) return;
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/walk-$name-$part.png'),
        );
      });
      expect(tester.takeException(), isNull);
    },
  );

  final threeFiles = [
    file(41, 'Passport copy.pdf'),
    file(42, 'Brian_Sample_academic_transcript_certified_copy_final_2.pdf'),
    file(43, 'Bank statement.xlsx'),
  ];

  for (final (screen, size, brightness) in [
    ('laptop', laptop, Brightness.light),
    ('small-dark', small, Brightness.dark),
  ]) {
    step('given-$screen', (tester, shot) async {
      await open(
        tester,
        given,
        size: size,
        brightness: brightness,
        files: threeFiles,
      );
      await shot('1-opened');
      // A step with a student only says nothing about payments.
      expect(find.text('0 payments'), findsNothing);
      // The mouse on a step, and on a message.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await tester.ensureVisible(key('checklist-tick-b'));
      await tester.pumpAndSettle();
      await mouse.moveTo(tester.getCenter(key('checklist-tick-b')));
      await tester.pumpAndSettle();
      await shot('2-steps');
      await mouse.moveTo(tester.getCenter(key('message-34')));
      await tester.pumpAndSettle();
      await shot('3-over-message');
      await tester.drag(key('detail-main'), const Offset(0, -900));
      await tester.pumpAndSettle();
      await tester.drag(key('chat-list'), const Offset(0, 420));
      await tester.pumpAndSettle();
      await shot('4-further');
      await tester.drag(key('chat-list'), const Offset(0, 2400));
      await tester.pumpAndSettle();
      await shot('5-start');
      await tap(tester, 'detail-about-less');
      expect(find.text('Show more'), findsOne);
      await shot('6-less');
      await mouse.removePointer();
    });
  }

  step('given-phone', (tester, shot) async {
    await open(tester, given, size: phone, files: threeFiles);
    await shot('1-opened');
    await tester.drag(key('detail-main'), const Offset(0, -560));
    await tester.pumpAndSettle();
    await shot('2-lower');
    await tester.drag(key('detail-main'), const Offset(0, -900));
    await tester.pumpAndSettle();
    await shot('3-end');
    await openTalkTab(tester);
    await shot('4-talk');
    await tester.drag(key('chat-list'), const Offset(0, 520));
    await tester.pumpAndSettle();
    await shot('5-talk-up');
    await tester.drag(key('chat-list'), const Offset(0, 2400));
    await tester.pumpAndSettle();
    await shot('6-talk-start');
  });

  step('large-text-phone', (tester, shot) async {
    await open(tester, given, size: phone, text: 1.5, files: threeFiles);
    await shot('1-opened');
    await tester.drag(key('detail-main'), const Offset(0, -700));
    await tester.pumpAndSettle();
    await shot('2-lower');
    await openTalkTab(tester);
    await shot('3-talk');
  });

  step('own-laptop', (tester, shot) async {
    await open(
      tester,
      ActivityReport(
        id: 1,
        userId: 1,
        departmentId: 1,
        description: 'Call students',
        createdAt: at(0, 0, 1),
      ),
      size: laptop,
      messages: [],
      alone: true,
    );
    await shot('1-new');
    await openTaskRow(tester, 'helpers');
    await shot('2-helpers');
    await openTaskRow(tester, 'reviewer');
    await shot('3-reviewer');
    await openTaskRow(tester, 'countries');
    await shot('4-country');
    await tap(tester, 'detail-row-countries');
    await tester.ensureVisible(key('detail-status-blocked'));
    await tester.pumpAndSettle();
    await tap(tester, 'detail-status-blocked');
    await shot('5-blocked');
  });

  step('states-laptop', (tester, shot) async {
    final back = ActivityReport(
      id: 1,
      userId: 1,
      userName: 'Amina Wanjiku',
      departmentId: 1,
      departmentName: 'Applications',
      description: given.description,
      reference: given.reference,
      createdAt: given.createdAt,
      dueDate: today,
      checklist: given.checklist,
      reviewerId: 2,
      reviewerName: 'Ellis Ndegwa',
      review: ReviewState.returned,
      reviewedBy: 2,
      reviewedByName: 'Ellis Ndegwa',
      reviewedAt: at(0, 0, 5),
      status: ReportStatus.inProgress,
      lastReviewNote:
          'The passport expiry date is missing on page 2, and @grace says '
          'the second transcript still isn’t stamped.',
    );
    await open(tester, back, size: laptop);
    await shot('1-returned');
    await open(
      tester,
      given.copyWith(
        review: ReviewState.submitted,
        submittedAt: DateTime.now(),
        status: ReportStatus.done,
      ),
      size: laptop,
    );
    await shot('2-in-review');
  });

  step('others-laptop', (tester, shot) async {
    ActivityReport theirs({required bool reviewing}) => ActivityReport(
      id: 1,
      userId: 4,
      userName: 'Bartholomew Kiprotich-Wainaina',
      departmentId: 1,
      departmentName: 'Applications',
      description: 'Send the offer letters',
      details: 'All of this week’s.',
      createdAt: at(2, 9, 0),
      dueDate: today,
      status: reviewing ? ReportStatus.done : ReportStatus.inProgress,
      review: reviewing ? ReviewState.submitted : ReviewState.none,
      submittedAt: reviewing ? DateTime.now() : null,
      outputs: const {'offers_received': 3},
      reviewerId: 1,
      reviewerName: 'Amina Wanjiku',
      checklist: const [CheckItem(id: 'a', text: 'Print them', done: true)],
    );
    await open(tester, theirs(reviewing: true), size: laptop);
    await shot('1-review');
    await tap(tester, 'return-report');
    await shot('2-return');
    await open(
      tester,
      theirs(reviewing: false).copyWith(
        helpers: const [MentionPerson(1, 'Amina Wanjiku', 'amina')],
        reviewerId: 2,
        reviewerName: 'Ellis Ndegwa',
      ),
      size: laptop,
    );
    await shot('3-helping');
  });

  for (final (screen, size, brightness) in [
    ('laptop', laptop, Brightness.light),
    ('phone-dark', phone, Brightness.dark),
  ]) {
    step('writing-$screen', (tester, shot) async {
      await open(tester, given, size: size, brightness: brightness, talk: true);
      final box = key('comment-field');
      await tester.enterText(box, '@');
      await tester.pumpAndSettle();
      await shot('1-tag');
      await tester.enterText(
        box,
        'Good morning, I have called the school twice today and they say the '
        'stamp will be ready at eleven. I will go there myself, scan both '
        'pages and send them here.\n\nThen I only need the bank statement.',
      );
      await tester.pumpAndSettle();
      await shot('2-long');
      await tester.enterText(box, 'Here they are');
      final composer = tester.state<ChatComposerState>(
        find.byType(ChatComposer),
      );
      await composer.addFiles([
        ('page 1.png', photo),
        ('Brian_Sample_academic_transcript_certified.pdf', Uint8List(2000)),
        ('setup.exe', Uint8List(10)),
      ]);
      await tester.pumpAndSettle();
      await shot('3-files');
      chat.typing = [
        {'id': 3, 'name': 'Grace Otieno'},
      ];
      await tester.pump(ChatController.every);
      await tester.pump();
      expect(
        find.textContaining('Grace is typing…', findRichText: true),
        findsOne,
      );
      await shot('4-typing');
      offline = true;
      await tap(tester, 'comment-send');
      await shot('5-not-sent');
      offline = false;
      await tester.tap(key('outgoing-again'));
      await tester.pumpAndSettle();
      await shot('6-sent');
      await tap(tester, 'chat-record');
      for (var i = 0; i < 60; i++) {
        mic.hear(.15 + (i * 37 % 80) / 100);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await shot('7-recording');
      await tap(tester, 'chat-record-cancel');
      await openMessageMenu(tester, 34);
      await shot('8-menu');
      await tap(tester, 'chat-edit-34');
      await shot('9-changing');
      await tap(tester, 'chat-edit-cancel');
      await openMessageMenu(tester, 34);
      await tap(tester, 'chat-forward-34');
      await shot('a-forward');
    });
  }

  step('own-phone', (tester, shot) async {
    await open(
      tester,
      ActivityReport(
        id: 1,
        userId: 1,
        departmentId: 1,
        description: 'Call students',
        createdAt: at(0, 0, 1),
        dueDate: today,
      ),
      size: phone,
      messages: [],
      alone: true,
    );
    await shot('1-opened');
    await tester.drag(key('detail-main'), const Offset(0, -420));
    await tester.pumpAndSettle();
    await shot('2-lower');
    await openTalkTab(tester);
    await shot('3-talk');
  });

  step('given-tablet', (tester, shot) async {
    await open(
      tester,
      given,
      size: const Size(720, 1152),
      text: 1.15,
      brightness: Brightness.dark,
      files: threeFiles,
    );
    await shot('1-opened');
    await tester.drag(key('detail-main'), const Offset(0, -900));
    await tester.pumpAndSettle();
    await shot('2-lower');
    await openTalkTab(tester);
    await shot('3-talk');
  });

  step('big-screen', (tester, shot) async {
    const size = Size(1920, 1080);
    await open(tester, given, size: size, files: threeFiles);
    await shot('1-opened');
    // In the middle, with the page showing all around it.
    final window = tester.getRect(key('task-window'));
    expect(window.center.dx, size.width / 2);
    expect(window.center.dy, size.height / 2);
    expect(window.width, lessThan(size.width - 200));
    // Pressed beside it, it closes.
    await tester.tapAt(const Offset(40, 500));
    await tester.pumpAndSettle();
    expect(key('task-window'), findsNothing);
  });

  testWidgets('a keyboard on a tablet never covers the message box', (
    tester,
  ) async {
    await open(tester, given, size: const Size(720, 1152), talk: true);
    tester.view.viewInsets = const FakeViewPadding(bottom: 420);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(key('comment-field')).bottom,
      lessThanOrEqualTo(1152 - 420),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('long details over the conversation can be made short', (
    tester,
  ) async {
    double talk() => tester.getSize(key('chat-list')).height;
    await open(tester, given, size: laptop);
    final before = talk();
    await tap(tester, 'detail-about-less');
    expect(talk(), greaterThan(before + 80));
    // The next task opens as it was left.
    await tap(tester, 'detail-close');
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Show more'), findsOne);
    await tap(tester, 'detail-about-less');
    expect(talk(), before);

    // Short ones, and those on a phone (not over the conversation), don't
    // offer it.
    await open(
      tester,
      given.copyWith(description: 'Call Brian', details: 'Today.'),
      size: laptop,
    );
    expect(key('detail-about-less'), findsNothing);
    expect(find.text('Only Ellis can edit'), findsOne);
    await open(tester, given, size: phone);
    expect(key('detail-about-less'), findsNothing);
  });

  testWidgets('a web address in the details opens', (tester) async {
    await open(tester, given, size: laptop);
    final words = tester.widget<SelectableText>(
      find.descendant(
        of: key('detail-details-text'),
        matching: find.byType(SelectableText),
      ),
    );
    var links = 0;
    words.textSpan!.visitChildren((s) {
      if (s is TextSpan && s.recognizer != null) {
        links++;
        expect(s.text, 'https://www.example.org/apply/international/2027');
      }
      return true;
    });
    expect(links, 1);
  });

  step('playing-laptop', (tester, shot) async {
    await open(tester, given, size: laptop);
    await tester.dragUntilVisible(
      key('voice-play-5'),
      key('chat-list'),
      const Offset(0, 80),
    );
    await tester.pumpAndSettle();
    await tester.tap(key('voice-play-5'));
    await tester.pumpAndSettle();
    speaker.at.add(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    await shot('1-voice');
  });

  step('offline-laptop', (tester, shot) async {
    await open(tester, given, size: laptop);
    await tap(tester, 'detail-close');
    await open(tester, given, size: laptop, messages: []);
    offline = true;
    await tester.enterText(key('comment-field'), 'I’m on the bus');
    await tester.pump();
    await tap(tester, 'comment-send');
    await shot('1-waiting');
  });
}
