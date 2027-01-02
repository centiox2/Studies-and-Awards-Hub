// How smoothly the real app (profile build) draws with thousands of records:
// 5,000 applications, 10,000 payments, 5,000 students, 1,000 tasks, a table
// of 5,000 × 32, chats of 2,000 messages, 300 articles, 300 to-dos, 300
// notifications and a 60-page document. Every page is opened, scrolled with
// the wheel, searched and changed, and each picture drawn is timed: how long
// it took on the thread that builds and on the one that paints, and how many
// came too late for a screen of 60 pictures a second. Run on GitHub
// (.github/workflows/perf.yml, 'frames'); nothing online.
import 'dart:async';
import 'dart:developer' as developer;
import 'dart:isolate';
import 'dart:math' as math;

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/daily_reports/notifications_sheet.dart';
import 'package:client_tracker/screens/quick_search/quick_search_dialog.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/services/memory_saver.dart';
import 'package:client_tracker/services/news_service.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/cloud_sync.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:client_tracker/widgets/drifting_drawings.dart';
import 'package:client_tracker/widgets/pdf_pages.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vm_service/vm_service.dart' hide Isolate, Stack;
import 'package:vm_service/vm_service_io.dart';

import '../test/app_fixtures.dart';
import '../test/inbox_fake.dart';
import '../test/perf/perf_data.dart';
import '../test/test_helpers.dart';

/// Chats with 2,000 messages each, by made-up people.
FakeInbox _longChats() {
  final inbox = FakeInbox();
  for (var chat = 1; chat <= 60; chat++) {
    final long = chat == 1;
    inbox.add(
      chat,
      name: 'Group $chat',
      people: [1, 2, 3, 4],
      messages: [
        for (var i = 0; i < (long ? 2000 : 3); i++)
          inbox.message(
            chat * 10000 + i,
            i % 4 + 1,
            i % 7 == 0
                ? 'The college wrote back about number $i. They need the '
                      'passport copy, the transcripts and the bank statement '
                      'before Friday, and the client is asked to call first.'
                : 'Done with number $i 👍',
            (long ? 2000 - i : 3 - i) * 9 + chat,
          ),
      ],
    );
  }
  return inbox;
}

Map<String, Object?> _article(int i) => {
  'id': i,
  'title': 'Article $i about student visas and what changes this year',
  'summary':
      'Summary of article $i: who it is for, from when, and what a client '
      'has to bring.',
  'url': 'https://example.com/$i',
  'published_at': DateTime.utc(
    2026,
    12,
    20,
  ).subtract(Duration(hours: i)).toIso8601String(),
  'source': 'Made-up news',
  'source_kind': 'official',
  'source_id': 1,
  'language': 'en',
  'country': 'uk',
  'categories': ['student_visas'],
  'student_visa': true,
};

Future<Object?> _news(String name, [Map<String, Object?>? p]) async {
  if (name == 'news_highlights') {
    return [for (var i = 1; i < 5; i++) _article(i)];
  }
  if (name == 'news_bookmark') return null;
  if (name != 'news_list') throw Exception('offline');
  final from = ((p?['p_before_id'] as int?) ?? 0) + 1;
  return {
    'items': [for (var i = from; i < from + 30; i++) _article(i)],
    'more': from + 30 < 300,
  };
}

Future<Object?> _reports(String name, [Map<String, Object?>? p]) async {
  if (name != 'report_notifications') return sampleReportCalls(name, p);
  final now = DateTime.now().toUtc();
  return [
    for (var i = 300; i > 0; i--)
      {
        'id': i,
        'kind': const ['assigned', 'returned', 'approved', 'comment'][i % 4],
        'created_at': now
            .subtract(Duration(minutes: (300 - i) * 47))
            .toIso8601String(),
        'report_id': 1000 + i,
        'body': 'Add the passport expiry date',
        'read': i < 280,
        'actor_name': 'Ellis',
        'task': 'Follow up student $i about their documents',
      },
  ];
}

