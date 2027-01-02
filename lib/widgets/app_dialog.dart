import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import 'app_layout.dart';
import 'steady_keyboard.dart';
import '../l10n/words.dart';

/// Told by what's on a phone page that it draws the top bar itself, with
/// its title beside the back arrow. Without that, the page
/// (PhonePageRoute in motion.dart) shows a bar with the arrow alone.
class PhonePageScope extends InheritedWidget {
  const PhonePageScope({super.key, required this.bar, required super.child});

  /// How many parts of the page draw the bar themselves (0: none).
  final PhonePageBar bar;

  /// This is on a phone page (and the window isn't wide enough for a box).
  static bool here(BuildContext context) =>
      of(context) != null && !AppLayout.sidebar(context);

  static PhonePageBar? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PhonePageScope>()?.bar;

  @override
  bool updateShouldNotify(PhonePageScope old) => bar != old.bar;
}

class PhonePageBar extends ChangeNotifier {
  int _owners = 0;
  bool _gone = false;
  bool get taken => _owners > 0;

  void _change(int by) {
    final before = taken;
    _owners += by;
    if (before == taken) return;
    // The page's own bar is built after what's on the page, so the first
    // time it already knows. Later (a loading page replaced) it's told once
    // this frame is done.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_gone) notifyListeners();
    });
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

/// Says that [child] draws the top bar of the phone page it's on (nothing
/// happens elsewhere).
class OwnPhoneBar extends StatefulWidget {
  const OwnPhoneBar({super.key, required this.child});

  final Widget child;

  @override
  State<OwnPhoneBar> createState() => _OwnPhoneBarState();
}

