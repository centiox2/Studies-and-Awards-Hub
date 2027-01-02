// The real release app with a big office's worth of pretend data, going
// through its pages by itself, to be weighed from outside
// (tool/weight/weigh.ps1, .github/workflows/perf.yml, 'weight'). Nothing online.
//
// It writes each stage it comes to in the file SAHUB_WEIGHT names.
import 'dart:async';
import 'dart:io';
import 'dart:ui' show Size, ViewConstraints;

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/desktop_shell.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/services/memory_saver.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ViewConfiguration, RenderView;
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/app_fixtures.dart';
import '../../test/perf/perf_data.dart';
import '../../test/test_helpers.dart';

/// How sharp the screen is taken to be, whatever the computer's own is.
final _sharp = double.parse(Platform.environment['SAHUB_SHARP'] ?? '1');

class _Binding extends AppBinding {
  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) {
    final physical = ViewConstraints.tight(renderView.flutterView.physicalSize);
    return ViewConfiguration(
      physicalConstraints: BoxConstraints.fromViewConstraints(physical),
      logicalConstraints: BoxConstraints.fromViewConstraints(physical) / _sharp,
      devicePixelRatio: _sharp,
    );
  }
}

Future<void> main() async {
  _Binding();
  final clock = Stopwatch()..start();
  final said = File(Platform.environment['SAHUB_WEIGHT']!);
  var frames = 0;
  void say(String stage) => said.writeAsStringSync(
    '${clock.elapsedMilliseconds};$stage;$frames\n',
    mode: FileMode.append,
    flush: true,
  );
  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  // As the real app's main() has them.
  DesktopShell.enabled = true;
  GraphicsCache.enabled = true;
  PaintingBinding.instance.imageCache.maximumSizeBytes = Lighter.pictureBytes;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({});
  final db = openInMemoryDatabase();
  seedBigOffice(db);
  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        adminSessionProvider.overrideWith(SignedInSession.new),
        accountsEnabledProvider.overrideWithValue(true),
        currentUserProvider.overrideWith(PerfPerson.new),
        inboxServiceProvider.overrideWithValue(perfInbox),
        reportViewProvider.overrideWithValue(bigReportsStart()),
        gridServiceProvider.overrideWithValue(GridService(bigTableCalls)),
        dailyReportsProvider.overrideWithValue(
          DailyReportsService(sampleReportCalls),
        ),
      ],
      child: Builder(
        builder: (context) {
          final media = MediaQueryData.fromView(View.of(context));
          final Size size = View.of(context).physicalSize / _sharp;
          return MediaQuery(
            data: media.copyWith(size: size, devicePixelRatio: _sharp),
            child: const ClientTrackerApp(),
          );
        },
      ),
    ),
  );
  SchedulerBinding.instance.addPersistentFrameCallback((_) => frames++);
  await SchedulerBinding.instance.endOfFrame;
  say('first picture');
  await wait(5000);
  say('opened');
  await wait(25000);
  say('resting');
  // (Weighed for ten seconds, here and below.)
  await wait(10000);
  final app = WidgetsBinding.instance.rootElement!;
  Element? find(Element from, bool Function(Element e) test) {
    Element? found;
    void look(Element e) {
      if (found != null) return;
      if (test(e)) {
        found = e;
        return;
      }
      e.visitChildren(look);
    }

    look(from);
    return found;
  }

  final shell = find(app, (e) => e.widget is HomeShell)!;
  final nav = ProviderScope.containerOf(shell).read(navTabProvider.notifier);
  void scroll(double by) {
    void look(Element e) {
      if (e is StatefulElement && e.state is ScrollableState) {
        final at = (e.state as ScrollableState).position;
        if (TickerMode.valuesOf(e).enabled &&
            at.hasContentDimensions &&
            at.axis == Axis.vertical &&
            at.maxScrollExtent > 0) {
          at.jumpTo((at.pixels + by).clamp(0, at.maxScrollExtent));
        }
      }
      e.visitChildren(look);
    }

    look(app);
  }

  // A page the person hasn't shows another: the wrong one would be weighed.
  final pages = ProviderScope.containerOf(shell).read(availableAppTabsProvider);
  if (!pages.contains(AppTab.tables) || !pages.contains(AppTab.inbox)) {
    say('no Tables or no Inbox');
    exit(3);
  }
  for (final round in [1, 2, 3]) {
    for (final tab in pages) {
      say('$round ${tab.name}');
      nav.set(tab);
      await wait(700);
      for (var i = 0; i < 10; i++) {
        scroll(120);
        await wait(32);
      }
      await wait(200);
    }
    say('after round $round');
    nav.set(AppTab.start);
    await wait(6000);
  }
  say('resting after use');
  await wait(10000);
  // The window is made small from outside, and shown again later.
  say('minimised');
  await wait(20000);
  say('minimised a while');
  await wait(130000);
  say('asleep');
  await wait(10000);
  say('shown again');
  await wait(8000);
  say('end');
  await wait(5000);
}
