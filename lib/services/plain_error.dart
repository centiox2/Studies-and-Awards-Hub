import '../database/database.dart' show DatabaseExceptionApp;
import 'account_services.dart' show describeAccountError;
import 'cloud/cloud_api.dart' show CloudException;
import 'converter/converter_problem.dart' show ConverterProblem;
import 'error_reporter.dart';
import 'receipts/receipt_numbers.dart' show ReceiptRefused;

/// What went wrong with something done on this device (a file, an export, a
/// PDF), in words for the person who did it: never the error's own, which
/// say nothing to them. It's in the diagnostic log, by [where].
String plainError(String where, Object e) {
  if (e is CloudException) return describeAccountError(e);
  ErrorReporter.shown(where, e);
  // The app's own refusals are already in plain words.
  if (e is DatabaseExceptionApp) return e.message;
  if (e is ConverterProblem) return e.message;
  if (e is ReceiptRefused) return e.message;
  if (e is FormatException) {
    return 'The file isn’t in a form the app can read.';
  }
  // By name: the browser has no files of this kind.
  final kind = '${e.runtimeType}';
  if (kind.contains('FileSystem') || kind.startsWith('Path')) {
    return 'The file couldn’t be opened or saved. If it’s open in another '
        'program, close it there and try again.';
  }
  return 'Something went wrong in the app. Try again; what happened is in the '
      'log under Settings › Help.';
}
