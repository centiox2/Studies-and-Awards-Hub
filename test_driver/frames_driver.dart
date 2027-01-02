// Writes build/perf/summary.md from integration_test/frames_test.dart.
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  timeout: const Duration(minutes: 20),
  responseDataCallback: (data) async {
    if (data == null) return;
    final skipped = (data.remove('skipped') as List?) ?? const [];
    String three(Object? of) =>
        [for (final n in of! as List) (n as num).toStringAsFixed(1)]
            .join(' / ');
    final lines = [
      '| what | frames | build ms: middle / 9 in 10 / worst | '
          'paint ms: middle / 9 in 10 / worst | late build | late paint | '
          'missed | first answer ms | scrolled px |',
      '|---|---|---|---|---|---|---|---|---|',
      for (final MapEntry(:key, :value) in data.entries)
        if (value is Map)
          '| $key | ${value['frames']} | ${three(value['build'])} | '
              '${three(value['paint'])} | ${value['late build']} | '
              '${value['late paint']} | ${value['missed']} | '
              '${(value['answer'] as num?)?.toStringAsFixed(0) ?? ''} | '
              '${(value['moved'] as num?)?.toStringAsFixed(0) ?? ''} |',
      '',
      if (skipped.isNotEmpty) 'Not timed: ${skipped.join(', ')}',
      '',
      '## Where the time went',
      for (final MapEntry(:key, :value) in data.entries)
        if (value is Map) ...[
          '',
          '### $key',
          for (final f in value['busiest'] as List) '- $f',
        ],
      '',
    ].join('\n');
    Directory('build/perf').createSync(recursive: true);
    File('build/perf/summary.md').writeAsStringSync(lines);
    stdout.writeln(lines);
  },
);