Future<Object?> _students(String name, [Map<String, Object?>? p]) async =>
    name == 'students_read' ? studentsAnswer(5000) : throw Exception('offline');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('frames', (tester) async {
    // (Without this what is typed goes nowhere in a real window.)
    tester.testTextInput.register();
    SharedPreferences.setMockInitialValues({});
    final db = openInMemoryDatabase();
    seedBigOffice(db, applications: 5000, payments: 10000);
    const window = Size(1440, 1000);
    await tester.binding.setSurfaceSize(window);
    GraphicsCache.enabled = true;
    GraphicsCache.inUse();
    DriftingDrawings.moves = true;

    final info = await developer.Service.getInfo();
    final vm = await vmServiceConnectUri('${info.serverWebSocketUri}');
    final isolate = developer.Service.getIsolateId(Isolate.current);

    /// How far the wheel last moved the page.
    double? moved;
    var timings = <FrameTiming>[];
    SchedulerBinding.instance.addTimingsCallback((t) => timings.addAll(t));
    final report = <String, Object?>{};

    /// Our own functions most of the time went to, with how long.
    Future<List<String>> busiest(int from, int to) async {
      final samples = await vm.getCpuSamples(isolate!, from, to - from);
      final period = (samples.samplePeriod ?? 1000) / 1000;
      bool ours(ProfileFunction f) {
        final url = f.resolvedUrl ?? '';
        return !url.contains('sdk') && url.contains('client_tracker/') ||
            !url.contains('sdk') &&
                url.contains('/lib/') &&
                !url.contains('/packages/') &&
                !url.toLowerCase().contains('pub') &&
                !url.startsWith('dart:') &&
                !url.startsWith('package:');
      }

      final sorted = [
        for (final f in samples.functions ?? const <ProfileFunction>[])
          if (ours(f) && (f.inclusiveTicks ?? 0) > 0) f,
      ]..sort((a, b) => b.inclusiveTicks!.compareTo(a.inclusiveTicks!));
      return [
        for (final f in sorted.take(12))
          if (f.function case final FuncRef fn)
            '${fn.owner is ClassRef ? '${(fn.owner as ClassRef).name}.' : ''}'
                '${fn.name} (${(f.resolvedUrl ?? '').split('/').last}:'
                '${fn.location?.line}) '
                '${(f.inclusiveTicks! * period).round()} ms',
      ];
    }

    Future<void> rest([int ms = 700]) =>
        tester.pump(Duration(milliseconds: ms));

    /// Times every picture drawn while [work] goes on. [once]: it is one
    /// thing, and how soon the first picture after it was ready counts.
    Future<void> watch(
      String name,
      FutureOr<void> Function() work, {
      bool once = false,
    }) async {
      await rest(300);
      timings = [];
      moved = null;
      final from = (await vm.getVMTimelineMicros()).timestamp!;
      final clock = Stopwatch()..start();
      double? answered;
      if (once) {
        SchedulerBinding.instance.scheduleFrame();
        unawaited(
          SchedulerBinding.instance.endOfFrame.then(
            (_) => answered = clock.elapsedMicroseconds / 1000,
          ),
        );
      }
      await work();
      await rest();
      final to = (await vm.getVMTimelineMicros()).timestamp!;
      // The engine hands the timings over in lots.
      await rest(200);
      final drawn = timings;
      List<double> ms(Duration Function(FrameTiming) of) =>
          [for (final t in drawn) of(t).inMicroseconds / 1000]..sort();
      double at(List<double> of, double part) =>
          of.isEmpty ? 0 : of[((of.length - 1) * part).round()];
      final build = ms((t) => t.buildDuration);
      final paint = ms((t) => t.rasterDuration);
      const room = 1000 / 60;
      report[name] = {
        'frames': drawn.length,
        'build': [at(build, .5), at(build, .9), at(build, 1)],
        'paint': [at(paint, .5), at(paint, .9), at(paint, 1)],
        'late build': build.where((t) => t > room).length,
        'late paint': paint.where((t) => t > room).length,
        // Pictures the screen should have shown and couldn't.
        'missed': [
          for (final t in drawn)
            math.max(
              0,
              (math.max(
                            t.buildDuration.inMicroseconds,
                            t.rasterDuration.inMicroseconds,
                          ) /
                          1000 /
                          room)
                      .ceil() -
                  1,
            ),
        ].fold<int>(0, (a, b) => a + b),
        'answer': ?answered,
        'moved': ?moved,
        'busiest': await busiest(from, to),
      };
    }

    final mouse = TestPointer(1, PointerDeviceKind.mouse);

    /// Turns the wheel over the middle of the page, a notch a picture.
    /// (Says so when nothing moved: a page that fits, or a broken test.)
    Future<void> wheel({
      int notches = 60,
      double by = 120,
      Offset? over,
    }) async {
      await tester.sendEventToBinding(
        mouse.hover(over ?? window.center(Offset.zero)),
      );
      final pages = {
        for (final s in tester.stateList<ScrollableState>(
          find.byType(Scrollable),
        ))
          if (s.position.hasPixels) s.position: s.position.pixels,
      };
      for (var i = 0; i < notches; i++) {
        await tester.sendEventToBinding(mouse.scroll(Offset(0, by)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      moved = pages.entries.fold<double>(
        0,
        (most, e) => e.key.hasPixels
            ? math.max(most, (e.key.pixels - e.value).abs())
            : most,
      );
    }

    final skipped = <String>[];
    Future<void> type(Finder field, String words) async {
      for (var i = 1; i <= words.length; i++) {
        await tester.enterText(field, words.substring(0, i));
        await tester.pump(const Duration(milliseconds: 80));
      }
      final box = find.descendant(
        of: field,
        matching: find.byType(EditableText),
      );
      final now = tester.widget<EditableText>(box.first).controller.text;
      if (now != words) skipped.add('typed "$words", it says "$now"');
    }

    /// [then] when [what] is on the page; otherwise it is said in the report.
    Future<void> having(
      String name,
      Finder what,
      Future<void> Function(Finder) then,
    ) async {
      if (what.evaluate().isEmpty) {
        skipped.add(name);
        return;
      }
      await then(what.first);
    }

    final inbox = _longChats();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.start)),
          accountsEnabledProvider.overrideWithValue(true),
          currentUserProvider.overrideWith(PerfPerson.new),
          inboxServiceProvider.overrideWithValue(InboxService(inbox.call)),
          studentsProvider.overrideWithValue(StudentsService(_students)),
          newsServiceProvider.overrideWithValue(NewsService(_news)),
          gridServiceProvider.overrideWithValue(
            GridService((name, [p]) => tableCalls(5000, name, p)),
          ),
          reportViewProvider.overrideWithValue(bigReportsStart(tasks: 1000)),
          dailyReportsProvider.overrideWithValue(DailyReportsService(_reports)),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await rest(3000);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    );
    final todos = container.read(todoListProvider.notifier);
    todos.addLines([for (var i = 0; i < 300; i++) 'Call client number $i']);
    await rest();
    final nav = container.read(navTabProvider.notifier);

    // Every page: opened, opened again, scrolled, and something changed.
    for (final tab in container.read(availableAppTabsProvider)) {
      nav.set(AppTab.start);
      await rest();
      final page = tab.name;
      if (tab != AppTab.start) {
        await watch('$page: opened', () => nav.set(tab), once: true);
        nav.set(AppTab.start);
        await rest();
        await watch('$page: opened again', () => nav.set(tab), once: true);
      }
      await rest(1500);
      await watch('$page: scrolled', wheel);
      await watch('$page: one thing changed', () {
        container.read(dataVersionProvider.notifier).bump();
      }, once: true);
      await wheel(notches: 20, by: -2000);
    }

    // The long lists, all of each.
    nav.set(AppTab.applications);
    await rest(1500);
    await having('applications list', find.text('All applications'), (
      tab,
    ) async {
      await watch(
        'applications list: opened',
        () => tester.tap(tab),
        once: true,
      );
      await watch('applications list: scrolled', wheel);
      await wheel(notches: 20, by: -4000);
      await having(
        'applications list: searched',
        find.byKey(const ValueKey('applications-search')),
        (f) =>
            watch('applications list: searched', () => type(f, 'student 4999')),
      );
      await having(
        'applications list: search',
        find.byKey(const ValueKey('applications-search')),
        (f) => tester.enterText(f, ''),
      );
      await rest();
    });
    await having('applications table', find.text('Table'), (tab) async {
      await watch(
        'applications table: opened',
        () => tester.tap(tab),
        once: true,
      );
      await watch('applications table: scrolled', wheel);
    });

    nav.set(AppTab.revenue);
    await rest(1500);
    await having('payments', find.text('All transactions'), (tab) async {
      await watch('payments: opened', () => tester.tap(tab), once: true);
      await watch('payments: scrolled', wheel);
      await wheel(notches: 20, by: -4000);
      await having(
        'payments: searched',
        find.byKey(const ValueKey('all-revenue-search')),
        (f) => watch('payments: searched', () => type(f, 'client 9999')),
      );
    });
    await having('revenue insights', find.text('Insights'), (tab) async {
      await watch(
        'revenue insights: opened',
        () => tester.tap(tab),
        once: true,
      );
      await watch('revenue insights: scrolled', wheel);
    });

    nav.set(AppTab.students);
    await rest(1500);
    await having(
      'students: searched',
      find.byKey(const ValueKey('students-search')),
      (f) async {
        await watch('students: searched', () => type(f, 'client qz'));
        await tester.enterText(f, '');
        await rest();
      },
    );

    nav.set(AppTab.dailyReports);
    await rest(1500);
    for (final column in ['toDo', 'review', 'approved']) {
      final more = find.byKey(ValueKey('board-more-$column'));
      if (more.evaluate().isEmpty) {
        skipped.add('tasks: all of $column');
        continue;
      }
      await tester.ensureVisible(more.first);
      await rest();
      await watch(
        'tasks: all of $column shown',
        () => tester.tap(more.first),
        once: true,
      );
      await watch('tasks: scrolled, all of $column shown', wheel);
      await watch('tasks: one thing changed, all of $column shown', () {
        container.read(dataVersionProvider.notifier).bump();
      }, once: true);
      await wheel(notches: 20, by: -4000);
      break;
    }

    nav.set(AppTab.inbox);
    await rest(1500);
    await having('chat', find.byKey(const ValueKey('inbox-chat-1')), (
      row,
    ) async {
      await watch('chat of 2,000: opened', () => tester.tap(row), once: true);
      final pane = window.center(const Offset(250, 0));
      await watch('chat of 2,000: scrolled', () => wheel(by: -120, over: pane));
      await watch('chat of 2,000: a message comes', () async {
        for (var i = 0; i < 5; i++) {
          (inbox.chats[1]!['messages']! as List).add(
            inbox.message(19000 + i, 2, 'One more, number $i', 0),
          );
          container.read(inboxRingProvider.notifier).ring();
          await tester.pump(const Duration(milliseconds: 150));
        }
      });
    });

    nav.set(AppTab.news);
    await rest(1500);
    await having('news list', find.text('Latest'), (tab) async {
      await tester.tap(tab);
      await rest(1500);
      for (var i = 0; i < 9; i++) {
        await container.read(newsFeedProvider.notifier).loadMore();
        await rest(200);
      }
      await watch('news, 300 articles: scrolled', () => wheel(notches: 90));
      await watch('news, 300 articles: saved one', () async {
        final feed = container.read(newsFeedProvider).value!;
        await container
            .read(newsFeedProvider.notifier)
            .setSaved(feed.items.first, true);
      }, once: true);
    });

    // The table by itself: both ways, picking cells, searching.
    nav.set(AppTab.tables);
    await rest(3000);
    await watch('table of 5,000: scrolled across', () async {
      await tester.sendEventToBinding(mouse.hover(window.center(Offset.zero)));
      for (var i = 0; i < 50; i++) {
        await tester.sendEventToBinding(mouse.scroll(const Offset(90, 0)));
        await tester.pump(const Duration(milliseconds: 16));
      }
    });
    await watch('table of 5,000: cells picked', () async {
      final middle = window.center(const Offset(100, 0));
      for (var i = 0; i < 20; i++) {
        await tester.tapAt(middle + Offset(i % 3 * 200 - 200, i % 7 * 36));
        await tester.pump(const Duration(milliseconds: 32));
      }
    });
    await having(
      'table: searched',
      find.byKey(const ValueKey('grid-search-open')),
      (open) async {
        await tester.tap(open);
        await rest();
        await having(
          'table: searched',
          find.byKey(const ValueKey('grid-search')),
          (f) => watch('table of 5,000: searched', () => type(f, 'words 4999')),
        );
      },
    );

    // Windows over the page.
    nav.set(AppTab.start);
    await rest();
    final context = tester.element(find.byType(Scaffold).first);
    await watch(
      'quick search: opened',
      () => unawaited(showQuickSearch(context)),
      once: true,
    );
    await having(
      'quick search',
      find.byKey(const ValueKey('quick-search-field')),
      (f) async {
        await watch('quick search: searched', () => type(f, 'student 49'));
        Navigator.of(tester.element(f)).pop();
        await rest();
      },
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            accountsEnabledProvider.overrideWithValue(true),
            currentUserProvider.overrideWith(PerfPerson.new),
            dailyReportsProvider.overrideWithValue(
              DailyReportsService(_reports),
            ),
          ],
        ),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showReportNotifications(context, ref),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await rest();
    await watch(
      '300 notifications: opened',
      () => tester.tap(find.text('Open')),
      once: true,
    );
    await having(
      'notifications: scrolled',
      find.byKey(const ValueKey('notifications-scroll')),
      (list) => watch(
        '300 notifications: scrolled',
        () => wheel(over: tester.getCenter(list)),
      ),
    );

    // A document of 60 pages.
    final paper = pw.Document();
    for (var i = 0; i < 60; i++) {
      paper.addPage(
        pw.Page(
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              for (var line = 0; line < 40; line++)
                pw.Text('Page $i, line $line of a made-up document'),
            ],
          ),
        ),
      );
    }
    final bytes = await paper.save();
    await watch('document of 60 pages: opened', () async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: PdfPages(bytes: bytes, empty: const SizedBox()),
          ),
        ),
      );
      await rest(1500);
    });
    await watch('document of 60 pages: scrolled', () => wheel(notches: 90));

    report['skipped'] = skipped;
    binding.reportData = report;
    await vm.dispose();
    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 14)));
}
