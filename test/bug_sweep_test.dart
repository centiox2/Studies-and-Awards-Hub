// The bug sweep (item 85): on every page, at phone and desktop size, with
// sample data and with nothing (and the online service failing), tap every
// button, link and row one by one, then every button in what that opened,
// and note anything that goes wrong: an error, an overflow, something that
// never finishes loading.
//
// It takes a while, so it runs on request:
//   BUG_SWEEP=1 flutter test test/bug_sweep_test.dart
// Optionally only some pages or modes: SWEEP_TABS=revenue,todo
// SWEEP_MODES=phone-full. The findings go to tool/sweep/<mode>.txt.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/ai_summary_service.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/student_history.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/kept_pages.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_summary_test.dart' show templateFixture;
import 'app_fixtures.dart';
import 'test_helpers.dart';

final _env = Platform.environment;
final _on = _env['BUG_SWEEP'] == '1';

/// Taps that would leave the page for good, or open the system.
final _skip = RegExp(
  r'sign out|log out|lock|quit|exit|delete all|erase|reset everything|'
  r'restore|import|upload|choose file|pick',
  caseSensitive: false,
);

const _maxPerPage = 260;

class _Candidate {
  _Candidate(this.element, this.label);
  final Element element;
  final String label;
}

String _textIn(Element root) {
  String? found;
  void visit(Element e) {
    if (found != null) return;
    final w = e.widget;
    // An icon draws its symbol as text: named separately below.
    if (w is Icon) return;
    // Icons inside text read as U+FFFC: left out.
    String clean(String t) => t.replaceAll('￼', '').trim();
    if (w is Text && clean(w.data ?? w.textSpan?.toPlainText() ?? '') != '') {
      found = clean(w.data ?? w.textSpan!.toPlainText());
      return;
    }
    if (w is RichText && clean(w.text.toPlainText()) != '') {
      found = clean(w.text.toPlainText());
      return;
    }
    if (w is Tooltip && (w.message ?? '') != '') {
      found = w.message;
      return;
    }
    e.visitChildren(visit);
  }

  visit(root);
  if (found == null) {
    void icon(Element e) {
      if (found != null) return;
      if (e.widget is Icon) {
        found = 'icon:${(e.widget as Icon).icon?.codePoint.toRadixString(16)}';
        return;
      }
      e.visitChildren(icon);
    }

    icon(root);
  }
  final t = (found ?? '?').replaceAll('\n', ' ');
  return t.length > 48 ? '${t.substring(0, 48)}…' : t;
}

String _label(Element e) {
  final w = e.widget;
  final key = w.key;
  final keyText = key is ValueKey ? 'key=${key.value} ' : '';
  String? tip;
  if (w is IconButton) tip = w.tooltip;
  if (w is PopupMenuButton) tip = w.tooltip;
  if (w is FloatingActionButton) tip = w.tooltip;
  final kind = switch (w) {
    IconButton() => 'IconButton',
    ButtonStyleButton() => 'Button',
    PopupMenuButton() => 'Menu',
    FloatingActionButton() => 'FAB',
    ListTile() => 'ListTile',
    Checkbox() => 'Checkbox',
    Switch() => 'Switch',
    _ => w.runtimeType.toString().split('<').first,
  };
  return '$kind[$keyText${tip ?? _textIn(e)}]';
}

bool _tappable(Widget w) => switch (w) {
  IconButton(:final onPressed) => onPressed != null,
  ButtonStyleButton(:final onPressed) => onPressed != null,
  FloatingActionButton(:final onPressed) => onPressed != null,
  PopupMenuButton(:final enabled) => enabled,
  ListTile(:final onTap, :final enabled) => enabled && onTap != null,
  Checkbox(:final onChanged) => onChanged != null,
  Switch(:final onChanged) => onChanged != null,
  InkResponse(:final onTap) => onTap != null,
  GestureDetector(:final onTap) => onTap != null,
  _ => false,
};

