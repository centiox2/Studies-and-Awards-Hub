import 'toaster.dart';

/// Browsers: no desktop notifications.
Future<DesktopToaster?> openDesktopToaster({
  void Function(String? link)? onTap,
}) async => null;

Future<void> clearDesktopToasts() async {}
