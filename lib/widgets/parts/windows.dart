import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../app_dialog.dart';
import '../motion.dart';
import 'buttons.dart';

/// Opens [builder]'s [AppWindow]. On a phone, whatever is wider than
/// [WindowWidth.small] is a page of its own.
Future<T?> showAppWindow<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double width = WindowWidth.medium,
  bool barrierDismissible = true,
}) => showAppDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  page: width > WindowWidth.small,
  builder: builder,
);

/// A window over the page: its title and a cross, what it holds (the only
/// part that scrolls), and its buttons at the bottom right: [extra] on the
/// left, a quiet Cancel, then the main one.
class AppWindow extends StatelessWidget {
  const AppWindow({
    super.key,
    required this.title,
    required this.child,
    this.main,
    this.cancel = 'Cancel',
    this.extra,
    this.width = WindowWidth.medium,
    this.onClose,
    this.cancelFocused = false,
  });

  /// The question, or the thing.
  final String title;
  final Widget child;

  /// The main button. Without one there's no row of buttons.
  final Widget? main;
  final String cancel;

  /// A quiet action on the left ("Attach").
  final Widget? extra;
  final double width;

  /// What the cross and Cancel do; closes the window when not given.
  final VoidCallback? onClose;

  /// Where something is lost, Enter mustn't do it: Cancel has the focus.
  final bool cancelFocused;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final page = width > WindowWidth.small && PhonePageScope.here(context);
    void close() {
      final done = onClose;
      done == null ? Navigator.of(context).maybePop() : done();
    }

    if (page) {
      return PhonePageFrame(
        title: Text(title),
        actions: [?extra, ?main],
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: 8, bottom: 20),
          child: DefaultTextStyle.merge(
            style: theme.textTheme.bodyMedium?.copyWith(color: c.textSecondary),
            child: child,
          ),
        ),
      );
    }
    const side = 24.0;
    final heading = Padding(
      padding: EdgeInsetsDirectional.fromSTEB(side, 16, 12, 0),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge,
              ),
            ),
          ),
          const SizedBox(width: Dt.s8),
          AppIconButton(AppIcons.close, name: 'Close', onPressed: close),
        ],
      ),
    );
    final button = main;
    final buttons = button == null
        ? null
        : Padding(
            padding: EdgeInsets.fromLTRB(side, 12, side, 20),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: extra ?? const SizedBox.shrink(),
                  ),
                ),
                const SizedBox(width: Dt.s8),
                // Large text on a narrow window: one above the other.
                Flexible(
                  flex: 3,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: Dt.s8,
                    runSpacing: Dt.s8,
                    children: [
                      AppButton(
                        cancel,
                        kind: ButtonKind.quiet,
                        autofocus: cancelFocused,
                        onPressed: close,
                      ),
                      button,
                    ],
                  ),
                ),
              ],
            ),
          );
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading,
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(side, 12, side, 20),
            child: DefaultTextStyle.merge(
              style: theme.textTheme.bodyMedium?.copyWith(
                color: c.textSecondary,
              ),
              child: child,
            ),
          ),
        ),
        ?buttons,
      ],
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: content,
      ),
    );
  }
}

/// Asks before something that can't be undone. [what] says exactly what
/// goes and whether it can come back; [action] names it ("Delete task").
/// True only when they said yes. Prefer an Undo where there can be one.
Future<bool> askToDelete(
  BuildContext context, {
  required String title,
  required String what,
  required String action,
}) async =>
    await showAppWindow<bool>(
      context: context,
      width: WindowWidth.small,
      builder: (context) => AppWindow(
        title: title,
        width: WindowWidth.small,
        cancelFocused: true,
        main: AppButton(
          action,
          kind: ButtonKind.deleteForGood,
          onPressed: () => Navigator.of(context).pop(true),
        ),
        child: Text(what),
      ),
    ) ??
    false;

/// The app is busy with something they asked for and they can only wait: a
/// ring turning around [icon], what it's doing, and how far it got when
/// that's known. Never for what's loading on a page (that's [AppLoading] or
/// a skeleton).
class WorkingWindow extends StatelessWidget {
  const WorkingWindow({
    super.key,
    required this.title,
    this.text,
    this.icon,
    this.done,
    this.total = 1,
    this.countKey,
  });

  final String title;

  /// A line under the title: how long it takes, or what happens next.
  final String? text;
  final IconData? icon;

  /// How many of [total] are done. With more than one, a bar shows it.
  final int? done;
  final int total;
  final Key? countKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final done = this.done;
    final counted = done != null && total > 1;
    final quiet = theme.textTheme.bodyMedium?.copyWith(color: c.textMuted);
    return PopScope(
      // It closes itself; Back would close the page under it.
      canPop: false,
      child: Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 280, maxWidth: 340),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 48,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CircularProgressIndicator(
                        strokeWidth: 3,
                        backgroundColor: c.track,
                        semanticsLabel: title,
                      ),
                      Icon(
                        icon ?? AppIcons.time,
                        size: 20,
                        color: c.textSecondary,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Dt.s16),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
                if (text case final text?) ...[
                  const SizedBox(height: Dt.s4),
                  Text(text, textAlign: TextAlign.center, style: quiet),
                ],
                if (counted) ...[
                  const SizedBox(height: Dt.s16),
                  LinearProgressIndicator(value: done / total, minHeight: 6),
                  const SizedBox(height: Dt.s8),
                  Text(
                    '$done of $total',
                    key: countKey,
                    style: Dt.tab(theme.textTheme.bodySmall!)
                        .copyWith(color: c.textMuted),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Runs [work] under a [WorkingWindow] that closes itself when it's done
/// (or fails: the error goes on to the caller). [work] is given a function
/// to say how many of [total] are done.
Future<T> whileWorking<T>(
  BuildContext context, {
  required String title,
  String? text,
  IconData? icon,
  int total = 1,
  Key? key,
  Key? countKey,
  required Future<T> Function(void Function(int done) tell) work,
}) async {
  final done = ValueNotifier(0);
  final navigator = Navigator.of(context, rootNavigator: true);
  var open = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => ValueListenableBuilder<int>(
      valueListenable: done,
      builder: (_, n, _) => WorkingWindow(
        key: key,
        title: title,
        text: text,
        icon: icon,
        done: n,
        total: total,
        countKey: countKey,
      ),
    ),
  ).whenComplete(() => open = false);
  try {
    return await work((n) => done.value = n);
  } finally {
    if (open) navigator.pop();
    done.dispose();
  }
}
