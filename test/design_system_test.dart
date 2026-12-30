import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/settings/design_gallery.dart';
import 'package:client_tracker/widgets/app_select.dart';
import 'package:client_tracker/widgets/app_toast.dart';
import 'package:client_tracker/widgets/clarity.dart';
import 'package:client_tracker/widgets/parts/parts.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'review_fonts.dart';

/// The design system: readable colours, the agreed sizes, and what the
/// shared parts do. The gallery (Settings › Help) shows them all.
double contrast(Color a, Color b) {
  final l = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (l.last + .05) / (l.first + .05);
}

void main() {
  setUpAll(loadReviewFonts);

  for (final c in [Clarity.light, Clarity.dark]) {
    final mode = c.brightness.name;

    test('words are readable on everything they lie on, $mode', () {
      void readable(String what, Color words, Color on, [double least = 4.5]) =>
          expect(
            contrast(words, on),
            greaterThanOrEqualTo(least),
            reason: '$mode: $what',
          );
      final surfaces = {
        'page': c.bg,
        'menu': c.chrome,
        'card': c.surface,
        'floating': c.surfaceRaised,
        'field': c.sunk,
        'pointed at': c.fill,
      };
      for (final MapEntry(key: name, value: on) in surfaces.entries) {
        readable('text on $name', c.text, on);
        readable('second on $name', c.textSecondary, on);
        readable('quiet on $name', c.textMuted, on);
        for (final t in Tone.values) {
          readable('${t.name} words on $name', c.tone(t).fg, on);
          readable('${t.name} mark on $name', c.tone(t).solid, on, 3);
        }
      }
      readable('text on chosen', c.text, c.selectedBg);
      readable('second on chosen', c.textSecondary, c.selectedBg);
      readable('quiet on chosen', c.textMuted, c.selectedBg);
      readable('off button', c.textMuted, c.neutralBg);
      for (final t in Tone.values) {
        readable('${t.name} tag', c.tone(t).fg, c.tone(t).bg);
        readable('${t.name} note', c.textSecondary, c.note(t));
        readable('${t.name} note icon', c.tone(t).solid, c.note(t), 3);
      }
      readable('main button', c.onAccent, c.accent);
      readable('main button, pointed at', c.onAccent, c.accentHover);
      readable('delete', Colors.white, c.danger);
      readable('delete, pointed at', Colors.white, c.dangerHover);
      readable('tooltip', c.tipFg, c.tipBg);
      for (final p in c.people) {
        readable('initials', p.letters, p.disc);
      }
      // What has to be seen rather than read: 3 to 1.
      for (final on in [c.bg, c.surface, c.surfaceRaised]) {
        readable('field edge', c.control, on, 3);
        for (final d in [
          c.seriesNew,
          c.seriesExisting,
          c.seriesThird,
          c.seriesFourth,
        ]) {
          readable('chart mark', d, on, 3);
        }
      }
    });
  }

  test('three weights, and nothing under 11', () {
    for (final touch in [false, true]) {
      final t = buildAppTheme(Brightness.light, touch: touch).textTheme;
      for (final s in [
        t.displayLarge,
        t.displayMedium,
        t.displaySmall,
        t.headlineLarge,
        t.headlineMedium,
        t.headlineSmall,
        t.titleLarge,
        t.titleMedium,
        t.titleSmall,
        t.bodyLarge,
        t.bodyMedium,
        t.bodySmall,
        t.labelLarge,
        t.labelMedium,
        t.labelSmall,
        AppText.smallest,
      ]) {
        expect(s!.fontFamily, 'Geist');
        expect(
          s.fontWeight,
          isIn([FontWeight.w400, FontWeight.w500, FontWeight.w600]),
        );
        expect(s.fontSize, greaterThanOrEqualTo(11));
        final line = s.fontSize! * s.height!;
        expect(line, closeTo(line.roundToDouble(), .001));
      }
    }
  });

  test('a person keeps their colour, whatever their name is followed by', () {
    const c = Clarity.light;
    expect(c.person('Grace').disc, c.person('grace Example').disc);
    expect(
      {
        for (final n in ['Ellis', 'Devon', 'Tori', 'Jem', 'Grace', 'Brian'])
          c.person(n).disc,
      }.length,
      greaterThan(2),
    );
    expect(personLetters('Devon'), 'DE');
    expect(personLetters('Grace Anne Example'), 'GE');
    expect(personLetters('Grace', one: true), 'G');
    expect(personLetters('  '), '?');
  });

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool touch = false,
    Brightness brightness = Brightness.light,
    Size size = const Size(1280, 900),
    double text = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness, touch: touch),
          builder: (context, page) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: AppToastMessenger(child: page!),
          ),
          home: child,
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  Widget page(List<Widget> children) => Scaffold(
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );

  for (final (name, platform, touch) in [
    ('a Windows computer', TargetPlatform.windows, false),
    ('a tablet', TargetPlatform.android, true),
  ]) {
    testWidgets('controls have the agreed heights on $name', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      final text = TextEditingController(text: 'Words');
      addTearDown(text.dispose);
      void none() {}
      await pump(
        tester,
        page([
          AppButton('Small', size: ButtonSize.small, onPressed: none),
          AppButton('Regular', onPressed: none),
          AppButton('Large', size: ButtonSize.large, onPressed: none),
          FilledButton(onPressed: none, child: const Text('Filled')),
          OutlinedButton(onPressed: none, child: const Text('Outlined')),
          TextButton(onPressed: none, child: const Text('Text')),
          SizedBox(width: 200, child: TextField(controller: text)),
          const SizedBox(
            width: 200,
            child: TextField(
              key: ValueKey('with-icon'),
              decoration: InputDecoration(prefixIcon: Icon(AppIcons.search)),
            ),
          ),
          SizedBox(
            width: 200,
            child: AppSelect<int>(
              value: 1,
              items: const [DropdownMenuItem(value: 1, child: Text('One'))],
              onChanged: (_) {},
            ),
          ),
          AppChip('Chip', selected: true, onTap: none),
          AppSegments<int>(
            options: const [(0, 'Day', null), (1, 'Week', null)],
            selected: 0,
            onChanged: (_) {},
          ),
          const AppTag('Tag'),
        ]),
        touch: touch,
      );
      double inner(Finder button) => tester
          .getSize(
            find.descendant(of: button, matching: find.byType(Material)).first,
          )
          .height;
      final z = touch ? AppSizes.touch : AppSizes.computer;
      expect(inner(find.widgetWithText(AppButton, 'Small')), z.small);
      expect(inner(find.widgetWithText(AppButton, 'Regular')), z.control);
      expect(inner(find.widgetWithText(AppButton, 'Large')), z.large);
      expect(inner(find.byType(FilledButton)), z.control);
      expect(inner(find.byType(OutlinedButton)), z.control);
      expect(inner(find.widgetWithText(TextButton, 'Text')), z.control);
      expect(tester.getSize(find.byType(TextField).first).height, z.control);
      expect(
        tester.getSize(find.byKey(const ValueKey('with-icon'))).height,
        z.control,
      );
      expect(tester.getSize(find.byType(AppSelect<int>)).height, z.control);
      expect(inner(find.byType(RawChip)), z.chip);
      expect(tester.getSize(find.byType(AppSegments<int>)).height, z.control);
      expect(tester.getSize(find.byType(AppTag)).height, z.tag);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('choosing a tab, a part or a chip moves nothing', (tester) async {
    var chosen = 0;
    await pump(
      tester,
      StatefulBuilder(
        builder: (context, set) => page([
          UnderlineTabs<int>(
            tabs: const [(0, 'My week'), (1, 'Team'), (2, 'Insights')],
            selected: chosen,
            onChanged: (v) => set(() => chosen = v),
          ),
          AppSegments<int>(
            options: const [(0, 'Day', null), (1, 'Week', null)],
            selected: chosen,
            onChanged: (_) {},
          ),
          Row(
            children: [
              AppChip('Mine', selected: chosen == 0, onTap: () {}),
              AppChip('Overdue', selected: chosen == 1, onTap: () {}),
            ],
          ),
        ]),
      ),
    );
    List<Rect> places() => [
      for (final w in ['My week', 'Team', 'Insights', 'Day', 'Week', 'Overdue'])
        tester.getRect(find.text(w)),
    ];
    final before = places();
    await tester.tap(find.text('Team'));
    await tester.pumpAndSettle();
    expect(chosen, 1);
    expect(places(), before);
  });

  testWidgets('a working button keeps its width and can’t be pressed again', (
    tester,
  ) async {
    var pressed = 0;
    var working = false;
    late StateSetter set;
    await pump(
      tester,
      StatefulBuilder(
        builder: (context, s) {
          set = s;
          return page([
            AppButton(
              'Save changes',
              kind: ButtonKind.main,
              working: working,
              onPressed: () => pressed++,
            ),
            const AppButton('Approve', onPressed: null, whyOff: 'Not yours'),
          ]);
        },
      ),
    );
    final save = find.widgetWithText(AppButton, 'Save changes');
    final width = tester.getSize(save).width;
    await tester.tap(save);
    expect(pressed, 1);
    set(() => working = true);
    await tester.pump();
    expect(tester.getSize(save).width, width);
    await tester.tap(save);
    expect(pressed, 1);
    expect(find.byTooltip('Not yours'), findsOneWidget);
  });

  testWidgets('asking before deleting: Enter never deletes', (tester) async {
    bool? answer;
    await pump(
      tester,
      Builder(
        builder: (context) => page([
          AppButton(
            'Ask',
            onPressed: () async => answer = await askToDelete(
              context,
              title: 'Delete this task?',
              what: 'It can’t be undone.',
              action: 'Delete task',
            ),
          ),
        ]),
      ),
    );
    Future<void> ask() async {
      answer = null;
      await tester.tap(find.text('Ask'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this task?'), findsOneWidget);
    }

    await ask();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(answer, false);
    await ask();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(answer, false);
    await ask();
    await tester.tap(find.text('Delete task'));
    await tester.pumpAndSettle();
    expect(answer, true);
  });

  testWidgets('a field is read out with its label', (tester) async {
    final handle = tester.ensureSemantics();
    final text = TextEditingController();
    addTearDown(text.dispose);
    await pump(
      tester,
      page([
        AppTextField(
          'Email',
          controller: text,
          optional: true,
          error: 'Add the end of the address',
        ),
      ]),
    );
    expect(
      tester.getSemantics(find.byType(EditableText)),
      isSemantics(label: 'Email, optional', isTextField: true),
    );
    expect(find.text('Add the end of the address'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('a row’s buttons wait for the pointer, and always show for a '
      'finger', (tester) async {
    double shown() => tester
        .widget<Opacity>(
          find.ancestor(
            of: find.byTooltip('More'),
            matching: find.byType(Opacity),
          ),
        )
        .opacity;
    final row = page([
      AppListRow(
        title: 'Lodge visa',
        second: 'Visa',
        onTap: () {},
        actions: [AppIconButton(AppIcons.more, name: 'More', onPressed: () {})],
      ),
    ]);
    await pump(tester, row);
    expect(shown(), 0);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('Lodge visa')));
    await tester.pump();
    expect(shown(), 1);
    await pump(tester, row, touch: true);
    await mouse.moveTo(const Offset(600, 800));
    await tester.pump();
    expect(shown(), 1);
  });

  // Every part, at every kind of screen: nothing overflows, and long words
  // and large text only make it taller.
  for (final (name, size, text, touch, dark, ratio) in [
    ('desktop', const Size(1440, 900), 1.0, false, false, 1.0),
    ('desktop-dark', const Size(1440, 900), 1.0, false, true, 1.0),
    ('hi-res', const Size(3000, 2000), 1.0, false, false, 2.0),
    ('tablet-dark', const Size(720, 1152), 1.15, true, true, 1.0),
    ('phone', const Size(390, 844), 1.0, true, false, 1.0),
    ('phone-large-text', const Size(320, 640), 2.0, true, true, 1.0),
  ]) {
    Future<void> gallery(
      WidgetTester tester,
      Future<void> Function(int page) each,
    ) async {
      await pump(
        tester,
        const DesignGallery(),
        size: size,
        text: text,
        touch: touch,
        brightness: dark ? Brightness.dark : Brightness.light,
      );
      tester.view.devicePixelRatio = ratio;
      await tester.pump(const Duration(seconds: 1));
      final list = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const ValueKey('design-gallery')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      for (var i = 0; i < 120; i++) {
        await each(i);
        final wrong = tester.takeException();
        expect(
          wrong,
          isNull,
          reason: wrong is FlutterError ? wrong.toStringDeep() : '$wrong',
        );
        final at = list.position;
        if (at.pixels >= at.maxScrollExtent) return;
        at.jumpTo(
          (at.pixels + at.viewportDimension * .9).clamp(0, at.maxScrollExtent),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }
      fail('The gallery never ended');
    }

    testWidgets('the gallery fits at $name', (tester) async {
      await gallery(tester, (_) async {});
    });

    testWidgets('pictures at $name', skip: !reviewCapture, (tester) async {
      await gallery(
        tester,
        (i) => expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$name-design-$i.png'),
        ),
      );
      for (final key in ['gallery-window', 'gallery-ask', 'gallery-message']) {
        final button = find.byKey(ValueKey(key));
        await tester.scrollUntilVisible(
          button,
          -200,
          scrollable: find
              .descendant(
                of: find.byKey(const ValueKey('design-gallery')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        // Clear of the page's heading.
        await Scrollable.ensureVisible(tester.element(button), alignment: .5);
        await tester.pump();
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$name-design-$key.png'),
        );
        if (key != 'gallery-message') {
          tester.state<NavigatorState>(find.byType(Navigator).first).pop();
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
        }
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('figures keep their columns when the last row is short', (
    tester,
  ) async {
    await pump(
      tester,
      page([
        SizedBox(
          width: 640,
          child: KpiGrid(
            columns: 3,
            children: [
              for (var i = 1; i <= 5; i++)
                KpiCard(label: 'Card $i', value: '$i'),
            ],
          ),
        ),
      ]),
    );
    double left(int i) => tester.getTopLeft(find.text('Card $i')).dx;
    expect(left(4), closeTo(left(1), .5));
    expect(left(5), closeTo(left(2), 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the gallery switches its looks', (tester) async {
    await pump(tester, const DesignGallery());
    Color bg() =>
        Theme.of(tester.element(find.byKey(const ValueKey('design-gallery'))))
            .scaffoldBackgroundColor;
    expect(bg(), Clarity.light.bg);
    await tester.tap(find.byKey(const ValueKey('gallery-dark')));
    await tester.pump(const Duration(seconds: 1));
    expect(bg(), Clarity.dark.bg);
    await tester.tap(find.byKey(const ValueKey('gallery-finger')));
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester.getSize(find.byKey(const ValueKey('gallery-finger'))).height,
      40,
    );
  });
}
