import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../design/tone.dart';
import 'motion.dart';
import 'app_layout.dart';
import 'notification_card.dart';
import '../l10n/words.dart';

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
        // Longer when there's something to press, or something went wrong.
        duration:
            s.duration == _usual &&
                (s.action != null || AppNotice.of(s.content).tone == Tone.red)
            ? const Duration(seconds: 8)
            : s.duration,
        // Flutter keeps a notice with a button up until it's tapped; here
        // each goes by itself after its time (the ✕ closes it sooner).
        persist: false,
        animation: animation ?? s.animation,
        onVisible: s.onVisible,
      );

  /// How long Flutter shows one when the page doesn't say.
  static const _usual = Duration(seconds: 4);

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
      curve: Motion.curve,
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
    final width = (mq.size.width - 24).clamp(0.0, 400.0);
    final action = widget.action;
    final notice = AppNotice.of(widget.content);
    // With little room its button goes under the words.
    final under = width < 340 || mq.textScaler.scale(14) > 20;
    final button = action == null
        ? null
        : TextButton(
            // The action's own key (tests and links find it by it).
            key: action.key ?? const ValueKey('app-toast-action'),
            style: buttonStyle(
              c,
              AppSizes.of(theme),
              ButtonKind.second,
              size: ButtonSize.small,
            ),
            onPressed: () {
              action.onPressed();
              _close(SnackBarClosedReason.action);
            },
            child: TrText(action.label),
          );
    // Phones: under the page's bar, so its way back is never covered.
    final bar = AppLayout.sidebar(context) ? 0.0 : kToolbarHeight - 4;
    if (widget.content case final NotificationNotice something) {
      return _notification(something, curve, mq, bar);
    }
    return Positioned(
      top: mq.padding.top + bar + 12,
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
            // Lifted off the page like the app's menus.
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Dt.rMd),
              boxShadow: c.shadowFloat,
            ),
            child: Semantics(
              liveRegion: true,
              container: true,
              child: Material(
                key: const ValueKey('app-toast'),
                color: c.surfaceRaised,
                borderRadius: BorderRadius.circular(Dt.rMd),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
                  child: Row(
                    children: [
                      // What kind of notice, as in the notification list.
                      Icon(
                        notice.icon,
                        key: const ValueKey('app-toast-icon'),
                        size: 18,
                        color: c.tone(notice.tone).solid,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              DefaultTextStyle(
                                style: theme.textTheme.labelMedium!,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                child: notice.title,
                              ),
                              if (notice.detail case final detail?)
                                Text(
                                  detail,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                              if (under && button != null) ...[
                                const SizedBox(height: 8),
                                button,
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (!under && button != null) ...[
                        const SizedBox(width: 12),
                        button,
                      ],
                      const SizedBox(width: 4),
                      IconButton(
                        key: const ValueKey('app-toast-close'),
                        tooltip: tr('Close'),
                        iconSize: 16,
                        onPressed: () => _close(SnackBarClosedReason.dismiss),
                        icon: const Icon(AppIcons.close),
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

  /// Something new: at the top right, from the side; on a phone across the
  /// top, from above. Swiped away, up or to the side.
  Widget _notification(
    NotificationNotice something,
    Animation<double> curve,
    MediaQueryData mq,
    double bar,
  ) {
    final phone = mq.size.width < 600;
    void close() => _close(SnackBarClosedReason.dismiss);
    return Positioned(
      top: mq.padding.top + bar + (phone ? 8 : 16),
      right: phone ? 10 : 16,
      width: phone ? mq.size.width - 20 : 400,
      child: SlideTransition(
        position: Tween(
          begin: phone ? const Offset(0, -.6) : const Offset(.25, 0),
          end: Offset.zero,
        ).animate(curve),
        child: FadeTransition(
          opacity: curve,
          child: ScaleTransition(
            scale: Tween(begin: .96, end: 1.0).animate(curve),
            child: GestureDetector(
              onVerticalDragEnd: (d) {
                if ((d.primaryVelocity ?? 0) < -120) close();
              },
              child: Dismissible(
                key: ObjectKey(something),
                onDismissed: (_) =>
                    ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar(),
                resizeDuration: null,
                child: NotificationCard(something, onClose: close),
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
