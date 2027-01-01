import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/screens/tools/tools_view.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'test_helpers.dart';

/// What is see-through (or has a shader over it) is drawn into a picture of
/// its own first, as big as it is. On a 3000×2000 screen a few of them at once
/// took half a gigabyte for a moment. So: as each page opens, all of them
/// together stay well under one screen.
void main() {
  testWidgets('no page needs pictures as big as the screen to open', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(3000, 2000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.start)),
          accountsEnabledProvider.overrideWithValue(true),
          reportViewProvider.overrideWithValue(sampleReportsStart()),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService(sampleReportCalls),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    );
    final over = <String>[];

    Future<void> opens(String what, VoidCallback go) async {
      go();
      var most = (share: 0.0, of: '');
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 25));
        final now = _seeThrough(tester);
        if (now.share > most.share) most = now;
      }
      await tester.pump(const Duration(seconds: 1));
      final line =
          '$what: ${(most.share * 100).round()}% of the screen '
          '(${most.of})';
      debugPrint('SEE $line');
      if (most.share > .35) over.add(line);
    }

    for (final tab in AppTab.values) {
      await opens(
        tab.name,
        () => container.read(navTabProvider.notifier).set(tab),
      );
    }
    container.read(navTabProvider.notifier).set(AppTab.converter);
    await tester.pump(const Duration(seconds: 1));
    for (final view in ToolsView.values) {
      await opens(
        'tools ${view.name}',
        () => container.read(toolsViewProvider.notifier).open(view),
      );
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(over, isEmpty);
  });
}

/// How much of the screen they cover, added up, and the three biggest.
({double share, String of}) _seeThrough(WidgetTester tester) {
  final screen = Offset.zero & const Size(1500, 1000);
  final found = <(double, String)>[];
  void walk(RenderObject o) {
    if (o is RenderOffstage && o.offstage) return;
    final on = switch (o) {
      RenderOpacity(:final opacity) => opacity > 0 && opacity < 1,
      RenderAnimatedOpacity(:final opacity) =>
        opacity.value > 0 && opacity.value < 1,
      RenderShaderMask() || RenderBackdropFilter() => true,
      // (By name and answer, so the same test measures older versions.)
      _ =>
        '${o.runtimeType}' == 'RenderLightFade' && (o as dynamic).fades as bool,
    };
    if (on && o is RenderBox && o.hasSize) {
      final at = MatrixUtils.transformRect(
        o.getTransformTo(null),
        Offset.zero & o.size,
      );
      // (Everything here is in the screen's dots.)
      final seen = Rect.fromLTRB(
        at.left / 2,
        at.top / 2,
        at.right / 2,
        at.bottom / 2,
      ).intersect(screen);
      if (seen.width > 0 && seen.height > 0) {
        found.add((
          seen.width * seen.height / (1500 * 1000),
          '${o.runtimeType} ${seen.width.round()}×${seen.height.round()}',
        ));
      }
    }
    o.visitChildren(walk);
  }

  walk(tester.binding.renderViews.first);
  found.sort((a, b) => b.$1.compareTo(a.$1));
  return (
    share: found.fold(0.0, (sum, f) => sum + f.$1),
    of: found.take(3).map((f) => f.$2).join(', '),
  );
}
