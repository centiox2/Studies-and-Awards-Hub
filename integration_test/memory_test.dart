// What memory the real app (profile build) takes with a big office's worth
// of pretend data: page after page, round after round, then left alone and
// put away. No timelines are taken (they fill the memory themselves). Run
// on GitHub (.github/workflows/perf.yml, 'memory'):
//   flutter drive --profile -d windows \
//     --driver test_driver/memory_driver.dart \
//     --target integration_test/memory_test.dart
import 'dart:developer';
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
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
import 'package:vm_service/vm_service.dart' show VmService;
import 'package:vm_service/vm_service_io.dart';

import '../test/app_fixtures.dart';
import '../test/perf/perf_data.dart';
import '../test/test_helpers.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('memory', semanticsEnabled: false, (tester) async {
    final lines = <String>[
      '| step | in RAM | Dart: used | Dart: held | outside Dart, counted | '
          'pictures |',
      '|---|---|---|---|---|---|',
    ];
    final (vm, isolate) = await _service();
    int mb(num? bytes) => (bytes ?? 0) ~/ (1 << 20);

    Future<void> weigh(String step, {bool gc = false}) async {
      if (gc) await vm.getAllocationProfile(isolate, gc: true);
      final m = await vm.getMemoryUsage(isolate);
      lines.add(
        '| $step | ${mb(ProcessInfo.currentRss)} | ${mb(m.heapUsage)} | '
        '${mb(m.heapCapacity)} | ${mb(m.externalUsage)} | '
        '${mb(PaintingBinding.instance.imageCache.currentSizeBytes)} |',
      );
    }

    /// What takes the most of Dart's memory now.
    Future<void> what(String when) async {
      final p = await vm.getAllocationProfile(isolate, gc: true);
      final all = [...?p.members]
        ..sort((a, b) => (b.bytesCurrent ?? 0).compareTo(a.bytesCurrent ?? 0));
      lines
        ..add('')
        ..add('Most of Dart’s memory $when:')
        ..add(
          [
            for (final c in all.take(30))
              '${c.classRef?.name} ${(c.bytesCurrent ?? 0) >> 10} KB '
                  '(${c.instancesCurrent})',
          ].join(', '),
        )
        ..add('');
    }

    SharedPreferences.setMockInitialValues({});
    final db = openInMemoryDatabase();
    seedBigOffice(db);
    await tester.binding.setSurfaceSize(const Size(1440, 1000));
    // As main() does on Windows.
    GraphicsCache.enabled = true;
    GraphicsCache.inUse();
    await weigh('before the app');

    Future<void> settle([int frames = 40]) async {
      for (var i = 0; i < frames; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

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
    await settle();
    await weigh('first page');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    );
    final nav = container.read(navTabProvider.notifier);
    for (var round = 1; round <= 6; round++) {
      for (final tab in AppTab.values) {
        nav.set(tab);
        await settle(20);
        if (round == 1) await weigh('open ${tab.name}');
      }
      await weigh('round $round');
      await weigh('round $round, tidied', gc: true);
      if (round == 1 || round == 6) await what('after round $round');
    }

    // The same two pages, over and over.
    for (var i = 0; i < 30; i++) {
      nav.set(i.isEven ? AppTab.start : AppTab.dailyReports);
      await settle(20);
    }
    await weigh('two pages, 30 times', gc: true);
    GraphicsCache.empty();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    await settle(5);
    await weigh('drawing cache emptied', gc: true);
    await tester.pumpWidget(const SizedBox());
    await settle(20);
    await weigh('app closed', gc: true);
    await what('with the app closed');
    lines.add('Most at any time: ${mb(ProcessInfo.maxRss)} MB');
    (binding.reportData ??= {})['memory'] = lines;
    await vm.dispose();
    db.close();
  });
}

Future<(VmService, String)> _service() async {
  final info = await Service.getInfo();
  final vm = await vmServiceConnectUri(info.serverWebSocketUri!.toString());
  final isolates = (await vm.getVM()).isolates!;
  final main = isolates.firstWhere(
    (i) => i.name == 'main',
    orElse: () => isolates.first,
  );
  return (vm, main.id!);
}
