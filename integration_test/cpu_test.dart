// What keeps the processor busy in the real app (profile build), with a big
// office's worth of pretend data: each page left alone, and the work that
// comes by itself (sync, messages, notifications). For each, the
// processor's time, and the functions it went to. Run on GitHub
// (.github/workflows/perf.yml, 'cpu'); nothing online.
import 'dart:async';
import 'dart:developer' as developer;
import 'dart:ffi' hide Size;
import 'dart:ffi' as ffi show Size;
import 'dart:isolate';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/cloud/sync_engine.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/services/memory_saver.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/cloud_sync.dart';
import 'package:client_tracker/widgets/drifting_drawings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vm_service/vm_service.dart' hide Isolate, Stack;
import 'package:vm_service/vm_service_io.dart';

import '../test/app_fixtures.dart';
import '../test/perf/perf_data.dart';
import '../test/rows_fake.dart';
import '../test/test_helpers.dart';

/// The processor's time the whole program has used so far, in ms.
final double Function() _used = () {
  final kernel = DynamicLibrary.open('kernel32.dll');
  final times = kernel
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
        ),
        int Function(
          int,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
        )
      >('GetProcessTimes');
  final room = DynamicLibrary.open('ucrtbase.dll')
      .lookupFunction<
        Pointer<Uint64> Function(ffi.Size),
        Pointer<Uint64> Function(int)
      >('malloc')(32);
  return () {
    times(-1, room, room + 1, room + 2, room + 3);
    return (room[2] + room[3]) / 10000;
  };
}();

/// The online database, where one application was just changed: the
/// applications come down whole for a version of the app that asks so, and
/// only the rows round the one that changed for a newer one.
class _Online implements CloudApi {
  _Online(this.rows);
  final Map<String, List<Map<String, Object?>>> rows;
  int _n = 0;

  @override
  Future<SnapshotAnswer> snapshotChanged(
    String token,
    String? mark,
    Map<String, String> held,
  ) async {
    final last = rows['applications']!.last;
    last['todo'] = 'Call back ${++_n}';
    return (
      data: rows,
      mark: '$_n',
      empty: false,
      groups: {'applications': '$_n'},
    );
  }

  // (In the versions before it, which this also times, it overrides nothing.)
  @override
  Future<
    ({
      bool unchanged,
      String? mark,
      bool empty,
      Map<String, Map<String, Object?>> tables,
    })
  >
  snapshotRows(String token, String? was, Map<String, Object?> have) async {
    rows['applications']!.last['todo'] = 'Call back ${++_n}';
    return (
      unchanged: false,
      mark: '$_n',
      empty: false,
      tables: changedRows(
        rows,
        AppDatabase.syncedTables,
        have,
      ).cast<String, Map<String, Object?>>(),
    );
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('what the processor does', (tester) async {
    // (Without this what is typed goes nowhere in a real window.)
    tester.testTextInput.register();
    SharedPreferences.setMockInitialValues({});
    final db = openInMemoryDatabase();
    seedBigOffice(db);
    await tester.binding.setSurfaceSize(const Size(1440, 1000));
    GraphicsCache.enabled = true;
    GraphicsCache.inUse();
    DriftingDrawings.moves = true;

    final info = await developer.Service.getInfo();
    final vm = await vmServiceConnectUri('${info.serverWebSocketUri}');
    final isolate = developer.Service.getIsolateId(Isolate.current);
    var frames = 0;
    SchedulerBinding.instance.addPersistentFrameCallback((_) => frames++);

    final report = <String, Object?>{};
    Future<void> watch(String name, Future<void> Function() work) async {
      final from = (await vm.getVMTimelineMicros()).timestamp!;
      final clock = Stopwatch()..start();
      final used = _used(), drawn = frames;
      await work();
      final ms = _used() - used, took = clock.elapsedMilliseconds;
      final n = frames - drawn;
      final to = (await vm.getVMTimelineMicros()).timestamp!;
      final samples = await vm.getCpuSamples(isolate!, from, to - from);
      final period = (samples.samplePeriod ?? 1000) / 1000;
      String say(ProfileFunction f) {
        final what = f.function;
        final url = (f.resolvedUrl ?? '').split('/').last;
        if (what is! FuncRef) return '${(what as dynamic).name}';
        final line = what.location?.line;
        final owner = what.owner;
        final of = owner is ClassRef || owner is FuncRef
            ? '${(owner as dynamic).name}.'
            : '';
        return '$of${what.name} ($url${line == null ? '' : ':$line'})';
      }

      final all = samples.functions ?? const <ProfileFunction>[];
      bool ours(ProfileFunction f) {
        final url = f.resolvedUrl ?? '';
        return url.contains('client_tracker/') ||
            url.contains('/lib/') &&
                !url.contains('/packages/') &&
                !url.toLowerCase().contains('pub') &&
                !url.startsWith('dart:') &&
                !url.startsWith('package:');
      }

      List<String> top(
        Iterable<ProfileFunction> of,
        int Function(ProfileFunction) by,
      ) {
        final sorted = of.toList()..sort((a, b) => by(b).compareTo(by(a)));
        return [
          for (final f in sorted.take(14))
            if (by(f) > 0) '${say(f)} ${(by(f) * period).round()} ms',
        ];
      }

      if (!report.containsKey('urls')) {
        // (Where the profiler says functions are, should none be ours.)
        report['urls'] = {for (final f in all.take(400)) f.resolvedUrl ?? ''}
            .take(60)
            .toList();
      }
      report[name] = {
        'took': took,
        'cpu': ms,
        'frames': n,
        'ui': (samples.sampleCount ?? 0) * period,
        'self': top(all, (f) => f.exclusiveTicks ?? 0),
        'ours': top(all.where(ours), (f) => f.inclusiveTicks ?? 0),
      };
    }

    Future<void> settle([int seconds = 1]) =>
        tester.pump(Duration(seconds: seconds));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.start)),
          accountsEnabledProvider.overrideWithValue(true),
          currentUserProvider.overrideWith(PerfPerson.new),
          inboxServiceProvider.overrideWithValue(perfInbox),
          gridServiceProvider.overrideWithValue(GridService(bigTableCalls)),
          reportViewProvider.overrideWithValue(bigReportsStart()),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService(sampleReportCalls),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(3);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    );
    final nav = container.read(navTabProvider.notifier);

