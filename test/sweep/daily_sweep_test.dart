// A bug sweep of Daily reports: every button on each view is pressed (in
// a fresh app each time) against a pretend online database, and what
// happens is kept: errors, overflowing layouts and a screenshot of each
// result, for a person to look through.
//
//   UI_SWEEP=1 flutter test test/sweep/daily_sweep_test.dart \
//     --update-goldens [--plain-name <surface>]
//
// Screenshots go to tool/shots/sweep/<surface>/; a summary of what each
// press did goes to tool/shots/sweep/<surface>.txt. Not part of the
// normal test run (it takes a while and only reports).
import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_test/flutter_test.dart' as tw show testWidgets;
import 'package:shared_preferences/shared_preferences.dart';

import '../app_fixtures.dart';
import '../test_helpers.dart';

final _on = Platform.environment['UI_SWEEP'] == '1';
final _today = DateUtils.dateOnly(DateTime.now());
String _key(DateTime d) => d.toIso8601String().substring(0, 10);

const _people = [
  ReportPerson(id: 1, fullName: 'Amina Wanjiku', departmentId: 1),
  ReportPerson(id: 2, fullName: 'Ellis Ndegwa', departmentId: 1),
  ReportPerson(id: 3, fullName: 'Grace Otieno', departmentId: 1),
  ReportPerson(id: 4, fullName: 'Brian Kamau', departmentId: 2),
];
const _mentionable = [
  MentionPerson(2, 'Ellis Ndegwa', 'ellis'),
  MentionPerson(3, 'Grace Otieno', 'grace'),
  MentionPerson(4, 'Brian Kamau', 'brian'),
];

/// The pretend online database: answers every Daily reports call, and
/// remembers changes, so a press shows what it would really do.
class _Backend {
  _Backend() {
    for (final t in _seed()) {
      tasks[t.id!] = t;
    }
  }

  final tasks = <int, ActivityReport>{};
  final calls = <String>[];
  var _next = 100;
  final comments = <int, List<Map<String, Object?>>>{
    1: [
      {
        'id': 1,
        'body': 'Ellis, can you check the @grace transcript first?',
        'created_at': DateTime.now()
            .subtract(const Duration(hours: 2))
            .toUtc()
            .toIso8601String(),
        'kind': 'comment',
        'user_id': 1,
        'user_name': 'Amina Wanjiku',
      },
      {
        'id': 2,
        'body': 'Done, it is in the shared folder.',
        'created_at': DateTime.now()
            .subtract(const Duration(hours: 1))
            .toUtc()
            .toIso8601String(),
        'kind': 'comment',
        'user_id': 2,
        'user_name': 'Ellis Ndegwa',
      },
      {
        'id': 3,
        'body': _key(_today.add(const Duration(days: 1))),
        'created_at': DateTime.now()
            .subtract(const Duration(minutes: 30))
            .toUtc()
            .toIso8601String(),
        'kind': 'due_changed',
        'user_id': 1,
        'user_name': 'Amina Wanjiku',
      },
    ],
  };

