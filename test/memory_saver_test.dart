import 'package:client_tracker/services/memory_saver.dart';
import 'package:client_tracker/widgets/kept_pages.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _count = NotifierProvider<_Count, int>(_Count.new);

class _Count extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

/// A page that counts how often it's built and shows the provider's value.
class _Page extends ConsumerWidget {
  const _Page(this.name, this.builds);
  final String name;
  final Map<String, int> builds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    builds[name] = (builds[name] ?? 0) + 1;
    return Text('$name ${ref.watch(_count)}');
  }
}

void main() {
  testWidgets('window hidden: the page shown isn\'t rebuilt for changes, '
      'and catches up when shown', (tester) async {
    final builds = <String, int>{};
    final container = ProviderContainer();
    addTearDown(container.dispose);
    Widget app({required bool paused}) => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: KeptPages<String>(
          current: 'a',
          paused: paused,
          builder: (p) => _Page(p, builds),
        ),
      ),
    );
    await tester.pumpWidget(app(paused: false));
    expect(find.text('a 0'), findsOne);

    await tester.pumpWidget(app(paused: true));
    final before = builds['a']!;
    container.read(_count.notifier).bump();
    container.read(_count.notifier).bump();
    await tester.pump();
    expect(builds['a'], before, reason: 'paused: not rebuilt');

    await tester.pumpWidget(app(paused: false));
    await tester.pump();
    expect(find.text('a 2'), findsOne, reason: 'caught up when shown');
  });

  testWidgets('a page kept running (the tracker) pauses only once dormant', (
    tester,
  ) async {
    final builds = <String, int>{};
    final container = ProviderContainer();
    addTearDown(container.dispose);
    Widget app({bool paused = false, bool dormant = false}) =>
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: KeptPages<String>(
              current: 'week',
              paused: paused,
              dormant: dormant,
              keepRunning: const {'week'},
              builder: (p) => _Page(p, builds),
            ),
          ),
        );
    await tester.pumpWidget(app());
    await tester.pumpWidget(app(paused: true));
    container.read(_count.notifier).bump();
    await tester.pump();
    expect(find.text('week 1'), findsOne, reason: 'a short minimise');

    await tester.pumpWidget(app(paused: true, dormant: true));
    final before = builds['week']!;
    container.read(_count.notifier).bump();
    await tester.pump();
    expect(builds['week'], before, reason: 'dormant: paused');
  });

  testWidgets('dormant: only the current page is kept; the others are '
      'built again when opened', (tester) async {
    final builds = <String, int>{};
    Widget app(String current, {bool dormant = false}) => MaterialApp(
      home: KeptPages<String>(
        current: current,
        dormant: dormant,
        builder: (p) => ProviderScope(child: _Page(p, builds)),
      ),
    );
    for (final page in ['a', 'b', 'c']) {
      await tester.pumpWidget(app(page));
    }
    expect(find.text('a 0', skipOffstage: false), findsOne);
    await tester.pumpWidget(app('c', dormant: true));
    expect(find.text('a 0', skipOffstage: false), findsNothing);
    expect(find.text('b 0', skipOffstage: false), findsNothing);
    expect(find.text('c 0'), findsOne);

    await tester.pumpWidget(app('a'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('a 0'), findsOne);
    expect(builds['a'], 2, reason: 'built again');
  });

  testWidgets('fewer kept from now on: the oldest go at once, never the one '
      'showing', (tester) async {
    final builds = <String, int>{};
    Widget app(String current, {required int keep}) => MaterialApp(
      home: KeptPages<String>(
        current: current,
        keep: keep,
        builder: (p) => ProviderScope(child: _Page(p, builds)),
      ),
    );
    for (final page in ['a', 'b', 'c', 'd']) {
      await tester.pumpWidget(app(page, keep: 6));
    }
    await tester.pumpWidget(app('d', keep: 2));
    Finder kept(String page) => find.text('$page 0', skipOffstage: false);
    expect(kept('a'), findsNothing);
    expect(kept('b'), findsNothing);
    expect(kept('c'), findsOne, reason: 'the one before');
    expect(find.text('d 0'), findsOne);

    await tester.pumpWidget(app('a', keep: 2));
    await tester.pumpAndSettle();
    expect(kept('c'), findsNothing);
    expect(kept('d'), findsOne);
    expect(find.text('a 0'), findsOne);
  });

  testWidgets('lighter on this device: smaller caches, dormant sooner', (
    tester,
  ) async {
    addTearDown(() => Lighter.set(false));
    final cache = PaintingBinding.instance.imageCache;
    final before = Dormancy.after;
    Lighter.set(false);
    final full = cache.maximumSizeBytes;
    Lighter.set(true);
    expect(cache.maximumSizeBytes, full ~/ 2);
    expect(Dormancy.after, lessThan(before));
  });

  testWidgets('hidden for two minutes: dormant; shown: awake at once', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SizedBox()),
      ),
    );
    final sub = container.listen(dormantProvider, (_, _) {});
    addTearDown(sub.close);
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(minutes: 1));
    expect(container.read(dormantProvider), isFalse);
    await tester.pump(const Duration(minutes: 1, seconds: 1));
    expect(container.read(dormantProvider), isTrue);
    await tester.pump(const Duration(seconds: 6));

    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(container.read(dormantProvider), isFalse);

    // A quick minimise and back: never dormant.
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(seconds: 30));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(minutes: 3));
    expect(container.read(dormantProvider), isFalse);
  });

  testWidgets('someone works in another program for a minute: what was drawn '
      'is let go, once', (tester) async {
    final caps = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.skia, (call) async {
      caps.add(call.arguments);
      return null;
    });
    GraphicsCache.enabled = true;
    addTearDown(() {
      GraphicsCache.enabled = false;
      messenger.setMockMethodCallHandler(SystemChannels.skia, null);
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sub = container.listen(dormantProvider, (_, _) {});
    addTearDown(sub.close);
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 30));
    // Back before the minute is over: nothing.
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(minutes: 2));
    expect(caps, isEmpty);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(minutes: 3));
    expect(caps, [0, greaterThan(0)]);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  });
}
