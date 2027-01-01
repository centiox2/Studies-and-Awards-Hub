import 'dart:io';

import 'app_diagnostic_log.dart';
import 'app_info.dart';
import 'error_reporter.dart';

/// Notices that the last run stopped without being closed (a crash nothing
/// could catch, or frozen until it was ended): a small file is there while
/// the app is open on screen, and gone once it is closed or out of sight.
/// Found at the next start, that is reported with the last things done.
///
/// A computer that is switched off at the wall looks the same, which is why
/// these are listed but don't alert anyone.
class RunWatch {
  RunWatch(this.file);

  final File file;

  /// The one of this run (none in tests, browsers and when it can't be
  /// kept).
  static RunWatch? active;

  bool _open = false;

  /// Looks at what the last run left, then marks this one as open. [trail]:
  /// the end of the log as the last run left it.
  void start(List<String> trail) {
    active = this;
    try {
      if (file.existsSync()) {
        final version = file.readAsStringSync().trim();
        ErrorReporter.endedUnexpectedly(
          version: version.length > 20 ? '' : version,
          at: file.lastModifiedSync(),
          trail: trail,
        );
      }
    } catch (_) {}
    open();
  }

  /// On screen.
  void open() {
    if (_open) return;
    _open = true;
    try {
      file.writeAsStringSync(AppInfo.version);
    } catch (_) {}
  }

  /// Closed, or out of sight: being ended now is nothing unusual.
  void closed() {
    if (!_open) return;
    _open = false;
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }
}