  static List<ActivityReport> _seed() => [
    ActivityReport(
      id: 1,
      userId: 1,
      userName: 'Amina Wanjiku',
      departmentId: 1,
      description: 'Follow up outstanding university application documents',
      details:
          'Ask the registrar for the two missing transcripts and the '
          'English test results.',
      reference: 'Student tracker: Ben Mwangi\nStudent tracker: Ivy Bungei',
      dueDate: _today,
      dueMinute: 15 * 60,
      status: ReportStatus.inProgress,
      urgency: TaskUrgency.high,
      pinnedBy: const [1],
      checklist: const [
        CheckItem(id: 'a', text: 'Email the registrar', done: true),
        CheckItem(id: 'b', text: 'Call the student'),
        CheckItem(id: 'c', text: 'Upload to the portal'),
      ],
      helpers: const [MentionPerson(3, 'Grace Otieno', 'grace')],
      commentCount: 2,
      fileCount: 1,
      createdAt: DateTime.now().subtract(const Duration(days: 2)),
    ),
    ActivityReport(
      id: 2,
      userId: 1,
      userName: 'Amina Wanjiku',
      departmentId: 1,
      description: 'Confirm offer letter with the admissions team',
      dueDate: _today.subtract(const Duration(days: 1)),
      status: ReportStatus.blocked,
      urgency: TaskUrgency.high,
      blocker: 'Waiting for confirmation from the university',
    ),
    ActivityReport(
      id: 4,
      userId: 1,
      userName: 'Amina Wanjiku',
      departmentId: 1,
      description: 'Prepare visa checklist for Brian Sample',
      dueDate: _today.add(const Duration(days: 2)),
      assignedBy: 2,
      assignedByName: 'Ellis Ndegwa',
      reviewerId: 2,
      reviewerName: 'Ellis Ndegwa',
    ),
    ActivityReport(
      id: 5,
      userId: 1,
      userName: 'Amina Wanjiku',
      departmentId: 1,
      description: 'Update student file for Grace Otieno',
      status: ReportStatus.inProgress,
      review: ReviewState.returned,
      reviewedByName: 'Ellis Ndegwa',
      lastReviewNote: 'Add the passport expiry date',
    ),
    ActivityReport(
      id: 10,
      userId: 1,
      userName: 'Amina Wanjiku',
      departmentId: 1,
      description: 'Book the IELTS slot for the January intake',
      status: ReportStatus.waiting,
      blocker: 'The test centre',
      dueDate: _today.add(const Duration(days: 5)),
    ),
    ActivityReport(
      id: 7,
      userId: 3,
      userName: 'Grace Otieno',
      departmentId: 1,
      description: 'Prepare the Canada intake files',
      dueDate: _today,
      status: ReportStatus.inProgress,
      helpers: const [MentionPerson(1, 'Amina Wanjiku', 'amina')],
    ),
    ActivityReport(
      id: 3,
      userId: 1,
      userName: 'Amina Wanjiku',
      departmentId: 1,
      description: 'Submitted student visa application',
      date: _today,
      status: ReportStatus.done,
      review: ReviewState.submitted,
      outputs: const {'applications_submitted': 1},
      submittedAt: DateTime.now(),
    ),
    ActivityReport(
      id: 6,
      userId: 1,
      userName: 'Amina Wanjiku',
      departmentId: 1,
      description: 'Sent three offer letters to students',
      date: _today.subtract(const Duration(days: 1)),
      status: ReportStatus.done,
      review: ReviewState.approved,
      outputs: const {'offers_received': 3},
      commentCount: 2,
    ),
    ActivityReport(
      id: 8,
      userId: 3,
      userName: 'Grace Otieno',
      departmentId: 1,
      description: 'Call the three students waiting on visas',
      dueDate: _today.add(const Duration(days: 1)),
      assignedBy: 1,
      assignedByName: 'Amina Wanjiku',
    ),
    ActivityReport(
      id: 9,
      userId: 4,
      userName: 'Brian Kamau',
      departmentId: 2,
      description: 'Collected the bank statements for four students',
      date: _today,
      status: ReportStatus.done,
      review: ReviewState.submitted,
      reviewerId: 1,
      reviewerName: 'Amina Wanjiku',
      submittedAt: DateTime.now().subtract(const Duration(hours: 1)),
    ),
  ];

  ReportsMeta get meta => ReportsMeta(
    today: _today,
    myId: 1,
    myName: 'Amina Wanjiku',
    myDepartmentId: 1,
    scope: ReportScope.all,
    canAssign: true,
    departments: const [
      Department(
        id: 1,
        name: 'Applications',
        outputs: [
          OutputField('applications_submitted', 'Applications submitted'),
          OutputField('offers_received', 'Offers received'),
        ],
      ),
      Department(id: 2, name: 'Admissions'),
    ],
    people: _people,
    mentionable: _mentionable,
  );

  bool _mine(ActivityReport t) =>
      t.userId == 1 || t.helpers.any((h) => h.id == 1);

  ReportsStart start() => ReportsStart(
    meta: meta,
    badge: const ReportBadge(),
    tasks: [
      for (final t in tasks.values)
        if (_mine(t) && t.isOpen) t,
    ],
    submissions: [
      for (final t in tasks.values)
        if (t.userId == 1 && !t.isOpen) t,
    ],
  );