bool _control(Widget w) =>
    w is IconButton ||
    w is ButtonStyleButton ||
    w is FloatingActionButton ||
    w is PopupMenuButton ||
    w is ListTile ||
    w is Checkbox ||
    w is Switch;

void main() {
  final tabs = (_env['SWEEP_TABS'] ?? '').split(',').where((t) => t != '');
  final modes = (_env['SWEEP_MODES'] ?? '').split(',').where((t) => t != '');
  for (final (mode, size, full) in [
    ('phone-full', const Size(390, 844), true),
    ('desktop-full', const Size(1440, 1000), true),
    ('phone-empty', const Size(390, 844), false),
    ('desktop-empty', const Size(1440, 1000), false),
  ]) {
    if (modes.isNotEmpty && !modes.contains(mode)) continue;
    testWidgets('bug sweep: $mode', skip: !_on, (tester) async {
      final report = <String>[];
      final seenShell = <String>{};
      for (final tab in AppTab.values) {
        if (tab == AppTab.news) continue; // online only; news_test covers it
        if (tabs.isNotEmpty && !tabs.contains(tab.name)) continue;
        report.addAll(
          await _sweepPage(tester, tab, size, full, seenShell, mode),
        );
      }
      // Delayed work the pages started (a retry, a toast's timer) runs
      // out before the test ends.
      await tester.pump(const Duration(minutes: 10));
      final out = File('tool/sweep/$mode.txt')..createSync(recursive: true);
      out.writeAsStringSync('${report.join('\n')}\n');
      debugPrint(
        'SWEEP $mode: ${report.where((l) => l.startsWith('!')).length} '
        'problems, written to ${out.path}',
      );
    }, timeout: const Timeout(Duration(hours: 2)));
  }
}

