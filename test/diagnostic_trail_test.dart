import 'package:client_tracker/screens/settings/about_section.dart';
import 'package:client_tracker/services/account_services.dart';
import 'package:client_tracker/services/app_diagnostic_log.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/diagnostic_trail.dart';
import 'package:client_tracker/services/error_reporter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The more detailed diagnostic log: routine checks summed up instead of
/// filling the log, what was tapped and opened, errors people were shown,
/// and problem reports that come with what led to them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppDiagnosticLog.initialize();
  });

  Iterable<DiagnosticEntry> latest(DiagnosticEvent event) =>
      AppDiagnosticLog.recent.where((e) => e.event == event);

  test('routine checks are counted, not listed; others are listed', () {
    for (var i = 0; i < 3; i++) {
      AppDiagnosticLog.request('report_badge')!.finish();
    }
    expect(
      AppDiagnosticLog.recent.where((e) => e.detail.contains('report_badge')),
      isEmpty,
    );
    AppDiagnosticLog.request('report_save')!.finish();
    expect(
      latest(DiagnosticEvent.rpcSucceeded).first.detail,
      startsWith('report_save · request #'),
    );
    // A failure: the routine count so far is written first, then it.
    AppDiagnosticLog.request('report_list')!.finish(failure: 'timeout');
    final summary = latest(DiagnosticEvent.routineSummary).first;
    expect(summary.detail, contains('report_badge ×3'));
    final failed = latest(DiagnosticEvent.rpcFailed).first;
    expect(failed.detail, contains('report_list'));
    expect(failed.detail, contains('timeout'));
    expect(
      AppDiagnosticLog.recent.indexOf(failed),
      lessThan(AppDiagnosticLog.recent.indexOf(summary)),
    );
    expect(DiagnosticEvent.rpcSlow.warning, isTrue);
  });

  test('only keys without names are kept', () {
    expect(AppDiagnosticLog.safeKey('delete-report'), 'delete-report');
    expect(AppDiagnosticLog.safeKey('board-card-42'), 'board-card-42');
    expect(AppDiagnosticLog.safeKey('page-dailyReports'), 'page-dailyReports');
    expect(AppDiagnosticLog.safeKey('report-student-chip-Cara Kaplan'), null);
    expect(AppDiagnosticLog.safeKey('report-helper-Grace'), null);
    expect(AppDiagnosticLog.safeKey('Save'), null);
  });

  testWidgets('taps on keyed controls and dialogs opening are logged', (
    tester,
  ) async {
    DiagnosticTrail.install();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [DiagnosticRouteObserver()],
        home: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Offstage(
                  child: SizedBox(key: ValueKey('hidden-thing'), height: 40),
                ),
                Builder(
                  builder: (context) => FilledButton(
                    key: const ValueKey('open-thing'),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const AlertDialog(title: Text('Hi')),
                    ),
                    child: const Text('Open the thing'),
                  ),
                ),
                KeyedSubtree(
                  key: const ValueKey('student-list'),
                  child: TextButton(
                    key: const ValueKey('student-Ben Mwangi'),
                    onPressed: () {},
                    child: const Text('Ben Mwangi'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // Pages kept hidden behind this one are passed over.
    expect(
      DiagnosticTrail.keyAt(
        tester.getCenter(find.byKey(const ValueKey('open-thing'))),
      ),
      'open-thing',
    );
    // A name in a key isn't kept: the safe key around it is.
    expect(
      DiagnosticTrail.keyAt(
        tester.getCenter(find.byKey(const ValueKey('student-Ben Mwangi'))),
      ),
      'student-list',
    );
    await tester.tap(find.byKey(const ValueKey('open-thing')));
    await tester.pumpAndSettle();
    expect(latest(DiagnosticEvent.tapped).first.detail, 'open-thing');
    expect(latest(DiagnosticEvent.routeOpened).first.detail, 'DialogRoute');
    expect(
      AppDiagnosticLog.recent.any((e) => e.detail.contains('Open the thing')),
      isFalse,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(latest(DiagnosticEvent.routeClosed).first.detail, 'DialogRoute');
    // Let the log's write timer run.
    await tester.pump(const Duration(seconds: 4));
  });

  test('a fault someone is shown is reported with what led to it; a '
      'refusal from the server only goes in the log', () async {
    final sent = <Map<String, Object?>>[];
    ErrorReporter.send = (r) async {
      sent.add(r);
      return true;
    };
    addTearDown(() => ErrorReporter.send = null);
    AppDiagnosticLog.record(DiagnosticEvent.pageOpened, 'dailyReports');
    AppDiagnosticLog.recordTrail(DiagnosticEvent.tapped, 'confirm-changes');

    ErrorReporter.shown('daily_reports', CloudException('not_allowed'));
    expect(sent, isEmpty);
    expect(
      latest(DiagnosticEvent.errorShown).first.detail,
      'daily_reports · CloudException · not_allowed',
    );

    Object? fault;
    try {
      final Object v = 3;
      // ignore: unused_local_variable
      final s = v as String;
    } catch (e) {
      fault = e;
    }
    ErrorReporter.shown('daily_reports', fault!);
    ErrorReporter.shown('daily_reports', fault); // redrawn: once
    await Future<void>.delayed(Duration.zero);
    expect(sent, hasLength(1));
    final r = sent.single;
    expect(r['source'], 'handled');
    expect(r['message'], startsWith('_TypeError: int is not String'));
    final context = r['context']! as String;
    expect(context, contains('session ${AppDiagnosticLog.session}'));
    expect(context, contains('page dailyReports'));
    expect(context, contains('Tapped: confirm-changes'));
  });

  testWidgets('Problems shows how it was caught and what led to it', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    Future<Object?> call(String name, [Map<String, Object?>? _]) async =>
        name == 'error_list'
        ? [
            {
              'message': '_TypeError: Null is not String',
              'stack':
                  '_TaskDetailState._build · package:client_tracker/x.dart',
              'count': 1,
              'app_version': '3.12.2',
              'platform': 'windows',
              'source': 'handled',
              'context':
                  'session abc123 · page dailyReports\n\n'
                  '10:01:02 Tapped: confirm-changes',
            },
          ]
        : null;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          errorsServiceProvider.overrideWithValue(ErrorsService(call)),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: AboutSection(online: true)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Shown as a message'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('problem-0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('What led to it:'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('copy-problem-0')));
    await tester.pumpAndSettle();
    expect(copied, contains('Tapped: confirm-changes'));
  });
}
