// Settings › Updates: the version, what's new in it, who makes the app and
// the versions before; and the window after an update.
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/settings/updates_section.dart';
import 'package:client_tracker/services/app_info.dart';
import 'package:client_tracker/services/update_check.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'review_fonts.dart';

class _Fixed extends UpdateCheckNotifier {
  _Fixed(this.fixed);
  final UpdateState fixed;
  @override
  UpdateState build() => fixed;
}

Finder key(String k) => find.byKey(ValueKey(k));

void main() {
  setUpAll(loadReviewFonts);

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1100, 1500),
    double ratio = 1,
    double text = 1,
    bool dark = false,
    bool still = false,
    UpdateState state = const UpdateState(),
    Widget? child,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [updateCheckProvider.overrideWith(() => _Fixed(state))],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(
            dark ? Brightness.dark : Brightness.light,
            touch: size.width / ratio < 760,
          ),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(text),
                disableAnimations: still,
              ),
              child: Scaffold(
                backgroundColor: context.clarity.bg,
                body:
                    child ??
                    const SingleChildScrollView(
                      padding: EdgeInsets.all(16),
                      child: UpdatesSection(),
                    ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('a change has a heading when it’s written with one', () {
    final said = releaseItem('Tables: see who else is in a table.');
    expect(said.title, 'Tables');
    expect(said.text, 'See who else is in a table.');
    expect(releaseItem('Pages no longer jump.').title, isNull);
    expect(releaseLook('Tables: see who is in.').$1, AppIcons.table);
    // What it's about, rather than a word further on.
    expect(
      releaseLook('Android: a table opens faster.').$1,
      Icons.phone_android_outlined,
    );
  });

  test('every change of every version can be shown', () {
    for (final r in AppInfo.releases) {
      expect(r.items, isNotEmpty, reason: r.version);
      for (final item in r.items) {
        expect(releaseItem(item).text, isNotEmpty, reason: item);
        releaseLook(item);
      }
    }
  });

  testWidgets('the version, what’s new, who makes it', (tester) async {
    await pump(tester);
    expect(tester.widget<Text>(key('updates-version')).data, AppInfo.version);
    expect(find.text('New in ${AppInfo.version}'), findsOneWidget);
    expect(find.text('Mikiyas Welela'), findsOneWidget);
    expect(find.text('${AppInfo.releases.length}'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an earlier version opens and closes; all of them on request', (
    tester,
  ) async {
    await pump(tester, size: const Size(1100, 2400));
    final second = AppInfo.releases[1];
    final last = AppInfo.releases.last;
    await tester.tap(key('version-${second.version}'));
    await tester.pumpAndSettle();
    expect(find.byType(ReleaseNews), findsNWidgets(2));
    await tester.tap(key('version-${second.version}'));
    await tester.pumpAndSettle();
    expect(find.byType(ReleaseNews), findsOneWidget);

    expect(key('version-${last.version}'), findsNothing);
    await tester.tap(key('earlier-versions-all'));
    await tester.pumpAndSettle();
    expect(key('version-${last.version}'), findsOneWidget);
    expect(key('earlier-versions-all'), findsNothing);
  });

  testWidgets('less motion: all there at once', (tester) async {
    await pump(tester, still: true);
    expect(tester.hasRunningAnimations, isFalse);
    expect(key('updates-panel'), findsOneWidget);
  });

  testWidgets('the window after an update', (tester) async {
    await pump(
      tester,
      child: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => showWhatsNew(context),
            child: const Text('Show'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Show'));
    await tester.pumpAndSettle();
    expect(key('whats-new'), findsOneWidget);
    expect(key('whats-new-all'), findsOneWidget);
    if (reviewCapture) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/window-whats-new.png'),
      );
    }
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(key('whats-new'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (mode, size, ratio, text, dark, state) in [
    (
      'desktop',
      const Size(1100, 1500),
      1.0,
      1.0,
      false,
      UpdateState(checkedAt: DateTime(2026, 12, 30, 9)),
    ),
    (
      'desktop-dark',
      const Size(1100, 1500),
      1.0,
      1.0,
      true,
      const UpdateState(
        phase: UpdatePhase.downloading,
        version: '3.51.0',
        progress: .6,
      ),
    ),
    (
      'hi-res',
      const Size(2200, 2000),
      2.0,
      1.0,
      false,
      const UpdateState(phase: UpdatePhase.ready, version: '3.51.0'),
    ),
    (
      'phone',
      const Size(375, 2000),
      1.0,
      1.0,
      false,
      const UpdateState(
        phase: UpdatePhase.available,
        version: '3.51.0',
        size: 24600000,
      ),
    ),
    (
      'phone-dark',
      const Size(375, 2000),
      1.0,
      1.3,
      true,
      const UpdateState(checking: true),
    ),
    (
      'tablet-portrait-dark',
      const Size(720, 1152),
      1.0,
      1.15,
      true,
      const UpdateState(problem: UpdateProblem.check),
    ),
  ]) {
    testWidgets('it fits: $mode', (tester) async {
      await pump(
        tester,
        size: size,
        ratio: ratio,
        text: text,
        dark: dark,
        state: state,
      );
      expect(tester.takeException(), isNull);
      if (!reviewCapture) return;
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-updates.png'),
      );
    });
  }
}
