import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../design/tone.dart';
import '../../l10n/words.dart';
import '../../services/world_clocks.dart';
import '../../state/app_visibility.dart';
import '../../widgets/app_used.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/motion.dart';
import 'home_data.dart';
import '../../models/dates.dart';

/// The time where the clients and universities are, in a strip that goes on
/// by one place every few seconds, round and round. It's still under the
/// mouse, while it's drawn along by hand, and while Home or the app isn't in
/// front or nobody has touched it for a minute: a strip that never rests
/// would have a small computer draw the whole day.
class HomeClocks extends ConsumerStatefulWidget {
  const HomeClocks({super.key});

  @override
  ConsumerState<HomeClocks> createState() => _HomeClocksState();
}

class _HomeClocksState extends ConsumerState<HomeClocks> {
  static const _rest = Duration(seconds: 4);
  static const _step = Duration(milliseconds: 900);

  /// A list with no end, begun far enough in to be drawn both ways.
  static final _start = worldClocks.length * 500;

  ScrollController? _scroll;
  Timer? _timer;
  double _wide = 0;
  bool _over = false;
  late final _used = AppUsed()..addListener(() => setState(() {}));

  @override
  void dispose() {
    _used.dispose();
    _timer?.cancel();
    _scroll?.dispose();
    super.dispose();
  }

  void _keepGoing(bool go) {
    if (go == (_timer != null)) return;
    _timer?.cancel();
    _timer = go ? Timer.periodic(_rest, (_) => _next()) : null;
  }

  void _next() {
    final at = _scroll;
    if (_over || at == null || !at.hasClients) return;
    final p = at.position;
    // (Being drawn along, or still rolling from it.)
    if (p.isScrollingNotifier.value) return;
    unawaited(
      at.animateTo(
        ((p.pixels / _wide).round() + 1) * _wide,
        duration: _step,
        curve: Curves.easeInOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    // (Kept as Nairobi's own time, three hours ahead all year.)
    final here = ref.watch(homeClockProvider);
    final utc = DateTime.utc(
      here.year,
      here.month,
      here.day,
      here.hour - 3,
      here.minute,
    );
    final places = [for (final w in worldClocks) (w, w.at(utc))];
    final still = Motion.of(context, _step) == Duration.zero;
    _keepGoing(
      !still &&
          PageActivity.of(context) &&
          ref.watch(appInFrontProvider) &&
          _used.value,
    );
    final scale = MediaQuery.textScalerOf(context).scale(100) / 100;
    final wide = 206 * scale;
    if (wide != _wide) {
      // The same place at the start, in the new size.
      final before = _scroll;
      final at = before != null && before.hasClients
          ? (before.offset / _wide).round()
          : _start;
      _wide = wide;
      _scroll = ScrollController(initialScrollOffset: at * wide);
      if (before != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => before.dispose());
      }
    }
    return Semantics(
      container: true,
      label: [
        tr('Time around the world'),
        for (final (w, t) in places)
          '${w.city} ${_time.format(t)}, ${tr(callTime(t).words)}',
      ].join('. '),
      child: ExcludeSemantics(
        child: MouseRegion(
          onEnter: (_) => _over = true,
          onExit: (_) => _over = false,
          child: Container(
            key: const ValueKey('home-clocks'),
            height: 40 + 24 * scale,
            margin: const EdgeInsets.only(top: Dt.s12),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(Dt.rMd),
            ),
            foregroundDecoration: BoxDecoration(
              border: Border.all(color: c.border),
              borderRadius: BorderRadius.circular(Dt.rMd),
            ),
            child: Stack(
              children: [
                ScrollConfiguration(
                  behavior: const _DrawnAlong(),
                  child: ListView.builder(
                    key: ValueKey(wide),
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    itemExtent: wide,
                    itemBuilder: (_, i) {
                      final (w, t) = places[i % places.length];
                      return _Place(w.city, t, here: here);
                    },
                  ),
                ),
                for (final left in const [true, false])
                  Positioned(
                    left: left ? 0 : null,
                    right: left ? null : 0,
                    top: 0,
                    bottom: 0,
                    width: Dt.s16,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: left
                                ? Alignment.centerLeft
                                : Alignment.centerRight,
                            end: left
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            colors: [c.surface, c.surface.withValues(alpha: 0)],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static final _time = Dates.time;
}

/// Drawn along with a mouse too, and with no bar under it.
class _DrawnAlong extends MaterialScrollBehavior {
  const _DrawnAlong();

  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

/// "Sydney  18:05": and under it whether to ring.
class _Place extends StatelessWidget {
  const _Place(this.city, this.time, {required this.here});

  final String city;
  final DateTime time;
  final DateTime here;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final call = callTime(time);
    final dot = switch (call) {
      CallTime.good => c.tone(Tone.green).fg,
      CallTime.closed => c.tone(Tone.amber).fg,
      _ => c.textMuted,
    };
    final days = midnightOf(time).difference(midnightOf(here)).inHours;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Dt.s16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  city,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: c.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: Dt.s8),
              Text(
                _HomeClocksState._time.format(time),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (days != 0) ...[
                const SizedBox(width: Dt.s4),
                Text(days > 0 ? '+1' : '−1', style: muted),
              ],
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: TrText(
                  call.words,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: call == CallTime.good
                      ? theme.textTheme.bodySmall?.copyWith(
                          color: c.tone(Tone.green).fg,
                        )
                      : muted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
