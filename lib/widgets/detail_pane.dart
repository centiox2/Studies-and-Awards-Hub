import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import 'motion.dart';
import 'motion.dart';

/// Set by main() on Android and iPhone/iPad builds (tests turn it on
/// themselves): this device has a touch screen.
abstract final class TouchScreen {
  static bool enabled = false;
}

/// A phone or tablet: fingers, not a mouse (the parts' touch sizes).
bool get isTouchDevice => !kIsWeb && TouchScreen.enabled;

/// A tablet: a touch screen whose short side is at least 600 points.
bool isTouchTablet(BuildContext context) =>
    isTouchDevice && MediaQuery.sizeOf(context).shortestSide >= 600;

/// A tablet held sideways (or a big one): wide enough for a list with the
/// record open beside it.
bool usesDetailPane(BuildContext context) {
  // The whole window: the page beside an open pane is told it's narrower.
  final size = MediaQueryData.fromView(View.of(context)).size;
  return isTouchTablet(context) &&
      size.width >= 900 &&
      size.width > size.height;
}

/// How wide the record beside the list is (0: none open). The page leaves
/// that much room on its right, so the list stays usable.
final detailPaneWidthProvider = NotifierProvider<DetailPaneWidth, double>(
  DetailPaneWidth.new,
);

class DetailPaneWidth extends Notifier<double> {
  @override
  double build() => 0;

  void set(double width) => state = width;
}

/// A record (a client, student, staff member or to-do): beside the list on
/// a tablet held sideways, where tapping another row shows that one
/// instead; on a phone as a page of its own; elsewhere in a dialog.
/// [builder] builds the same dialog every way (its Close button closes
/// the pane or page).
Future<T?> showDetails<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  if (!usesDetailPane(context)) {
    // Phones: a page of its own; computers and upright tablets: a dialog.
    return showAppDialog<T>(context: context, builder: builder, page: true);
  }
  final navigator = Navigator.of(context);
  final open = _DetailPaneRoute.current;
  if (open != null && open.isActive) navigator.removeRoute(open);
  final window = MediaQueryData.fromView(View.of(context)).size.width;
  final width = (window * 0.4).clamp(420.0, 560.0);
  return navigator.push<T>(
    _DetailPaneRoute<T>(
      builder: builder,
      width: width,
      container: ProviderScope.containerOf(context, listen: false),
    ),
  );
}

class _DetailPaneRoute<T> extends PopupRoute<T> {
  _DetailPaneRoute({
    required this.builder,
    required this.width,
    required this.container,
  });

  static _DetailPaneRoute<Object?>? current;

  final WidgetBuilder builder;
  final double width;
  final ProviderContainer container;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 200);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 150);

  /// No barrier: the list beside it stays in use.
  @override
  Widget buildModalBarrier() => const SizedBox.shrink();

  @override
  void install() {
    super.install();
    current = this;
    container.read(detailPaneWidthProvider.notifier).set(width);
  }

  /// Closed (Close, or the back button): the list gets its room back at
  /// once, as the pane slides away.
  @override
  bool didPop(T? result) {
    if (identical(current, this)) {
      current = null;
      container.read(detailPaneWidthProvider.notifier).set(0);
    }
    return super.didPop(result);
  }

  @override
  void dispose() {
    if (identical(current, this)) current = null;
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Align(
      alignment: Alignment.centerRight,
      child: SizedBox(
        key: const ValueKey('detail-pane'),
        width: width,
        height: double.infinity,
        child: Material(
          color: c.surface,
          elevation: 6,
          shadowColor: Colors.black.withValues(alpha: .25),
          shape: Border(left: BorderSide(color: c.border)),
          child: SafeArea(
            left: false,
            child: Theme(
              // The dialog fills the pane: no card in a card.
              data: theme.copyWith(
                dialogTheme: theme.dialogTheme.copyWith(
                  insetPadding: EdgeInsets.zero,
                  alignment: Alignment.topCenter,
                  elevation: 0,
                  backgroundColor: c.surface,
                  shadowColor: Colors.transparent,
                  shape: const RoundedRectangleBorder(),
                ),
              ),
              child: MediaQuery.removeViewInsets(
                context: context,
                removeLeft: true,
                child: Builder(builder: builder),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;
    return SlideTransition(
      position: Tween(
        begin: const Offset(.08, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
      child: LightFadeTransition(opacity: animation, child: child),
    );
  }
}
