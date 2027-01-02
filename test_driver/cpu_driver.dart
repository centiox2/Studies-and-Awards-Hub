// Writes build/perf/summary.md from integration_test/cpu_test.dart: the
// processor's time for each thing, and where it went.
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  timeout: const Duration(minutes: 15),
  responseDataCallback: (data) async {
    if (data == null) return;
    final urls = data.remove('urls') as List? ?? const [];
    final lines = [
      '| what | seconds | processor ms | % of a core | of it the UI thread ms '
          '| pictures |',
      '|---|---|---|---|---|---|',
      for (final MapEntry(:key, value: Map v) in data.entries)
        '| $key | ${((v['took'] as num) / 1000).toStringAsFixed(1)} '
            '| ${(v['cpu'] as num).round()} '
            '| ${((v['cpu'] as num) / (v['took'] as num) * 100).toStringAsFixed(1)} '
            '| ${(v['ui'] as num).round()} | ${v['frames']} |',
    ];
    final table = '${lines.join('\n')}\n';
    final more = [
      for (final MapEntry(:key, value: Map v) in data.entries) ...[
        '',
        '**$key**, in the app\'s own functions (with what they call):',
        for (final f in v['ours'] as List) '- $f',
        '',
        '$key, in themselves:',
        for (final f in v['self'] as List) '- $f',
      ],
    ].join('\n');
    Directory('build/perf').createSync(recursive: true);
    File('build/perf/summary.md')
        .writeAsStringSync('$table$more\n\n${urls.join('\n')}\n');
    stdout.writeln(table);
  },
);
