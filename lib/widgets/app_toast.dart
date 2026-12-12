import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../screens/daily_reports/report_style.dart' show Tone, toneColors;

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
    final dark = theme.brightness == Brightness.dark;
    final mq = MediaQuery.of(context);
    final width = (mq.size.width - 24).clamp(0.0, 400.0);
    final action = widget.action;
    final notice = AppNotice.of(widget.content);
    final tone = toneColors(notice.tone, theme);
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
            // Lifted off the page like the app's menus: a close shadow and
            // a wide soft one.
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Dt.rLg),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? .35 : .06),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? .40 : .10),
                  blurRadius: 24,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Semantics(
              liveRegion: true,
              container: true,
              child: Material(
                key: const ValueKey('app-toast'),
                color: dark ? c.surfaceRaised : c.surface,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: c.border),
                  borderRadius: BorderRadius.circular(Dt.rLg),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // What kind of notice, as in the notification list.
                      Container(
                        key: const ValueKey('app-toast-icon'),
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: tone.bg,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(notice.icon, size: 16, color: tone.fg),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            top: notice.detail == null ? 6 : 0,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              DefaultTextStyle(
                                style: theme.textTheme.bodyMedium!.copyWith(
                                  color: c.text,
                                  fontWeight: notice.detail == null
                                      ? FontWeight.w500
                                      : FontWeight.w600,
                                  height: 1.35,
                                ),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                child: notice.title,
                              ),
                              if (notice.detail case final detail?) ...[
                                const SizedBox(height: 2),
                                Text(
                                  detail,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: c.textSecondary,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                              if (action != null) ...[
                                const SizedBox(height: 8),
                                TextButton(
                                  // The action's own key (tests and links
                                  // find it by it).
                                  key:
                                      action.key ??
                                      const ValueKey('app-toast-action'),
                                  style: TextButton.styleFrom(
                                    foregroundColor: c.accent,
                                    backgroundColor: c.accent.withValues(
                                      alpha: dark ? .14 : .08,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    minimumSize: const Size(0, 30),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    textStyle: theme.textTheme.labelLarge
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        Dt.rSm,
                                      ),
                                    ),
                                  ),
                                  onPressed: () {
                                    action.onPressed();
                                    _close(SnackBarClosedReason.action);
                                  },
                                  child: Text(action.label),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        key: const ValueKey('app-toast-close'),
                        tooltip: 'Close',
                        visualDensity: VisualDensity.compact,
                        iconSize: 16,
                        color: c.textMuted,
                        onPressed: () => _close(SnackBarClosedReason.dismiss),
                        icon: const Icon(Icons.close),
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

/// A notice's parts for the card: a title, an optional line under it, and
/// an icon and colour for its kind. Pages can pass one as a notice's
/// content; for plain text the icon and colour come from what it says.
class AppNotice extends StatelessWidget {
  const AppNotice({
    super.key,
    required this.text,
    this.detail,
    this.icon = Icons.notifications_none_rounded,
    this.tone = Tone.neutral,
  });

  final String text;
  final String? detail;
  final IconData icon;
  final Tone tone;

  Widget get title => Text(text);

  /// Elsewhere (a plain messenger): one line.
  @override
  Widget build(BuildContext context) =>
      Text(detail == null ? text : '$text: $detail');

  /// [content] as a notice: itself, read from its text, or (any other
  /// widget) shown as it is.
  static ({Widget title, String? detail, IconData icon, Tone tone}) of(
    Widget content,
  ) {
    if (content is AppNotice) {
      return (
        title: content.title,
        detail: content.detail,
        icon: content.icon,
        tone: content.tone,
      );
    }
    final text = content is Text ? content.data : null;
    if (text == null) {
      return (
        title: content,
        detail: null,
        icon: Icons.notifications_none_rounded,
        tone: Tone.neutral,
      );
    }
    final (icon, tone) = kindOf(text);
    return (title: content, detail: null, icon: icon, tone: tone);
  }

  /// An icon and colour for what a notice says.
  static (IconData, Tone) kindOf(String text) {
    final t = text.toLowerCase();
    bool has(List<String> words) => words.any(t.contains);
    if (has([
      'couldn’t',
      "couldn't",
      'could not',
      'can’t',
      "can't",
      'failed',
      'error',
      'not allowed',
      'too big',
      'offline',
      'returned',
      'wrong',
    ])) {
      return (Icons.error_outline_rounded, Tone.red);
    }
    if (has(['mentioned', 'commented', 'replied'])) {
      return (Icons.alternate_email_rounded, Tone.blue);
    }
    if (has(['overdue', 'due today', 'reminder', 'due ', 'waiting'])) {
      return (Icons.schedule_rounded, Tone.amber);
    }
    if (has(['removed', 'deleted', 'archived', 'cleared', 'unlinked'])) {
      return (Icons.delete_outline_rounded, Tone.neutral);
    }
    if (has([
      'approved',
      'saved',
      'added',
      'sent',
      'copied',
      'linked',
      'restored',
      'created',
      'updated',
      'done',
      'backed up',
      'synced',
      'connected',
      'uploaded',
      'moved',
    ])) {
      return (Icons.check_circle_outline_rounded, Tone.green);
    }
    return (Icons.info_outline_rounded, Tone.blue);
  }
}
