// How high the real app's memory (profile build) jumps for a moment as pages
// open and scroll, in a window as big as the computer allows: a sharp screen
// is where that shows (memory_test.dart looks at what stays). Run on GitHub
// (.github/workflows/perf.yml, 'peaks'); there the graphics memory is the
// app's own, as it is on a laptop without a graphics card of its own.
import 'dart:io';
import 'dart:isolate';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/screens/tools/tools_view.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/services/memory_saver.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/app_fixtures.dart';
import '../test/perf/perf_data.dart';
import '../test/test_helpers.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('peaks', semanticsEnabled: false, (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = openInMemoryDatabase();
    seedBigOffice(db);
    final resized = await Process.run('powershell', [
      '-NoProfile',
      '-File',
      '${Directory.current.path}/tool/big_window.ps1',
      '$pid',
    ]);
    await Future<void>.delayed(const Duration(seconds: 1));
    final size = tester.view.physicalSize;
    // As sharp as the laptops the office has.
    if (size.width > 2400) tester.view.devicePixelRatio = 2;
    final lines = <String>[
      'Window: ${size.width.round()}×${size.height.round()} dots '
              '(${tester.view.devicePixelRatio}×). ${resized.stdout}'
              '${resized.stderr}'
          .trim(),
      '',
      '| step | before | highest | jump | after |',
      '|---|---|---|---|---|',
    ];
    GraphicsCache.enabled = true;
    GraphicsCache.inUse();
    final watch = await _Watch.start();
    var jumps = 0, most = 0;

    Future<void> settle(int ms) async {
      final end = DateTime.now().add(Duration(milliseconds: ms));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    Future<void> step(String name, Future<void> Function() act) async {
      final before = ProcessInfo.currentRss >> 20;
      await watch.reset();
      await act();
      final high = await watch.reset();
      final after = ProcessInfo.currentRss >> 20;
      jumps += high - before;
      if (high > most) most = high;
      lines.add('| $name | $before | $high | ${high - before} | $after |');
    }

    await step('first page', () async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            adminSessionProvider.overrideWith(SignedInSession.new),
            navTabProvider.overrideWith(() => InitialTab(AppTab.start)),
            accountsEnabledProvider.overrideWithValue(true),
            currentUserProvider.overrideWith(PerfPerson.new),
            inboxServiceProvider.overrideWithValue(perfInbox),
            reportViewProvider.overrideWithValue(bigReportsStart()),
            gridServiceProvider.overrideWithValue(GridService(bigTableCalls)),
            dailyReportsProvider.overrideWithValue(
              DailyReportsService((name, [p]) async {
                return sampleReportCalls(name, p);
              }),
            ),
          ],
          child: const ClientTrackerApp(),
        ),
      );
      await settle(1500);
    });
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    );
    final nav = container.read(navTabProvider.notifier);
    for (final round in [1, 2]) {
      for (final tab in AppTab.values) {
        await step('$round ${tab.name}', () async {
          nav.set(tab);
          await settle(700);
        });
        final scroller = find.byType(Scrollable).hitTestable();
        if (round == 2 && scroller.evaluate().isNotEmpty) {
          await step('$round ${tab.name}, scrolled', () async {
            for (var i = 0; i < 8; i++) {
              await tester.drag(
                scroller.first,
                const Offset(0, -250),
                warnIfMissed: false,
              );
              await settle(40);
            }
            await settle(200);
          });
        }
      }
    }
    nav.set(AppTab.converter);
    await settle(700);
    for (final view in [
      ToolsView.currencies,
      ToolsView.converter,
      ToolsView.currencies,
    ]) {
      await step('tools ${view.name}', () async {
        container.read(toolsViewProvider.notifier).open(view);
        await settle(700);
      });
    }
    nav.set(AppTab.start);
    await step('left alone', () => settle(4000));
    // What the app costs with Home open and nobody touching it: just after
    // it opened (its drawings may move), and when that has come to rest.
    Future<double> used() async {
      final said = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        '(Get-Process -Id $pid).TotalProcessorTime.TotalMilliseconds',
      ]);
      return double.tryParse('${said.stdout}'.trim()) ?? 0;
    }

    var frames = 0;
    binding.addPersistentFrameCallback((_) => frames++);
    // What is still moving, by name: that is what costs.
    String moving() {
      final found = <String>{};
      void look(Element e) {
        final w = e.widget;
        if (w is AnimatedWidget &&
            w.listenable is Animation &&
            (w.listenable as Animation<Object?>).isAnimating &&
            TickerMode.valuesOf(e).enabled) {
          final over = <String>[];
          e.visitAncestorElements((a) {
            final name = '${a.widget.runtimeType}';
            if (!name.startsWith('_') || over.isEmpty) over.add(name);
            return over.length < 14;
          });
          found.add('${w.runtimeType} in ${over.join(' < ')}');
        }
        e.visitChildren(look);
      }

      look(binding.rootElement!);
      return found.isEmpty ? 'nothing' : found.take(6).join('; ');
    }

    Future<String> busy() async {
      final drawn = frames;
      final from = await used();
      final clock = Stopwatch()..start();
      await Future<void>.delayed(const Duration(seconds: 8));
      final to = await used();
      final share = (to - from) / clock.elapsedMilliseconds * 100;
      return '${share.round()}% of one processor core, '
          '${((frames - drawn) * 1000 / clock.elapsedMilliseconds).round()} '
          'frames a second, moving: ${moving()}';
    }

    nav.set(AppTab.todo);
    await settle(700);
    nav.set(AppTab.start);
    await settle(700);
    final opened = await busy();
    await Future<void>.delayed(const Duration(seconds: 20));
    final rested = await busy();
    lines
      ..add('')
      ..add('Jumps added up: $jumps MB. Highest: $most MB.')
      ..add('')
      ..add('Home left open, at first: $opened. Once at rest: $rested.');
    (binding.reportData ??= {})['memory'] = lines;
    watch.stop();
    await tester.pumpWidget(const SizedBox());
    db.close();
  });
}

/// Looks at the memory every 3 ms from beside the app, also while a frame
/// is being drawn.
class _Watch {
  _Watch(this._isolate, this._ask);

  final Isolate _isolate;
  final SendPort _ask;

  static Future<_Watch> start() async {
    final ready = ReceivePort();
    final isolate = await Isolate.spawn(_look, ready.sendPort);
    return _Watch(isolate, await ready.first as SendPort);
  }

  static void _look(SendPort ready) async {
    final asked = ReceivePort();
    var high = 0;
    asked.listen((to) {
      (to as SendPort).send(high);
      high = 0;
    });
    ready.send(asked.sendPort);
    while (true) {
      final now = ProcessInfo.currentRss >> 20;
      if (now > high) high = now;
      await Future<void>.delayed(const Duration(milliseconds: 3));
    }
  }

  /// The highest since the last time, in MB.
  Future<int> reset() async {
    final answer = ReceivePort();
    _ask.send(answer.sendPort);
    return await answer.first as int;
  }

  void stop() => _isolate.kill(priority: Isolate.immediate);
}
