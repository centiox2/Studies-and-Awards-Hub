// Writes build/perf/summary.md from integration_test/memory_test.dart.
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  responseDataCallback: (data) async {
    final lines = (data?['memory'] as List?)?.join('\n') ?? 'Nothing measured.';
    final out = Directory('build/perf')..createSync(recursive: true);
    File('${out.path}/summary.md').writeAsStringSync('$lines\n');
    stdout.writeln(lines);
  },
);
