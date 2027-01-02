// Writes build/perf/summary.md from integration_test/data_test.dart.
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  timeout: const Duration(minutes: 15),
  responseDataCallback: (data) async {
    if (data == null) return;
    final table = [
      '| what | |',
      '|---|---|',
      for (final MapEntry(:key, :value) in data.entries)
        '| $key | ${(value as num).toStringAsFixed(value < 10 ? 2 : 0)} |',
      '',
    ].join('\n');
    Directory('build/perf').createSync(recursive: true);
    File('build/perf/summary.md').writeAsStringSync(table);
    stdout.writeln(table);
  },
);
