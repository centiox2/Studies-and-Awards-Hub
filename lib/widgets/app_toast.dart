import 'package:flutter/material.dart';

import '../design/app_theme.dart';

/// Every notice in the app (what pages show with `showSnackBar`) as a card
/// in the app's style that slides in at the top left, with a ✕ to close
/// it. The messenger still decides when each one shows and goes (its
/// time, Undo, one after another); only how it looks and where changes.
class AppToastMessenger extends ScaffoldMessenger {
  const AppToastMessenger({super.key, required super.child});

  @override
  ScaffoldMessengerState createState() => _AppToastMessengerState();
}

class _AppToastMessengerState extends ScaffoldMessengerState {
  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) => super.showSnackBar(
    snackBar is ToastSnackBar ? snackBar : ToastSnackBar.from(snackBar),
    snackBarAnimationStyle: snackBarAnimationStyle,
  );
}

/// A notice drawn as a card over the page (the bottom of the page stays
/// clear).
class ToastSnackBar extends SnackBar {
  const ToastSnackBar({
    super.key,
    required super.content,
    super.action,
    super.duration,
    super.persist,
    super.animation,
    super.onVisible,
  });

  ToastSnackBar.from(SnackBar s, {Key? key, Animation<double>? animation})
    : this(
        key: key ?? s.key,
        content: s.content,
        action: s.action,
        duration: s.duration,
        // Flutter keeps a notice with a button up until it's tapped; here
        // each goes by itself after its time (the ✕ closes it sooner).
        persist: false,
        animation: animation ?? s.animation,
        onVisible: s.onVisible,
      );

  @override
  SnackBar withAnimation(Animation<double> newAnimation, {Key? fallbackKey}) =>
      ToastSnackBar.from(
        this,
        key: key ?? fallbackKey,
        animation: newAnimation,
      );

  @override
  State<SnackBar> createState() => _ToastState();
}

class _ToastState extends State<SnackBar> {
  /// The notices on screen now, by their animation: a page with two
  /// scaffolds (one inside another, or two routes) shows each once.
  static final _shown = <Animation<double>>{};

  OverlayEntry? _entry;
  Animation<double>? _owned;
  CurvedAnimation? _curve;
  bool _visibleCalled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _insert());
  }

  void _insert() {
    final animation = widget.animation;
    if (!mounted || animation == null || _shown.contains(animation)) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _shown.add(animation);
    _owned = animation;
    animation.addStatusListener(_status);
    _curve = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _entry = OverlayEntry(builder: (_) => _card());
    overlay.insert(_entry!);
  }

  void _status(AnimationStatus status) {
    if (status.isCompleted && !_visibleCalled) {
      _visibleCalled = true;
      widget.onVisible?.call();
    }
  }

  @override
  void didUpdateWidget(SnackBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The entry builds from the latest notice.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _entry?.markNeedsBuild();
    });
  }

  @override
  void dispose() {
    _owned?.removeStatusListener(_status);
    if (_owned != null) _shown.remove(_owned);
    _entry?.remove();
    _entry?.dispose();
    _curve?.dispose();
    super.dispose();
  }

  void _close(SnackBarClosedReason reason) =>
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar(reason: reason);

  Widget _card() {
    final curve = _curve!;
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final mq = MediaQuery.of(context);
    final width = (mq.size.width - 24).clamp(0.0, 420.0);
    final action = widget.action;
    return Positioned(
      top: mq.padding.top + 12,
      left: 12,
      width: width,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(-1.1, 0),
          end: Offset.zero,
        ).animate(curve),
        child: FadeTransition(
          opacity: curve,
          child: DecoratedBox(
            // A soft lift off the page.
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Dt.rMd),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: theme.brightness == Brightness.dark ? .45 : .10,
                  ),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Semantics(
              liveRegion: true,
              container: true,
              child: Material(
                key: const ValueKey('app-toast'),
                color: c.surfaceRaised,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: c.border),
                  borderRadius: BorderRadius.circular(Dt.rMd),
                ),
                clipBehavior: Clip.antiAlias,
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // The app's gold along the edge.
                      Container(width: 4, color: c.brandGold),
                      const SizedBox(width: 12),
                      Padding(
                        padding: const EdgeInsets.only(top: 13),
                        child: Icon(
                          Icons.notifications_none_rounded,
                          size: 18,
                          color: c.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: DefaultTextStyle(
                              style: theme.textTheme.bodyMedium!.copyWith(
                                color: c.text,
                                height: 1.35,
                              ),
                              child: widget.content,
                            ),
                          ),
                        ),
                      ),
                      if (action != null)
                        Center(
                          child: TextButton(
                            // The action's own key (tests and links find it by it).
                            key:
                                action.key ??
                                const ValueKey('app-toast-action'),
                            style: TextButton.styleFrom(
                              foregroundColor: c.accent,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () {
                              action.onPressed();
                              _close(SnackBarClosedReason.action);
                            },
                            child: Text(action.label),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 6, 6, 0),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: IconButton(
                            key: const ValueKey('app-toast-close'),
                            tooltip: 'Close',
                            visualDensity: VisualDensity.compact,
                            iconSize: 18,
                            color: c.textMuted,
                            onPressed: () =>
                                _close(SnackBarClosedReason.dismiss),
                            icon: const Icon(Icons.close),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Nothing at the foot of the page: the card is drawn over it.
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