  Map<String, Object?> _change(int id, Map<String, Object?> j) {
    final t = ActivityReport.fromJson({...tasks[id]!.toJson(), ...j});
    tasks[id] = t;
    return t.toJson();
  }

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    calls.add(name);
    final v = p?['p_report'];
    final id = v is num ? v.toInt() : null;
    switch (name) {
      case 'report_save':
        final r = (p!['p_report']! as Map).cast<String, Object?>();
        final submit = r['submit'] == true;
        final tid = (r['id'] as num?)?.toInt() ?? _next++;
        final base = tasks[tid]?.toJson() ?? {'user_id': 1, 'id': tid};
        final j = {
          ...base,
          ...r,
          'id': tid,
          'user_id': r['user_id'] ?? base['user_id'] ?? 1,
          'collaborators': base['collaborators'] ?? [],
          if (submit) ...{
            'status': 'done',
            'review': 'submitted',
            'report_date': _key(_today),
            'submitted_at': DateTime.now().toUtc().toIso8601String(),
          },
        }..remove('submit');
        tasks[tid] = ActivityReport.fromJson(j);
        return tasks[tid]!.toJson();
      case 'report_withdraw':
        return _change(id!, {
          'review': 'none',
          'status': 'in_progress',
          'report_date': null,
        });
      case 'report_review':
        final ok = p!['p_decision'] == 'approved';
        return _change(id!, {
          'review': ok ? 'approved' : 'returned',
          if (!ok) 'status': 'in_progress',
          if (!ok) 'last_review_note': p['p_comment'],
          'reviewed_by_name': 'Amina Wanjiku',
        });
      case 'report_pin':
        final on = p!['p_on'] == true;
        final pins = [...tasks[id]!.pinnedBy]..remove(1);
        return _change(id!, {
          'pinned_by': [...pins, if (on) 1],
        });
      case 'report_checklist':
        return _change(id!, {'checklist': p!['p_items']});
      case 'report_collaborators_set':
        return _change(id!, {
          'collaborators': [
            for (final u in (p!['p_users'] as List).cast<int>())
              {
                'id': u,
                'full_name': _people.firstWhere((x) => x.id == u).fullName,
              },
          ],
        });
      case 'report_snooze':
        return _change(id!, {'snoozed_until': p!['p_until']});
      case 'report_open':
        return _change(id!, {
          'opened_at': DateTime.now().toUtc().toIso8601String(),
        });
      case 'report_delete':
        tasks.remove(id);
        return null;
      case 'report_reorder':
      case 'report_comment_delete':
      case 'report_file_delete':
      case 'report_notifications_read':
      case 'admin_delete_department':
      case 'admin_order_departments':
      case 'admin_set_department_members':
        return null;
      case 'report_comments':
        return comments[id] ?? [];
      case 'report_comment_add':
      case 'report_ask_time':
        (comments[id!] ??= []).add({
          'id': _next++,
          'body': p!['p_body'] ?? p['p_note'] ?? '',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'kind': 'comment',
          'user_id': 1,
          'user_name': 'Amina Wanjiku',
        });
        return comments[id];
      case 'report_history':
        return [
          {
            'action': 'created',
            'changed_at': DateTime.now()
                .subtract(const Duration(days: 2))
                .toUtc()
                .toIso8601String(),
            'changed_by': 1,
          },
        ];
      case 'report_files':
        return id == 1
            ? [
                {
                  'id': 1,
                  'report_id': 1,
                  'name': 'transcript-request.pdf',
                  'size': 182000,
                  'mime': 'application/pdf',
                  'user_id': 1,
                  'user_name': 'Amina Wanjiku',
                  'created_at': DateTime.now().toUtc().toIso8601String(),
                },
              ]
            : [];
      case 'report_file_get':
        return {'data': base64Encode(utf8.encode('%PDF-1.4 sample'))};
      case 'report_file_add':
        return {
          'id': _next++,
          'report_id': id,
          'name': p!['p_name'],
          'size': 10,
        };
      case 'report_list':
        return [for (final t in tasks.values) t.toJson(), ...sampleTeamTasks()];
      case 'report_week_summary':
        return [
          {
            'user_id': 3,
            'name': 'Grace Otieno',
            'department_name': 'Applications',
            'given': 3,
            'added': 2,
            'sent': 4,
            'on_time': 3,
            'approved': 3,
            'returned': 1,
            'open': 2,
            'late': 1,
            'late_tasks': [
              {
                'id': 8,
                'title': 'Call the three students',
                'due': _key(_today),
              },
            ],
          },
          {
            'user_id': 4,
            'name': 'Brian Kamau',
            'department_name': 'Admissions',
            'sent': 2,
            'on_time': 2,
            'approved': 1,
            'open': 1,
          },
        ];
      case 'report_remind':
        return 2;
      case 'report_nudge':
        return true;
      case 'report_badge':
        return {'unread': 1, 'to_review': 1};
      case 'admin_save_department':
        final d = (p!['p_department']! as Map).cast<String, Object?>();
        return {...d, 'id': d['id'] ?? _next++};
    }
    return sampleReportCalls(name, p);
  }
}