Future<List<String>> _sweepPage(
  WidgetTester tester,
  AppTab tab,
  Size size,
  bool full,
  Set<String> seenShell,
  String mode,
) async {
  final lines = <String>['== ${tab.name}'];
  final problems = <String>[];
  final errors = <String>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (d) {
    final text = d.exceptionAsString().split('\n').first;
    errors.add(text);
    // Where it happened, for the report.
    final where = (d.stack?.toString().split('\n') ?? const <String>[])
        .where((l) => l.contains('package:client_tracker/'))
        .take(2)
        .join(' ‹ ');
    if (where.isNotEmpty) errors.add('    at $where');
  };
  try {
    final today = DateUtils.dateOnly(DateTime.now());
    SharedPreferences.setMockInitialValues({
      if (full)
        'todo_list_device': jsonEncode({
          'team': 'Applications',
          'team_id': 1,
          'items': [
            TodoItem(
              id: 1,
              title: 'Call the embassy about visa documents',
              day: today,
              starred: true,
            ).toJson(),
            TodoItem(
              id: 2,
              title: 'Confirm outstanding university offer letters',
              day: today,
              due: today.subtract(const Duration(days: 1)),
            ).toJson(),
            TodoItem(
              id: 3,
              title: 'Prepare the weekly summary',
              day: today,
              team: true,
            ).toJson(),
          ],
        }),
    });
    final db = openInMemoryDatabase();
    if (full) seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;

    Never offline(String name, [Map<String, Object?>? p]) =>
        throw Exception('offline');
    Widget app() => ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        adminSessionProvider.overrideWith(SignedInSession.new),
        navTabProvider.overrideWith(() => InitialTab(tab)),
        accountsEnabledProvider.overrideWithValue(
          tab == AppTab.start ||
              tab == AppTab.dailyReports ||
              tab == AppTab.students ||
              tab == AppTab.aiSummary,
        ),
        if (full) reportViewProvider.overrideWithValue(sampleReportsStart()),
        dailyReportsProvider.overrideWithValue(
          DailyReportsService(
            full ? sampleReportCalls : (n, [p]) async => offline(n, p),
          ),
        ),
        studentsProvider.overrideWithValue(
          StudentsService(
            (call, [params]) async => !full
                ? offline(call)
                : call == 'students_notes'
                ? sampleStudentNotes
                : sampleStudents(seesAll: true),
          ),
        ),
        studentStageHistoryProvider.overrideWith(
          (ref) async => full
              ? [
                  for (var i = 0; i < 10; i++)
                    StudentStageDay(today.subtract(Duration(days: 10 - i)), {
                      StudentStage.active: 250 + i,
                      StudentStage.hold: 190 - i,
                      StudentStage.granted: 1,
                      StudentStage.closed: 105,
                    }),
                ]
              : throw Exception('offline'),
        ),
        aiSummaryAccessProvider.overrideWith((ref) async => true),
        aiSummariesProvider.overrideWith(
          (ref) async => full ? templateFixture() : throw Exception('offline'),
        ),
        aiSummarySettingsProvider.overrideWith(
          (ref) async => {
            'enabled': false,
            'configured': false,
            'model': 'gemini-3.8-flash',
            'users': [],
          },
        ),
      ],
      child: const ClientTrackerApp(),
    );
    await tester.pumpWidget(app());
    if (await _settle(tester) case final s?) problems.add('! open: $s');
    for (final e in errors) {
      problems.add('! open: $e');
    }
    errors.clear();

    ProviderContainer container() => ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    );

    /// The page as it opens (its first tab, nothing chosen), with the data
    /// as the taps so far left it.
    Future<void> reopen() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester);
      await tester.pumpWidget(app());
      await _settle(tester);
      errors.clear();
    }

    Future<void> reset() async {
      FocusManager.instance.primaryFocus?.unfocus();
      for (var i = 0; i < 6; i++) {
        final navs = find.byType(Navigator).evaluate().toList();
        if (navs.isEmpty) break;
        final root = (navs.first as StatefulElement).state as NavigatorState;
        if (!root.canPop()) break;
        root.pop();
        await _settle(tester);
      }
      if (container().read(navTabProvider) != tab) {
        container().read(navTabProvider.notifier).set(tab);
        await _settle(tester);
      }
    }

    bool routeOpen() {
      final navs = find.byType(Navigator).evaluate().toList();
      if (navs.isEmpty) return false;
      return ((navs.first as StatefulElement).state as NavigatorState).canPop();
    }

    /// What can be tapped now (a dialog, sheet or menu on top keeps the
    /// page from being tapped, so then only what it shows), each with a
    /// label that finds it again ("#2" for the second of the same name).
    List<_Candidate> candidates() {
      final found = <_Candidate>[];
      final taken = <Element>{};
      final count = <String, int>{};
      final top = routeOpen();
      final all = find
          .byWidgetPredicate(_tappable, skipOffstage: true)
          .hitTestable()
          .evaluate();
      for (final e in all) {
        var nested = false;
        var onPage = false;
        e.visitAncestorElements((a) {
          // Inside a button, menu or row: part of that one tap. (A tap
          // area round a whole list doesn't hide what is in it.)
          if (taken.contains(a) && _control(a.widget)) nested = true;
          if (a.widget is KeptPages) onPage = true;
          return true;
        });
        if (nested) continue;
        taken.add(e);
        var label = _label(e);
        if (!top && !onPage) label = 'shell:$label';
        final n = count[label] = (count[label] ?? 0) + 1;
        found.add(_Candidate(e, n == 1 ? label : '$label#$n'));
      }
      return found;
    }

    Future<bool> tapLabel(String label) async {
      final c = candidates().where((c) => c.label == label);
      if (c.isEmpty) return false;
      final target = c.first.element;
      await tester.tap(
        find.byElementPredicate((e) => identical(e, target)),
        warnIfMissed: false,
      );
      return true;
    }

    final queue = <List<String>>[
      for (final c in candidates()) [c.label],
    ];
    final done = <String>{};
    final openedFrom = <String>{};
    var taps = 0;
    while (queue.isNotEmpty && taps < _maxPerPage) {
      final path = queue.removeAt(0);
      final key = path.join(' › ');
      if (!done.add(key)) continue;
      final last = path.last;
      if (_skip.hasMatch(last)) {
        lines.add('  skipped $key');
        continue;
      }
      if (last.startsWith('shell:')) {
        if (!seenShell.add(last)) continue;
      }
      await reset();
      // Moved on (another tab of the page, a view chosen): open it afresh.
      if (!candidates().any((c) => c.label == path.first)) await reopen();
      // Get there: each step taps something in what the one before opened.
      var reached = true;
      var why = '';
      for (final step in path) {
        final hit = await _guard(() => tapLabel(step));
        if (hit != true) {
          reached = false;
          why = hit == null
              ? 'tap failed at $step'
              : 'not found: $step among '
                    '${candidates().map((c) => c.label).take(6).join(', ')}';
          break;
        }
        taps++;
        final slow = await _settle(tester);
        if (step != path.last) {
          if (!routeOpen()) {
            why = 'nothing opened after $step';
            reached = false;
            break;
          }
        } else if (slow != null) {
          problems.add('! $key: $slow');
        }
      }
      if (!reached) {
        lines.add('  gone $key ($why)');
        errors.clear();
        continue;
      }
      lines.add('  tapped $key');
      final caught = tester.takeException();
      if (caught != null) errors.add('$caught'.split('\n').first);
      for (final e in errors) {
        problems.add(e.startsWith('    ') ? e : '! $key: $e');
      }
      errors.clear();
      // What it opened (a dialog, sheet, menu or page): its buttons, once.
      final opened = routeOpen();
      if (opened && path.length < 3 && openedFrom.add(key)) {
        for (final c in candidates()) {
          queue.add([...path, c.label]);
        }
      }
      // New things on the page itself (another tab of it, a row opened).
      if (path.length == 1 &&
          !opened &&
          container().read(navTabProvider) == tab) {
        for (final c in candidates()) {
          if (!done.contains(c.label)) queue.add([c.label]);
        }
      }
    }
    if (queue.isNotEmpty) {
      lines.add('  (stopped after $taps taps, ${queue.length} left)');
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
    db.close();
  } finally {
    FlutterError.onError = previous;
    tester.view.reset();
  }
  // Duplicates (the same error from many taps) once, with how often.
  final counts = <String, int>{};
  for (final p in problems) {
    counts[p] = (counts[p] ?? 0) + 1;
  }
  debugPrint('SWEEP $mode ${tab.name}: ${counts.length} problems');
  return [
    ...lines.take(1),
    for (final MapEntry(:key, :value) in counts.entries)
      value > 1 ? '$key  (×$value)' : key,
    ...lines.skip(1),
  ];
}

/// Errors a tap throws outside Flutter (in a callback's Future).
Future<T?> _guard<T>(Future<T> Function() run) async {
  final done = Completer<T?>();
  runZonedGuarded(
    () async {
      try {
        done.complete(await run());
      } catch (e) {
        FlutterError.reportError(FlutterErrorDetails(exception: e));
        if (!done.isCompleted) done.complete(null);
      }
    },
    (e, s) {
      FlutterError.reportError(FlutterErrorDetails(exception: e, stack: s));
    },
  );
  return done.future;
}

/// Lets the tap finish; says so when it never does (something keeps
/// moving or loading for more than ten seconds).
Future<String?> _settle(WidgetTester tester) async {
  try {
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 10),
    );
    return null;
  } on FlutterError catch (e) {
    if (!'$e'.contains('timed out')) rethrow;
    final moving = SchedulerBinding.instance.transientCallbackCount;
    await tester.pump(const Duration(seconds: 1));
    return 'still moving after 10 s ($moving animations)';
  }
}
