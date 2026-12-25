/// Runs a [ConvertJob] away from the screen, with progress and Cancel: in
/// its own isolate, or in turns with the screen in a browser.
library;

export 'convert_runner_web.dart' if (dart.library.io) 'convert_runner_io.dart';