class _OwnPhoneBarState extends State<OwnPhoneBar> {
  PhonePageBar? _bar;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bar = PhonePageScope.of(context);
    if (bar == _bar) return;
    _bar?._change(-1);
    _bar = bar?.._change(1);
  }

  @override
  void dispose() {
    _bar?._change(-1);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A whole phone page: the back arrow and the title in one bar, what it
/// holds from edge to edge, and its buttons at the bottom, over the
/// keyboard when it's open.
class PhonePageFrame extends StatelessWidget {
  const PhonePageFrame({
    super.key,
    this.title,
    this.tools = const [],
    required this.child,
    this.actions = const [],
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.fill = false,
    this.making = false,
  });

  /// Something new is being made: a cross, not an arrow, leaves it.
  final bool making;

  final Widget? title;

  /// Buttons at the end of the bar.
  final List<Widget> tools;
  final Widget child;

  /// The main one last: it takes the room that's left.
  final List<Widget> actions;
  final EdgeInsetsGeometry padding;

  /// [child] takes the whole height (else it's as tall as it needs).
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final roomy = MediaQuery.textScalerOf(context).scale(14) <= 18;
    final Widget? buttons = actions.isEmpty
        ? null
        : actions.length <= 3 && roomy
        ? Row(
            children: [
              for (final a in actions.take(actions.length - 1)) ...[
                // As wide as its words, so the main one gets the rest.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth:
                        (MediaQuery.sizeOf(context).width - 48) *
                        (actions.length == 3 ? .3 : .45),
                  ),
                  child: a,
                ),
                const SizedBox(width: 8),
              ],
              Expanded(child: actions.last),
            ],
          )
        : Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: actions,
          );
    return OwnPhoneBar(
      child: ColoredBox(
        color: c.bg,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: MediaQuery.removeViewInsets(
            context: context,
            removeBottom: true,
            // So "Saved" and the like show over the page, above its buttons.
            child: Scaffold(
              backgroundColor: c.bg,
              bottomNavigationBar: buttons == null
                  ? null
                  : RidesKeyboard(
                      child: ColoredBox(
                        color: c.bg,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                          child: buttons,
                        ),
                      ),
                    ),
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Row(
                      children: [
                        const SizedBox(width: 4),
                        PhoneBackButton(cross: making),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: DefaultTextStyle(
                              style:
                                  theme.textTheme.titleLarge ?? AppText.section,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              child: title ?? const SizedBox.shrink(),
                            ),
                          ),
                        ),
                        ...tools,
                        const SizedBox(width: 4),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: padding,
                      child: fill
                          ? child
                          : Align(
                              alignment: Alignment.topCenter,
                              child: SizedBox(
                                width: double.infinity,
                                child: child,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The way back at the top left of a phone page.
class PhoneBackButton extends StatelessWidget {
  const PhoneBackButton({super.key, this.cross = false});

  final bool cross;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('phone-page-back'),
    tooltip: tr(cross ? 'Close' : 'Back'),
    onPressed: () => Navigator.of(context).maybePop(),
    icon: Icon(cross ? Icons.close : Icons.arrow_back),
  );
}

/// A window with a title, what it holds and its buttons: Flutter's
/// [AlertDialog], except on a phone where it was opened as a page of its
/// own (`showAppDialog(page: true)`). There it's a [PhonePageFrame].
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    this.icon,
    this.title,
    this.content,
    this.actions,
    this.actionsAlignment,
    this.titlePadding,
    this.contentPadding,
    this.actionsPadding,
    this.insetPadding,
    this.backgroundColor,
    this.shape,
    this.scrollable = false,
    this.constraints,
    this.tools = const [],
    this.making = false,
  });

  /// Phone pages only: buttons at the end of the bar, and whether a cross
  /// leaves it ([PhonePageFrame.making]).
  final List<Widget> tools;
  final bool making;

  final Widget? icon;
  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;
  final MainAxisAlignment? actionsAlignment;
  final EdgeInsetsGeometry? titlePadding;
  final EdgeInsetsGeometry? contentPadding;
  final EdgeInsetsGeometry? actionsPadding;
  final EdgeInsets? insetPadding;
  final Color? backgroundColor;
  final ShapeBorder? shape;
  final bool scrollable;
  final BoxConstraints? constraints;

  @override
  Widget build(BuildContext context) {
    final actions = this.actions ?? const <Widget>[];
    final dismiss = actions.whereType<DismissButton>().firstOrNull;
    // The back arrow is the one way out of a page.
    final others = [
      for (final a in actions)
        if (a is! DismissButton) a,
    ];
    if (PhonePageScope.here(context)) {
      // A list given a height for its window has the whole page here.
      final body = switch (content) {
        SizedBox(height: _?, :final child?) when !scrollable => SizedBox.expand(
          child: child,
        ),
        final content? => content,
        null => const SizedBox.shrink(),
      };
      return PhonePageFrame(
        title: title,
        tools: tools,
        making: making,
        actions: others,
        child: DefaultTextStyle.merge(
          style: Theme.of(context).textTheme.bodyMedium,
          child: scrollable ? SingleChildScrollView(child: body) : body,
        ),
      );
    }
    final heading = title;
    // A cross by the title; "Close" at the bottom would say it twice.
    final cross = heading != null && dismiss != null;
    final shown = cross && dismiss.label == 'Close' ? others : actions;
    return AlertDialog(
      icon: icon,
      title: cross
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Its first line level with the cross.
                Expanded(
                  child: heading is Text
                      ? Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: heading,
                        )
                      : heading,
                ),
                const SizedBox(width: 8),
                IconButton(
                  // In place of the button: its key too.
                  key: dismiss.label == 'Close' ? dismiss.key : null,
                  tooltip: tr('Close'),
                  onPressed: dismiss.onPressed,
                  icon: const Icon(Icons.close),
                ),
              ],
            )
          : heading,
      content: content,
      // An empty row of buttons would still take its padding.
      actions: shown.isEmpty ? null : shown,
      actionsAlignment: actionsAlignment,
      titlePadding:
          titlePadding ??
          (cross && icon == null
              ? const EdgeInsetsDirectional.fromSTEB(24, 16, 12, 0)
              : null),
      contentPadding: contentPadding,
      actionsPadding: actionsPadding,
      insetPadding: insetPadding,
      backgroundColor: backgroundColor,
      shape: shape,
      scrollable: scrollable,
      constraints: constraints,
    );
  }
}

/// "Cancel" or "Close" among an [AppDialog]'s buttons: leaving it as it
/// was. A phone page leaves it out (its back arrow does that), and a window
/// shows a cross for "Close".
class DismissButton extends StatelessWidget {
  const DismissButton(this.label, {super.key, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) =>
      TextButton(onPressed: onPressed, child: TrText(label));
}
