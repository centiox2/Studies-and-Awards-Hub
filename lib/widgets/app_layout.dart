import 'package:flutter/widgets.dart';

/// Where the app's frame changes: a sidebar (desktops and tablets) or a
/// phone's bars along the top and bottom.
abstract final class AppLayout {
  /// From here the full sidebar sits beside the page.
  static const desktopWidth = 1050.0;

  /// Tablets: this wide, and this tall (a phone on its side isn't).
  static const tabletWidth = 700.0;
  static const tabletHeight = 600.0;

  /// The sidebar frame rather than the phone's bars.
  static bool sidebar(BuildContext context) {
    final s = MediaQuery.sizeOf(context);
    return s.width >= desktopWidth ||
        (s.width >= tabletWidth && s.height >= tabletHeight);
  }

  /// A tablet: the icon rail beside the page, the full menu opening over it.
  static bool railOverPage(BuildContext context) =>
      sidebar(context) && MediaQuery.sizeOf(context).width < desktopWidth;

  /// A tablet held upright: pages use a phone's one line of filters, not
  /// rows of boxes.
  static bool portraitTablet(BuildContext context) {
    final s = MediaQuery.sizeOf(context);
    return sidebar(context) && s.width < 900 && s.height > s.width;
  }
}
