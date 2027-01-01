import 'package:flutter/material.dart';

import 'motion.dart';

/// Whether the page this widget is on is the one showing. Pages that are
/// kept open in the background ([KeptPages]) pause their timers with it,
/// as does every page while the window is hidden ([KeptPages.paused]).
/// Anything outside [KeptPages] counts as showing.
class PageActivity extends InheritedWidget {
  const PageActivity({super.key, required this.active, required super.child});

  final bool active;

  /// Whether the page is showing; rebuilds (and calls
  /// `didChangeDependencies`) when that changes.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageActivity>()?.active ??
      true;

  /// Whether the page is showing, without listening for changes (for timer
  /// callbacks).
  static bool read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PageActivity>()?.active ?? true;

  /// Whether files dropped on the window are for the page or dialog
  /// [context] is in: it's showing, with nothing opened over it. (A drop
  /// target hears of drops while hidden too, and by position alone: a photo
  /// dropped on a task would also be read as a payment by Revenue behind it.)
  static bool takesDrops(BuildContext context) =>
      of(context) && (ModalRoute.isCurrentOf(context) ?? true);

  @override
  bool updateShouldNotify(PageActivity oldWidget) => oldWidget.active != active;
}

/// Shows one page at a time, and keeps the last few visited pages alive
/// (hidden, not painted, not focusable, animations stopped), so going back
/// to one is instant and keeps its scroll position, filters and loaded
/// data. Building a page from scratch on every visit was what made
/// switching pages feel slow.
class KeptPages<T extends Object> extends StatefulWidget {
  const KeptPages({
    super.key,
    required this.current,
    required this.builder,
    this.keep = 8,
    this.allowed,
    this.keepRunning = const {},
    this.paused = false,
    this.dormant = false,
    this.together,
  });

  final T current;
  final Widget Function(T page) builder;

  /// How many pages stay alive, the current one included.
  final int keep;

  /// Pages no longer in this list are dropped at once.
  final Iterable<T>? allowed;

  /// Pages that aren't paused while hidden. Pausing and resuming rebuilds
  /// every text field on a page (each follows [TickerMode] for its
  /// cursor), which on a grid of editors costs more than letting the
  /// hidden page keep up with changes.
  final Set<T> keepRunning;

  /// The window is hidden: no page counts as showing ([PageActivity]),
  /// so their checks for news pause, and catch up when it's back. Every
  /// page's animations stop too, and with them its data (Riverpod pauses
  /// a widget's providers while its [TickerMode] is off), so a page
  /// isn't reloaded for changes nobody can see; it catches up when shown.
  final bool paused;

  /// Hidden for a while (in the tray): only the current page is kept, to
  /// give the memory back. The others are built again when next opened.
  final bool dormant;

  /// Whether two pages are parts of the same one (tabs in the same row):
  /// going between them moves nothing.
  final bool Function(T a, T b)? together;

  @override
  State<KeptPages<T>> createState() => _KeptPagesState<T>();
}

class _KeptPagesState<T extends Object> extends State<KeptPages<T>>
    with SingleTickerProviderStateMixin {
  /// Kept pages in the order they were first opened (their order in the
  /// stack never changes, so none is rebuilt from scratch).
  final _pages = <T>[];

  /// Least recently shown first.
  final _recent = <T>[];

  /// The widget each hidden page was last built with. Handing Flutter the
  /// same widget again means a hidden page isn't rebuilt when the shell is.
  final _built = <T, Widget>{};
  final _scrolls = <T, ScrollController>{};

  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: Motion.medium,
    value: 1,
  );

  /// The page coming in: rises a few pixels into place.
  late final Animation<double> _enter = CurvedAnimation(
    parent: _fade,
    curve: Motion.curve,
  );

  @override
  void initState() {
    super.initState();
    _show(widget.current);
  }

  @override
  void didUpdateWidget(KeptPages<T> old) {
    super.didUpdateWidget(old);
    final allowed = widget.allowed?.toSet();
    if (allowed != null) {
      for (final page in [..._pages]) {
        if (!allowed.contains(page) && page != widget.current) _drop(page);
      }
    }
    if (widget.dormant && !old.dormant) {
      for (final page in [..._pages]) {
        if (page != widget.current) _drop(page);
      }
    }
    // Fewer are kept from now on.
    while (_recent.length > widget.keep) {
      _drop(_recent.first == widget.current ? _recent[1] : _recent.first);
    }
    if (old.current != widget.current) {
      _show(widget.current);
      if (widget.together?.call(old.current, widget.current) ?? false) {
        _fade.value = 1;
      } else {
        _fade.duration = Motion.of(context, Motion.medium);
        _fade.forward(from: 0);
      }
    }
  }

  void _show(T page) {
    if (!_pages.contains(page)) _pages.add(page);
    _recent
      ..remove(page)
      ..add(page);
    while (_recent.length > widget.keep) {
      _drop(_recent.first);
    }
  }

  void _drop(T page) {
    _pages.remove(page);
    _recent.remove(page);
    _built.remove(page);
    // Disposed after the frame: the page still holds it until it's gone.
    final scroll = _scrolls.remove(page);
    if (scroll != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => scroll.dispose());
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    for (final scroll in _scrolls.values) {
      scroll.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    _built[current] = widget.builder(current);
    return Stack(
      fit: StackFit.expand,
      alignment: Alignment.topCenter,
      children: [
        for (final page in _pages)
          KeyedSubtree(
            key: ValueKey(page),
            child: _wrap(page, page == current),
          ),
      ],
    );
  }

  /// Every page gets the same wrappers whether it's showing or not, so
  /// switching never changes the shape of its tree (which would rebuild
  /// it from scratch).
  Widget _wrap(T page, bool active) => Offstage(
    offstage: !active,
    child: TickerMode(
      // [keepRunning] pages pause only once dormant (pausing them costs
      // more than it saves for a short minimise).
      enabled: widget.keepRunning.contains(page)
          ? !widget.dormant
          : active && !widget.paused,
      child: ExcludeFocus(
        excluding: !active,
        child: PageActivity(
          active: active && !widget.paused,
          // Each page scrolls on its own: hidden pages must not share
          // the shell's primary scroll controller with the visible one.
          child: PrimaryScrollController(
            controller: _scrolls.putIfAbsent(page, ScrollController.new),
            child: _Enter(
              animation: active ? _enter : kAlwaysCompleteAnimation,
              child: RepaintBoundary(child: _built[page]!),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Lifts [child] 8px into place as [animation] runs. No fade: fading a
/// whole page drew it off-screen on every frame of every page change,
/// which was the main cost of switching pages.
class _Enter extends AnimatedWidget {
  const _Enter({required Animation<double> animation, required this.child})
    : super(listenable: animation);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = (listenable as Animation<double>).value;
    return Transform.translate(offset: Offset(0, 8 * (1 - t)), child: child);
  }
}
