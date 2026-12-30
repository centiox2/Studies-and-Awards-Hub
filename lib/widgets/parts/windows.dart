import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../app_layout.dart';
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
    final page =
        width > WindowWidth.small &&
        !AppLayout.sidebar(context) &&
        ModalRoute.of(context) is PhonePageRoute;
    void close() {
      final done = onClose;
      done == null ? Navigator.of(context).maybePop() : done();
    }

    final side = page ? 16.0 : 24.0;
    final heading = Padding(
      padding: EdgeInsetsDirectional.fromSTEB(side, page ? 0 : 16, 12, 0),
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
          // A phone page has its own way back above it.
          if (!page) ...[
            const SizedBox(width: Dt.s8),
            AppIconButton(AppIcons.close, name: 'Close', onPressed: close),
          ],
        ],
      ),
    );
    final button = main;
    final buttons = button == null
        ? null
        : Padding(
            padding: EdgeInsets.fromLTRB(side, 12, side, page ? 16 : 20),
            child: page
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (extra != null)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: extra,
                        ),
                      button,
                    ],
                  )
                : Row(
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
      mainAxisSize: page ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading,
        Flexible(
          fit: page ? FlexFit.tight : FlexFit.loose,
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
      insetPadding: page ? EdgeInsets.zero : const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      child: page
          ? content
          : ConstrainedBox(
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
