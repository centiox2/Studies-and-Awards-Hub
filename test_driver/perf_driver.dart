// Writes build/perf/summary.md from integration_test/perf_test.dart's
// timelines: frame times per action, and the widgets that took longest to
// build or lay out.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_driver/flutter_driver.dart' as driver;
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  responseDataCallback: (data) async {
    if (data == null) return;
    final memory = (data.remove('memory') as Map?) ?? const {};
    final out = Directory('build/perf')..createSync(recursive: true);
    final lines = <String>[
      '| action | frames | avg build ms | worst build ms | avg raster ms | '
          'worst raster ms | janky (>16ms) |',
      '|---|---|---|---|---|---|---|',
    ];
    final widgets = <String, (double, int)>{};
    final byAction = <String, Map<String, double>>{};
    for (final entry in data.entries) {
      final value = (entry.value as Map).cast<String, dynamic>();
      // Only its frames were timed, not each widget.
      final framesOnly = value.containsKey('frame_build_times');
      final timeline = driver.Timeline.fromJson(
        framesOnly ? const {'traceEvents': <Object?>[]} : value,
      );
      final Map<String, dynamic> j;
      try {
        j = framesOnly
            ? value
            : driver.TimelineSummary.summarize(timeline).summaryJson;
      } on StateError {
        // Too short for a frame to be drawn: the other actions still count.
        lines.add('| ${entry.key} | 0 | | | | | |');
        continue;
      }
      double ms(String key) => ((j[key] as num?) ?? 0).toDouble();
      final janky =
          ms('missed_frame_build_budget_count') +
          ms('missed_frame_rasterizer_budget_count');
      lines.add(
        '| ${entry.key} | ${j['frame_count']} | '
        '${ms('average_frame_build_time_millis').toStringAsFixed(1)} | '
        '${ms('worst_frame_build_time_millis').toStringAsFixed(1)} | '
        '${ms('average_frame_rasterizer_time_millis').toStringAsFixed(1)} | '
        '${ms('worst_frame_rasterizer_time_millis').toStringAsFixed(1)} | '
        '${janky.toInt()} |',
      );
      // Complete events (B/E pairs) by name: widget builds and layouts.
      final open = <String, List<int>>{};
      final mine = byAction[entry.key] = {};
      for (final e in timeline.events ?? const <driver.TimelineEvent>[]) {
        final name = e.name ?? '';
        final ts = e.timestampMicros ?? 0;
        if (e.phase == 'B') {
          (open[name] ??= []).add(ts);
        } else if (e.phase == 'E') {
          final starts = open[name];
          if (starts == null || starts.isEmpty) continue;
          final dur = (ts - starts.removeLast()) / 1000;
          if (_engine.contains(name)) continue;
          final w = widgets[name] ?? (0.0, 0);
          widgets[name] = (w.$1 + dur, w.$2 + 1);
          mine[name] = (mine[name] ?? 0) + dur;
        } else if (e.phase == 'X') {
          final dur = (e.duration?.inMicroseconds ?? 0) / 1000;
          if (_engine.contains(name)) continue;
          final w = widgets[name] ?? (0.0, 0);
          widgets[name] = (w.$1 + dur, w.$2 + 1);
          mine[name] = (mine[name] ?? 0) + dur;
        }
      }
    }
    final top = widgets.entries.toList()
      ..sort((a, b) => b.value.$1.compareTo(a.value.$1));
    lines
      ..add('')
      ..add('## Memory after each step (MB)')
      ..add([for (final e in memory.entries) '${e.key} ${e.value}'].join(', '))
      ..add('')
      ..add('## Longest builds and layouts (inclusive, all actions)')
      ..add('| name | total ms | count |')
      ..add('|---|---|---|');
    for (final w in top.take(80)) {
      lines.add(
        '| ${w.key} | ${w.value.$1.toStringAsFixed(1)} | ${w.value.$2} |',
      );
    }
    lines
      ..add('')
      ..add('## Per action: top 12');
    for (final MapEntry(key: action, value: m) in byAction.entries) {
      final t = m.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      lines.add(
        '- **$action**: ${t.take(12).map((e) => '${e.key} ${e.value.toStringAsFixed(0)}').join(', ')}',
      );
    }
    File('${out.path}/summary.md').writeAsStringSync('${lines.join('\n')}\n');
    File('${out.path}/raw_keys.json')
        .writeAsStringSync(jsonEncode(data.keys.toList()));
    stdout.writeln(lines.join('\n'));
  },
);

/// Engine and framework phases (not a particular widget).
const _engine = {
  'Animator::BeginFrame',
  'Frame',
  'VSYNC',
  'GPURasterizer::Draw',
  'Rasterizer::DoDraw',
  'Rasterizer::DrawToSurfaces',
  'PipelineProduce',
  'PipelineConsume',
};
