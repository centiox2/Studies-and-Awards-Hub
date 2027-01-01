// Writes lib/services/usage/usage_words.dart: the names the app's own source
// gives its buttons, fields and lists ("board-add"). Counting how the app is
// used (docs/app-insights.md) keeps a press only as one of these, so a name,
// a number or anything typed that is part of a key never leaves the device.
//
//   dart run tool/usage_words.dart          writes it
//   dart run tool/usage_words.dart --check  fails if it's out of date (CI)
import 'dart:io';

const _out = 'lib/services/usage/usage_words.dart';

/// 'board-add', 'board-card-$id' (kept as board-card).
final _joined = RegExp(r"'([a-z][a-z0-9]*(?:-[a-zA-Z0-9]+)+)-?(?=\$|')");

/// ValueKey('help')
final _keys = RegExp(
  r"ValueKey(?:<String>)?\(\s*'([a-z][a-zA-Z0-9]{2,40})-?(?=\$|')",
);

void main(List<String> args) {
  final words = <String>{};
  for (final f in Directory('lib').listSync(recursive: true)) {
    final path = f.path.replaceAll('\\', '/');
    if (f is! File || !path.endsWith('.dart') || path == _out) continue;
    final source = f.readAsStringSync();
    for (final pattern in [_joined, _keys]) {
      for (final m in pattern.allMatches(source)) {
        final word = m[1]!;
        if (word.length <= 50) words.add(word);
      }
    }
  }
  final sorted = words.toList()..sort();
  final text =
      '''
// Written by `dart run tool/usage_words.dart` (CI checks it is up to date).

/// Every name the app's source gives a control, one a line: all that a press
/// can be counted as. One text, looked through when needed, so it takes next
/// to no memory.
const usageWords = r\'\'\'

${sorted.join('\n')}
\'\'\';
''';
  final file = File(_out);
  if (args.contains('--check')) {
    final old = file.existsSync()
        ? file.readAsStringSync().replaceAll('\r\n', '\n')
        : '';
    if (old != text) {
      stderr.writeln(
        '$_out is out of date: run `dart run tool/usage_words.dart` and commit it.',
      );
      exit(1);
    }
    stdout.writeln('$_out is up to date (${sorted.length} names).');
    return;
  }
  file.writeAsStringSync(text);
  stdout.writeln('Wrote $_out (${sorted.length} names).');
}