    // Just opened, then left alone for longer than anything should go on.
    await watch('alone-start', () => settle(10));
    await settle(85);
    await watch('alone-start-later', () => settle(10));
    for (final tab in [
      AppTab.home,
      AppTab.dailyReports,
      AppTab.inbox,
      AppTab.applications,
      AppTab.tables,
      AppTab.news,
      AppTab.converter,
    ]) {
      nav.set(tab);
      await settle(4);
      await watch('alone-${tab.name}', () => settle(8));
    }

    // Someone elsewhere changed something: everything read again.
    for (final tab in [
      AppTab.start,
      AppTab.home,
      AppTab.applications,
      AppTab.revenue,
      AppTab.reports,
      AppTab.week,
      AppTab.inbox,
    ]) {
      nav.set(tab);
      await settle(2);
      await watch('changed-${tab.name} x10', () async {
        for (var i = 0; i < 10; i++) {
          container.read(dataVersionProvider.notifier).bump();
          await tester.pump(const Duration(milliseconds: 100));
        }
      });
    }

    // One application changed online, written down on this device.
    nav.set(AppTab.start);
    await settle(2);
    List<Map<String, Object?>> rows(String t) => [
      for (final r in db.raw.select('SELECT * FROM $t;'))
        {for (final k in r.keys) k: r[k]},
    ];
    final engine = SyncEngine(
      db,
      _Online({
        for (final t in AppDatabase.syncGroups['applications']!) t: rows(t),
      }),
    );
    db.raw.execute('DELETE FROM sync_outbox;');
    await engine.pull(token: 'a', readToken: 'a');
    await watch('download x10', () async {
      for (var i = 0; i < 10; i++) {
        final changed = await engine.pull(token: 'a', readToken: 'a');
        expect(changed, isTrue);
        await tester.pump(const Duration(milliseconds: 50));
      }
    });

    // News of messages and notifications.
    nav.set(AppTab.inbox);
    await settle(2);
    await watch('messages x20', () async {
      for (var i = 0; i < 20; i++) {
        container.read(inboxRingProvider.notifier).ring();
        await tester.pump(const Duration(milliseconds: 100));
      }
    });
    nav.set(AppTab.dailyReports);
    await settle(2);
    await watch('notifications x20', () async {
      for (var i = 0; i < 20; i++) {
        await container.read(reportBadgeProvider.notifier).refresh();
        await tester.pump(const Duration(milliseconds: 100));
      }
    });

    // Looking for an application.
    nav.set(AppTab.applications);
    await settle(2);
    final list = find.text('All applications');
    if (list.evaluate().isNotEmpty) await tester.tap(list.first);
    await settle(2);
    final search = find.byKey(const ValueKey('applications-search'));
    if (search.evaluate().isNotEmpty) {
      await watch('search applications', () async {
        const typed = 'Student 1499';
        for (var i = 1; i <= typed.length; i++) {
          await tester.enterText(search.first, typed.substring(0, i));
          await tester.pump(const Duration(milliseconds: 60));
        }
      });
    }

    // All of it at once, with a table being read.
    nav.set(AppTab.tables);
    await settle(3);
    await watch('all at once x10', () async {
      for (var i = 0; i < 10; i++) {
        unawaited(engine.pull(token: 'a', readToken: 'a'));
        container.read(dataVersionProvider.notifier).bump();
        container.read(inboxRingProvider.notifier).ring();
        unawaited(container.read(reportBadgeProvider.notifier).refresh());
        await tester.pump(const Duration(milliseconds: 100));
      }
    });
    binding.reportData = report;
    await vm.dispose();
    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 12)));
}