class _Start extends ReportStartNotifier {
  _Start(this.backend);
  final _Backend backend;

  @override
  ReportsStart? build() {
    ref.watch(reportsChangedProvider);
    return backend.start();
  }

  @override
  Future<void> refresh() async => state = backend.start();
}

/// What a press did.
class _Result {
  _Result(this.label);
  final String label;
  final errors = <String>[];
  String? note;
}

void main() {
  if (!_on) return;

  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final weight in [400, 500, 600, 700]) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
    final root =
        Platform.environment['FLUTTER_ROOT'] ??
        File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await (FontLoader('MaterialIcons')..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                '$root/bin/cache/artifacts/material_fonts/'
                'MaterialIcons-Regular.otf',
              ).readAsBytesSync(),
            ),
          ),
        ))
        .load();
  });

  /// A few frames: enough for dialogs, menus and panels to open, without
  /// waiting forever on a spinner.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<_Backend> pumpApp(
    WidgetTester tester, {
    required Size size,
    bool dark = false,
  }) async {
    final backend = _Backend();
    SharedPreferences.setMockInitialValues({
      'themeMode': (dark ? ThemeMode.dark : ThemeMode.light).index,
    });
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.dailyReports)),
          accountsEnabledProvider.overrideWithValue(true),
          reportStartProvider.overrideWith(() => _Start(backend)),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService(backend.call),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await settle(tester);
    return backend;
  }

  Future<void> tab(WidgetTester tester, String label) async {
    final f = find.descendant(
      of: find.byKey(const ValueKey('section-tabs')),
      matching: find.byWidgetPredicate(
        (w) => w is Text && (w.data ?? '').startsWith(label),
      ),
    );
    await tester.ensureVisible(f.first);
    await tester.tap(f.first);
    await settle(tester);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    await tester.ensureVisible(f.first);
    await settle(tester);
    await tester.tap(f.first);
    await settle(tester);
  }

  /// A name for a pressable thing: its key, tooltip or words.
  String labelOf(Element e) {
    String? key;
    String? tip;
    e.visitAncestorElements((a) {
      final k = a.widget.key;
      if (key == null && k is ValueKey<String>) key = k.value;
      if (tip == null && a.widget is Tooltip) {
        tip = (a.widget as Tooltip).message;
      }
      return key == null;
    });
    final own = e.widget.key;
    if (own is ValueKey<String>) key = own.value;
    final words = <String>[];
    void texts(Element x) {
      final w = x.widget;
      if (w is Text && (w.data ?? '').trim().isNotEmpty) words.add(w.data!);
      if (w is RichText) words.add(w.text.toPlainText());
      if (w is Icon && w.icon != null) {
        words.add('icon:${w.icon!.codePoint.toRadixString(16)}');
      }
      if (words.length < 3) x.visitChildElements(texts);
    }

    texts(e);
    final label = [
      ?key,
      ?tip,
      if (words.isNotEmpty) words.take(2).join(' | '),
    ].join(' · ');
    return label.isEmpty ? e.widget.runtimeType.toString() : label;
  }

  /// Every pressable thing on screen now, in a fixed order.
  List<Element> pressables(WidgetTester tester) {
    final out = <Element>[];
    final seen = <RenderObject>{};
    final places = <String>{};
    for (final e
        in find
            .byWidgetPredicate(
              (w) =>
                  (w is InkResponse && (w.onTap != null)) ||
                  (w is GestureDetector && w.onTap != null),
            )
            .hitTestable()
            .evaluate()) {
      final r = e.renderObject;
      if (r == null || !seen.add(r) || r is! RenderBox || !r.hasSize) continue;
      // One press per place: a button's ink and its gesture are one.
      final c = r.localToGlobal(r.size.center(Offset.zero));
      if (!places.add('${c.dx.round()},${c.dy.round()}')) continue;
      // The app's own sidebar (other pages) isn't Daily reports.
      final l = labelOf(e);
      if (l.startsWith('strip-') ||
          l.startsWith('sidebar-') ||
          l.startsWith('account-menu')) {
        continue;
      }
      out.add(e);
    }
    return out;
  }

  String fileName(String s) => s
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '')
      .toLowerCase();

  /// Presses every pressable thing that [open] leads to, each in a fresh
  /// app, and keeps what happened.
  Future<void> sweep(
    WidgetTester tester,
    String surface, {
    required Future<void> Function(WidgetTester) open,
    Size size = const Size(1440, 900),
    bool dark = false,
    int max = 90,
  }) async {
    final results = <_Result>[];
    final errors = <String>[];
    final before = FlutterError.onError;
    FlutterError.onError = (d) =>
        errors.add(d.exceptionAsString().split('\n').take(3).join(' '));
    addTearDown(() => FlutterError.onError = before);
    final dir = Directory('tool/shots/sweep/$surface')
      ..createSync(recursive: true);

    await pumpApp(tester, size: size, dark: dark);
    await open(tester);
    final start = pressables(tester);
    final labels = [for (final e in start) labelOf(e)];
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../tool/shots/sweep/$surface/000-start.png'),
    );
    final setupErrors = [...errors];
    errors.clear();

    final count = labels.length < max ? labels.length : max;
    for (var i = 0; i < count; i++) {
      final r = _Result(labels[i]);
      results.add(r);
      await pumpApp(tester, size: size, dark: dark);
      try {
        await open(tester);
        final now = pressables(tester);
        if (i >= now.length) {
          r.note = 'not there on a fresh open';
          continue;
        }
        final e = now[i];
        final box = e.renderObject! as RenderBox;
        final at = box.localToGlobal(box.size.center(Offset.zero));
        await tester.tapAt(at);
        await settle(tester);
        final after = pressables(tester).length;
        r.note = 'pressables ${now.length} → $after';
      } catch (x) {
        r.errors.add('THREW: ${x.toString().split('\n').first}');
      }
      final ex = tester.takeException();
      if (ex != null) {
        r.errors.add('EXCEPTION: ${ex.toString().split('\n').first}');
      }
      r.errors.addAll(errors);
      errors.clear();
      try {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            '../../tool/shots/sweep/$surface/'
            '${(i + 1).toString().padLeft(3, '0')}-'
            '${fileName(r.label).substring(0, fileName(r.label).length.clamp(0, 50))}.png',
          ),
        );
      } catch (_) {}
      // Close whatever opened (dialogs, menus, panels), for the next.
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }

    final report = StringBuffer()
      ..writeln('$surface: ${labels.length} pressable, $count pressed')
      ..writeln(
        setupErrors.isEmpty ? '' : 'OPENING: ${setupErrors.join(' / ')}',
      );
    for (final (i, r) in results.indexed) {
      report.writeln(
        '${(i + 1).toString().padLeft(3, '0')} ${r.label}  [${r.note ?? ''}]'
        '${r.errors.isEmpty ? '' : '\n      !! ${r.errors.toSet().join('\n      !! ')}'}',
      );
    }
    File('${dir.path}.txt').writeAsStringSync(report.toString());
    FlutterError.onError = before;
    tester.view.reset();
  }

  Future<void> none(WidgetTester tester) async {}

  // A whole surface takes minutes.
  void testWidgets(String name, WidgetTesterCallback body) =>
      tw.testWidgets(name, body, timeout: const Timeout(Duration(minutes: 45)));

  testWidgets('[board]', (t) => sweep(t, 'board', open: none));
  testWidgets('[week]', (t) async {
    await sweep(
      t,
      'week',
      open: (t) async {
        await tapKey(t, 'layout-week');
      },
    );
  });
  testWidgets('[team]', (t) => sweep(t, 'team', open: (t) => tab(t, 'Team')));
  testWidgets('[team-tasks]', (t) async {
    await sweep(
      t,
      'team-tasks',
      open: (t) async {
        await tab(t, 'Team');
        await tapKey(t, 'team-tasks-tab');
      },
    );
  });
  testWidgets('[insights]', (t) async {
    await sweep(t, 'insights', open: (t) => tab(t, 'Insights'), max: 70);
  });
  for (final (name, id) in [
    ('task-own', 1),
    ('task-given', 4),
    ('task-returned', 5),
    ('task-helping', 7),
    ('task-blocked', 2),
  ]) {
    testWidgets('[$name]', (t) async {
      await sweep(t, name, open: (t) => tapKey(t, 'board-card-$id'));
    });
  }
  testWidgets('[task-review]', (t) async {
    await sweep(
      t,
      'task-review',
      open: (t) async {
        await tab(t, 'Team');
        await tapKey(t, 'team-tasks-tab');
        await tapKey(t, 'board-card-9');
      },
    );
  });
  testWidgets('[task-submitted]', (t) async {
    await sweep(t, 'task-submitted', open: (t) => tapKey(t, 'board-card-3'));
  });
  testWidgets('[new-task]', (t) async {
    await sweep(t, 'new-task', open: (t) => tapKey(t, 'add-activity'));
  });
  testWidgets('[assign-task]', (t) async {
    await sweep(t, 'assign-task', open: (t) => tapKey(t, 'assign-task-top'));
  });
  testWidgets('[phone-board]', (t) async {
    await sweep(t, 'phone-board', open: none, size: const Size(390, 844));
  });
  testWidgets('[phone-task]', (t) async {
    await sweep(
      t,
      'phone-task',
      open: (t) => tapKey(t, 'board-card-1'),
      size: const Size(390, 844),
    );
  });
  testWidgets('[phone-team]', (t) async {
    await sweep(
      t,
      'phone-team',
      open: (t) => tab(t, 'Team'),
      size: const Size(390, 844),
    );
  });
  // @mentions: typing "@" in each writing field, then pressing each
  // person offered (and everything else around it).
  Future<void> typeIn(WidgetTester t, String key, String text) async {
    final f = find.byKey(ValueKey(key));
    await t.ensureVisible(f.first);
    await settle(t);
    await t.tap(f.first);
    await settle(t);
    await t.enterText(f.first, text);
    await settle(t);
  }

  for (final (name, size, dark, open)
      in <(String, Size, bool, Future<void> Function(WidgetTester))>[
        (
          'mention-comment',
          const Size(1440, 900),
          false,
          (t) async {
            await tapKey(t, 'board-card-1');
            await typeIn(t, 'comment-field', '@');
          },
        ),
        (
          'mention-comment-filtered',
          const Size(1440, 900),
          false,
          (t) async {
            await tapKey(t, 'board-card-1');
            await typeIn(t, 'comment-field', 'Thanks @gr');
          },
        ),
        (
          'mention-details',
          const Size(1440, 900),
          false,
          (t) async {
            await tapKey(t, 'board-card-1');
            await tapKey(t, 'detail-edit-details');
            await typeIn(t, 'detail-details', 'Ask @');
          },
        ),
        (
          'mention-new-title',
          const Size(1440, 900),
          false,
          (t) async {
            await tapKey(t, 'add-activity');
            await typeIn(t, 'report-description', 'Call @');
          },
        ),
        (
          'mention-new-details',
          const Size(1440, 900),
          false,
          (t) async {
            await tapKey(t, 'add-activity');
            await typeIn(t, 'report-details', 'See @');
          },
        ),
        (
          'mention-assign-details',
          const Size(1440, 900),
          false,
          (t) async {
            await tapKey(t, 'assign-task-top');
            await typeIn(t, 'report-details', 'With @');
          },
        ),
        (
          'mention-phone-comment',
          const Size(390, 844),
          false,
          (t) async {
            await tapKey(t, 'board-card-1');
            await typeIn(t, 'comment-field', '@');
          },
        ),
        (
          'mention-dark-comment',
          const Size(1440, 900),
          true,
          (t) async {
            await tapKey(t, 'board-card-1');
            await typeIn(t, 'comment-field', '@');
          },
        ),
      ]) {
    testWidgets('[$name]', (t) async {
      await sweep(t, name, open: open, size: size, dark: dark, max: 25);
    });
  }

  testWidgets('[dark-board]', (t) async {
    await sweep(t, 'dark-board', open: none, dark: true, max: 0);
  });
  testWidgets('[dark-task]', (t) async {
    await sweep(
      t,
      'dark-task',
      open: (t) => tapKey(t, 'board-card-1'),
      dark: true,
      max: 0,
    );
  });
}
