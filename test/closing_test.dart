import 'dart:async';

import 'package:client_tracker/services/app_diagnostic_log.dart';
import 'package:client_tracker/services/closing.dart';
import 'package:client_tracker/services/error_reporter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(Closing.again);
  tearDown(() {
    Closing.again();
    Closing.steps = const [];
  });

  test(
    'closing lets go of everything in order, once, whatever fails',
    () async {
      final done = <String>[];
      Closing.steps = [
        () async {
          await Future<void>.delayed(Duration.zero);
          done.add('window');
        },
        () => throw StateError('a step that fails'),
        () => done.add('database'),
      ];
      await Closing.run();
      await Closing.run();
      expect(done, ['window', 'database']);
    },
  );

  testWidgets('a step that hangs does not keep the app open', (tester) async {
    final done = <String>[];
    Closing.steps = [() => Completer<void>().future, () => done.add('after')];
    var ended = false;
    unawaited(Closing.run().then((_) => ended = true));
    await tester.pump(Closing.longest * 3);
    await tester.pump(Closing.longest * 3);
    expect(done, ['after']);
    expect(ended, isTrue);
  });

  test(
    'what still fires while everything closes is not an app error',
    () async {
      final before = AppDiagnosticLog.recent.length;
      await Closing.run();
      ErrorReporter.record(StateError('the database is closed'), null);
      expect(AppDiagnosticLog.recent.length, before);
    },
  );
}
