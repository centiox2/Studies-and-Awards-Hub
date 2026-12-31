import 'dart:async';

import 'package:client_tracker/app.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

import 'package:client_tracker/widgets/clarity.dart';

import 'package:client_tracker/services/ai_summary_service.dart';
import 'package:client_tracker/widgets/parts/password_field.dart';
import 'package:client_tracker/screens/ai_summary/ai_summary_screen.dart';
import 'package:client_tracker/screens/settings/ai_summary_settings.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/state/app_visibility.dart';
import 'package:client_tracker/widgets/kept_pages.dart';
import 'package:client_tracker/state/menu_pages.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:client_tracker/widgets/app_select.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> summaryFixture() => {
  'can_generate': true,
  'enabled': true,
  'configured': true,
  'today': '2026-11-18',
  'status': 'ready',
  'summaries': [
    for (final date in ['2026-11-18', '2026-11-17'])
      {
        'summary_date': date,
        'cutoff_at': '${date}T14:05:00Z',
        'generated_at': '${date}T14:05:30Z',
        'model': 'gemini-3.8-flash',
        'content': {
          'brief': 'Daily company overview for $date.',
          'highlights': ['Recorded client activity is available.'],
          'risks': ['Review overdue work.'],
          'actions': ['Follow up on open tasks.'],
          'sections': [
            for (final name in [
              'Weekly tracker',
              'Revenue',
              'Applications',
              'Daily reports',
              'Team to-do',
              'Staff',
              'History',
              'Reports',
              'Settings',
            ])
              {
                'page': switch (name) {
                  'Weekly tracker' => 'weekly_tracker',
                  'Daily reports' => 'daily_reports',
                  'Team to-do' => 'team_todo',
                  _ => name.toLowerCase(),
                },
                'title': name,
                'body': 'A concise summary of recorded $name activity.',
                'findings': [
                  'Recorded $name figures are available for review.',
                ],
                'next_steps': ['Review the recorded $name figures.'],
              },
          ],
        },
        'input_snapshot': {
          'weekly_tracker': {
            'today': 12,
            'month_new': 40,
            'month_existing': 60,
            'month_total': 100,
          },
          'revenue': {
            'currency': 'KSh',
            'today_cents': 1250000,
            'month_net_cents': 2500000,
          },
          'applications': {
            'total': 526,
            'with_offer': 334,
            'with_coe': 248,
            'updates_today': {
              'applications_touched': 3,
              'statuses_changed': 1,
              'offers_logged': 1,
            },
            'by_status': {'Awaiting offer': 50},
          },
          'daily_reports': {
            'submitted_today': 4,
            'open': 8,
            'blocked': 1,
            'overdue': 2,
          },
          'team_todo': {'open': 3, 'done': 7},
          'history': {'recorded_weeks': 8},
          'staff': {
            'active': 5,
            'total': 6,
            'activity': [
              {
                'name': 'Taylor Example',
                'reports_submitted': 1,
                'outputs': [
                  {'label': 'Applications submitted', 'count': 2},
                ],
              },
            ],
          },
        },
      },
  ],
};

class _Person extends CurrentUserNotifier {
  _Person(this.user);
  final AppUser user;
  @override
  AppUser? build() => user;
}

Map<String, dynamic> templateFixture() {
  final data = summaryFixture();
  final report = (data['summaries'] as List).first as Map;
  (report['content'] as Map)['template'] = {
    'version': 1,
    'meta': 'Wednesday, 18 November 2026 · Data as of 5:05 PM EAT',
    'quick': [
      {'kind': 'heading', 'text': 'Today at a Glance'},
      {
        'kind': 'table',
        'columns': ['Clients', 'Net Revenue', 'Applications Updated'],
        'rows': [
          ['5', 'KSh 1,200.50', '3'],
        ],
      },
    ],
    'detailed': [
      {'kind': 'heading', 'text': '1. Summary'},
      {
        'kind': 'table',
        'columns': ['Measure', 'Today'],
        'rows': [
          ['Clients served', '5 (1 new, 4 existing)'],
          ['Net revenue', 'KSh 1,200.50'],
          ['Applications with logged updates', '3'],
          ['Staff with recorded activity', '2 of 6'],
          ['Daily reports submitted', '5'],
          ['Team to-do items completed', '9'],
        ],
      },
      {'kind': 'heading', 'text': '2. Needs Attention'},
      {
        'kind': 'bullets',
        'items': ['2 applications are unassigned (33% of 6).'],
      },
      {'kind': 'heading', 'text': '7. Pipeline Overview'},
      {'kind': 'text', 'text': '6 applications in the tracker'},
      {
        'kind': 'table',
        'columns': ['Status', 'Applications'],
        'rows': [
          ['Visa Granted', '2'],
          ['On hold', '3'],
          ['Withdrawn', '1'],
        ],
      },
      {'kind': 'heading', 'text': '8. Staff Activity'},
      {
        'kind': 'table',
        'columns': [
          'Staff member',
          'New',
          'Existing',
          'Total clients',
          'Work items updated',
          'Reports submitted',
        ],
        'rows': [
          ['Taylor Example', '1', '4', '5', '1', '7'],
        ],
      },
      {'kind': 'heading', 'text': '5. Application Activity Today'},
      {
        'kind': 'table',
        'columns': ['Time (EAT)', 'Client', 'Changed by', 'From', 'To'],
        'rows': [
          [
            '12:30 PM (detected)',
            'Sample Client',
            'Example Editor',
            'On hold',
            'Visa Granted',
          ],
        ],
      },
      {'kind': 'label', 'text': 'Milestones and dates'},
      {
        'kind': 'table',
        'columns': ['Item', 'Applications'],
        'rows': [
          ['New COE dates', '2'],
        ],
      },
      {'kind': 'heading', 'text': '9. Daily Reports and To-Dos'},
      {'kind': 'text', 'text': '5 daily reports submitted'},
      {'kind': 'heading', 'text': '10. Data Notes'},
      {'kind': 'text', 'text': 'Figures reflect the report cutoff.'},
    ],
  };
  return data;
}

void main() {
  test('report failures show safe actionable server messages', () {
    expect(
      summaryStatus({
        'status': 'failed',
        'error_message':
            'Gemini is temporarily busy. Please try again shortly.',
      }),
      contains('temporarily busy'),
    );
    expect(
      summaryStatus({'status': 'failed', 'error_message': null}),
      contains('could not be generated'),
    );
  });

  for (final role in UserRole.values) {
    for (final granted in [false, true]) {
      test('${role.name}: AI summary requires explicit grant', () async {
        final db = openWorkspaceTestDatabase();
        addTearDown(db.close);
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            accountsEnabledProvider.overrideWithValue(true),
            currentUserProvider.overrideWith(
              () => _Person(
                AppUser(
                  id: 1,
                  username: 'person',
                  fullName: 'Person',
                  role: role,
                  pages: {'todo'},
                ),
              ),
            ),
            aiSummaryAccessProvider.overrideWith((ref) async => granted),
          ],
        );
        addTearDown(container.dispose);
        await container.read(aiSummaryAccessProvider.future);
        expect(
          container.read(availableAppTabsProvider).contains(AppTab.aiSummary),
          granted,
        );
        if (granted) {
          container.read(mobileNavigationProvider.notifier).save([
            MenuPage.reports,
          ]);
          // The only report they have: the button is called what it is.
          final only = container.read(mobileBarProvider).single;
          expect(only.lead, AppTab.aiSummary);
          expect(only.label, 'AI summary');
        }
      });
    }
  }
  test(
    'service sends only configuration fields and keeps blank key optional',
    () async {
      String? called;
      Map<String, Object?>? params;
      final service = AiSummaryService((name, [args]) async {
        called = name;
        params = args;
        return null;
      });
      await service.save(
        enabled: false,
        model: 'gemini-3.8-flash',
        users: [2],
        key: '  ',
      );
      expect(called, 'ai_summary_configure');
      expect(params, {
        'p_enabled': false,
        'p_model': 'gemini-3.8-flash',
        'p_user_ids': [2],
      });
    },
  );
  testWidgets('unassigned summary page does not request company data', (
    tester,
  ) async {
    var reads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiSummaryAccessProvider.overrideWith((ref) async => false),
          aiSummariesProvider.overrideWith((ref) async {
            reads++;
            return summaryFixture();
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, 0);
    expect(find.textContaining('Admin must assign'), findsOneWidget);
  });
  for (final size in [
    const Size(360, 740),
    const Size(820, 1180),
    const Size(1440, 1000),
  ]) {
    testWidgets('AI summary history works at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            aiSummaryAccessProvider.overrideWith((ref) async => true),
            aiSummariesProvider.overrideWith((ref) async => summaryFixture()),
          ],
          child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Daily company overview for 2026-11-18.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('report-date-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('17 Nov 2026').last);
      await tester.pumpAndSettle();
      expect(
        find.text('Daily company overview for 2026-11-17.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1000),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'the report toolbar stays anchored across views and report dates at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final fixture = templateFixture();
        final reports = fixture['summaries'] as List;
        fixture['summaries'] = <Object?>[...reports, reports.first, null];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              aiSummaryAccessProvider.overrideWith((ref) async => true),
              aiSummariesProvider.overrideWith((ref) async => fixture),
            ],
            child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
          ),
        );
        await tester.pumpAndSettle();

        final picker = find.byKey(const ValueKey('report-date-picker'));
        final initialPosition = tester.getTopLeft(picker);
        final initialElement = tester.element(picker);
        final cutoff = find.textContaining('Data as of');
        if (size.width < 1000) {
          expect(
            initialPosition.dy,
            greaterThan(tester.getBottomLeft(cutoff).dy),
          );
        } else {
          expect(
            initialPosition.dx,
            greaterThan(tester.getTopRight(cutoff).dx),
          );
          expect(initialPosition.dy, lessThan(tester.getBottomLeft(cutoff).dy));
        }
        // One page: no Quick View / Detailed switch, the brief then the
        // sections.
        expect(find.text('Quick View'), findsNothing);
        expect(find.byKey(const ValueKey('report-brief')), findsOneWidget);
        expect(find.text('Today at a Glance'), findsNothing);

        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.text('17 Nov 2026').last);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(picker), initialPosition);
        expect(tester.element(picker), same(initialElement));
        expect(find.text('1. Weekly tracker'), findsOneWidget);

        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.text('18 Nov 2026').last);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(picker), initialPosition);
        expect(find.text('1. Weekly tracker'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('requesting a new report preserves the archive date', (
    tester,
  ) async {
    final data = templateFixture();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiSummaryAccessProvider.overrideWith((ref) async => true),
          aiSummariesProvider.overrideWith((ref) async => {...data}),
          aiSummaryServiceProvider.overrideWithValue(
            AiSummaryService((method, [_]) async {
              expect(method, 'ai_summary_generate');
              return {'status': 'queued'};
            }),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
      ),
    );
    await tester.pumpAndSettle();
    final picker = find.byKey(const ValueKey('report-date-picker'));
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('17 Nov 2026').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('generate-ai-report')));
    await tester.pumpAndSettle();
    expect(tester.widget<AppSelect<String>>(picker).value, '2026-11-17');
    expect(find.text('Daily company overview for 2026-11-17.'), findsOneWidget);
  });

  testWidgets('saved Gemini key is confirmed after saving and reopening', (
    tester,
  ) async {
    Map<String, Object?>? saved;
    var configured = false;
    final service = AiSummaryService((name, [args]) async {
      if (name == 'ai_summary_configure') {
        saved = args;
        if (args!.containsKey('p_key')) configured = true;
        return null;
      }
      return {
        'enabled': false,
        'configured': configured,
        'model': 'gemini-3.8-flash',
        'users': [
          {'id': 2, 'name': 'Team member', 'role': 'team', 'assigned': false},
        ],
      };
    });
    Future<void> open() => tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiSummaryServiceProvider.overrideWithValue(service),
          currentUserProvider.overrideWith(
            () => _Person(
              AppUser(
                id: 1,
                username: 'admin',
                fullName: 'Admin',
                role: UserRole.admin,
              ),
            ),
          ),
          aiSummaryAccessProvider.overrideWith((ref) async => false),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: AiSummarySettings()),
          ),
        ),
      ),
    );
    await open();
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).first,
      'test-key-12345678901234567890',
    );
    await tester.tap(find.byKey(const ValueKey('ai-access-2')));
    await tester.ensureVisible(find.text('Save AI settings'));
    await tester.tap(find.text('Save AI settings'));
    await tester.pumpAndSettle();
    expect(saved?['p_user_ids'], [2]);
    expect(saved?['p_key'], 'test-key-12345678901234567890');
    expect(find.text('Key saved'), findsOneWidget);
    expect(find.byKey(const ValueKey('gemini-api-key')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await open();
    await tester.pumpAndSettle();
    expect(find.text('Key saved'), findsOneWidget);
    await tester.tap(find.text('Replace key'));
    await tester.pumpAndSettle();
    final replacement = find.byKey(const ValueKey('gemini-api-key'));
    expect(tester.widget<PasswordField>(replacement).controller.text, isEmpty);
    await tester.enterText(replacement, 'discarded-replacement');
    await tester.tap(find.text('Cancel replacement'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save AI settings'));
    await tester.tap(find.text('Save AI settings'));
    await tester.pumpAndSettle();
    expect(saved!.containsKey('p_key'), isFalse);
    expect(find.text('Key saved'), findsOneWidget);
  });
  testWidgets(
    'Admin can generate with schedule off; repeated clicks are disabled and the previous report stays visible',
    (tester) async {
      var data = summaryFixture()..['enabled'] = false;
      var requests = 0;
      final pending = Completer<Object?>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            aiSummaryAccessProvider.overrideWith((ref) async => true),
            aiSummariesProvider.overrideWith((ref) async => data),
            aiSummaryServiceProvider.overrideWithValue(
              AiSummaryService((name, [args]) async {
                expect(name, 'ai_summary_generate');
                expect(args, isNull);
                requests++;
                return pending.future;
              }),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('generate-ai-report'));
      await tester.tap(button);
      await tester.pump();
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      await tester.tap(button);
      await tester.pump();
      expect(requests, 1);
      expect(
        find.text('Daily company overview for 2026-11-18.'),
        findsOneWidget,
      );
      data = {...data, 'status': 'queued'};
      pending.complete({'status': 'queued'});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(
        find.text('Daily company overview for 2026-11-18.'),
        findsOneWidget,
      );
      data = summaryFixture();
      (data['summaries'] as List).first['content']['brief'] =
          'Freshly generated report.';
      ProviderScope.containerOf(tester.element(find.byType(AiSummaryScreen)))
          .invalidate(aiSummariesProvider);
      await tester.pumpAndSettle();
      expect(find.text('Freshly generated report.'), findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    },
  );
  testWidgets('Assigned readers cannot generate reports', (tester) async {
    final data = summaryFixture()..['can_generate'] = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiSummaryAccessProvider.overrideWith((ref) async => true),
          aiSummariesProvider.overrideWith((ref) async => data),
        ],
        child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('generate-ai-report')), findsNothing);
  });
  testWidgets('An Admin without a saved key sees configuration guidance', (
    tester,
  ) async {
    final data = summaryFixture()..['configured'] = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiSummaryAccessProvider.overrideWith((ref) async => true),
          aiSummariesProvider.overrideWith((ref) async => data),
        ],
        child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('generate-ai-report')),
          )
          .onPressed,
      isNull,
    );
    expect(find.textContaining('Add your Gemini API key'), findsOneWidget);
  });
  testWidgets('A failed request offers retry without losing the saved report', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiSummaryAccessProvider.overrideWith((ref) async => true),
          aiSummariesProvider.overrideWith((ref) async => summaryFixture()),
          aiSummaryServiceProvider.overrideWithValue(
            AiSummaryService(
              (name, [args]) async => throw StateError('offline'),
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('generate-ai-report')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Could not request the report.'),
      findsOneWidget,
    );
    expect(find.text('Daily company overview for 2026-11-18.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('generate-ai-report')),
          )
          .onPressed,
      isNotNull,
    );
  });
  testWidgets(
    'A running report refreshes automatically when generation completes',
    (tester) async {
      var reads = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountsEnabledProvider.overrideWithValue(false),
            aiSummaryAccessProvider.overrideWith((ref) async => true),
            aiSummaryServiceProvider.overrideWithValue(
              AiSummaryService((name, [args]) async {
                expect(name, 'ai_summary_read');
                reads++;
                final data = summaryFixture();
                if (reads == 1) {
                  data['status'] = 'running';
                } else {
                  (data['summaries'] as List).first['content']['brief'] =
                      'Automatically updated report.';
                }
                return data;
              }),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(reads, 1);
      expect(find.text('Generating report…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(find.text('Automatically updated report.'), findsOneWidget);
      await tester.pump(const Duration(minutes: 2));
      await tester.pumpAndSettle();
      expect(reads, 2);
    },
  );

  testWidgets('Overview discovers a new report while open', (tester) async {
    var reads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiSummaryAccessProvider.overrideWith((ref) async => true),
          aiSummariesProvider.overrideWith((ref) async {
            final data = summaryFixture();
            if (++reads > 1) {
              (data['summaries'] as List).first['content']['brief'] =
                  'New scheduled report.';
            }
            return data;
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: AiSummaryPreview())),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, 1);
    await tester.pump(overviewSummaryEvery);
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(find.text('New scheduled report.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  test('a missed scheduled report reads as a warning', () {
    Map<String, dynamic> today({
      String status = 'waiting',
      bool missed = true,
      bool admin = true,
      bool enabled = true,
    }) => {
      'status': status,
      'missed': missed,
      'can_generate': admin,
      'enabled': enabled,
      'configured': true,
    };
    expect(summaryMissed(today()), isTrue);
    expect(summaryStatus(today()), contains('didn’t run. Generate it now'));
    expect(
      summaryStatus(today(admin: false)),
      'Today’s scheduled report didn’t run. Admin can generate it.',
    );
    // Not yet late, already made, being made, or the schedule off.
    expect(summaryMissed(today(missed: false)), isFalse);
    expect(summaryMissed(today(status: 'ready')), isFalse);
    expect(summaryMissed(today(status: 'running')), isFalse);
    expect(summaryMissed(today(enabled: false)), isFalse);
    expect(
      summaryStatus(today(missed: false)),
      startsWith('The next summary will be prepared'),
    );
  });

  testWidgets('Overview and the summary page warn about a missed report', (
    tester,
  ) async {
    Map<String, dynamic> missed() => summaryFixture()
      ..['status'] = 'waiting'
      ..['missed'] = true;
    Future<void> show(Widget body) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            aiSummaryAccessProvider.overrideWith((ref) async => true),
            aiSummariesProvider.overrideWith((ref) async => missed()),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(body: body),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(const AiSummaryPreview());
    final card = tester.widget<Text>(
      find.byKey(const ValueKey('summary-status')),
    );
    expect(card.data, contains('didn’t run'));
    expect(card.style?.fontWeight, FontWeight.w600);

    await show(const AiSummaryScreen());
    final page = tester.widget<Text>(
      find.byKey(const ValueKey('summary-page-status')),
    );
    expect(page.data, contains('didn’t run'));
    expect(page.style?.fontWeight, FontWeight.w600);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  test('a request that fails is tried again three times, slowly', () {
    final offline = Exception('offline');
    expect(summaryRetry(0, offline), const Duration(seconds: 5));
    expect(summaryRetry(1, offline), const Duration(seconds: 10));
    expect(summaryRetry(2, offline), const Duration(seconds: 20));
    expect(summaryRetry(3, offline), isNull);
    // An answer from the server is shown at once.
    expect(summaryRetry(0, CloudException('not_allowed')), isNull);
    expect(
      summaryRetry(0, StateError('Access has not been assigned.')),
      isNull,
    );
  });

  testWidgets('the window hidden: no checks; back: one at once', (
    tester,
  ) async {
    var accessChecks = 0;
    var offline = false;
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          accountsEnabledProvider.overrideWithValue(true),
          currentUserProvider.overrideWith(
            () => _Person(
              AppUser(
                id: 1,
                username: 'person',
                fullName: 'Person',
                role: UserRole.admin,
              ),
            ),
          ),
          aiSummaryServiceProvider.overrideWithValue(
            AiSummaryService((name, [args]) async {
              expect(name, 'ai_summary_access');
              accessChecks++;
              if (offline) throw Exception('offline');
              return true;
            }),
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (_, ref, _) => Text(
              '${ref.watch(aiSummaryAccessProvider).value}',
              key: const ValueKey('access'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(accessChecks, 1);
    // Not every minute any more.
    await tester.pump(const Duration(minutes: 1));
    expect(accessChecks, 1);

    // Minimised: due again, but nothing is asked.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const ValueKey('access'))),
    );
    expect(container.read(appVisibleProvider), isFalse);
    await tester.pump(summaryAccessEvery * 3);
    expect(accessChecks, 1);

    // Back: checked at once.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(container.read(appVisibleProvider), isTrue);
    await tester.pumpAndSettle();
    expect(accessChecks, 2);

    // Offline: four tries over about half a minute, not a burst.
    offline = true;
    await tester.pump(summaryAccessEvery);
    await tester.pump();
    expect(accessChecks, 3);
    await tester.pump(const Duration(seconds: 4));
    expect(accessChecks, 3);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(accessChecks, 6);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('pages count as not showing while the window is hidden', (
    tester,
  ) async {
    final seen = <bool>[];
    Widget pages(bool paused) => MaterialApp(
      home: KeptPages<int>(
        current: 1,
        paused: paused,
        builder: (_) => Builder(
          builder: (context) {
            seen.add(PageActivity.of(context));
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpWidget(pages(false));
    expect(seen.last, isTrue);
    await tester.pumpWidget(pages(true));
    await tester.pumpAndSettle();
    expect(seen.last, isFalse);
  });

  testWidgets('A failed refresh preserves the selected archive', (
    tester,
  ) async {
    var fail = false;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          aiSummaryAccessProvider.overrideWith((ref) async => true),
          aiSummariesProvider.overrideWith((ref) async {
            if (fail) throw StateError('Temporarily offline');
            return summaryFixture();
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-date-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('17 Nov 2026').last);
    await tester.pumpAndSettle();
    final archive = find.text('Daily company overview for 2026-11-17.');
    expect(archive, findsOneWidget);

    final refresh = find.byTooltip('Refresh reports');
    fail = true;
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(archive, findsOneWidget);
    expect(find.textContaining('Couldn’t refresh.'), findsOneWidget);

    fail = false;
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(archive, findsOneWidget);
    expect(find.textContaining('Couldn’t refresh.'), findsNothing);
  });

  testWidgets('Idle archive stays open during access checks', (tester) async {
    var accessChecks = 0;
    var reads = 0;
    var revoked = false;
    final recheck = Completer<bool>();
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          accountsEnabledProvider.overrideWithValue(true),
          currentUserProvider.overrideWith(
            () => _Person(
              AppUser(
                id: 1,
                username: 'person',
                fullName: 'Person',
                role: UserRole.admin,
              ),
            ),
          ),
          aiSummaryServiceProvider.overrideWithValue(
            AiSummaryService((name, [args]) async {
              if (name == 'ai_summary_access') {
                accessChecks++;
                return accessChecks == 2 ? await recheck.future : !revoked;
              }
              expect(name, 'ai_summary_read');
              reads++;
              return summaryFixture();
            }),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
      ),
    );
    await tester.pumpAndSettle();
    final picker = find.byKey(const ValueKey('report-date-picker'));
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('17 Nov 2026').last);
    await tester.pumpAndSettle();
    final archive = find.text('Daily company overview for 2026-11-17.');
    expect(archive, findsOneWidget);
    expect(reads, 1);

    await tester.pump(summaryAccessEvery);
    await tester.pump();
    expect(accessChecks, 2);
    expect(reads, 1);
    expect(archive, findsOneWidget);
    recheck.complete(true);
    await tester.pumpAndSettle();
    expect(reads, 1);
    expect(archive, findsOneWidget);

    await tester.tap(find.byTooltip('Refresh reports'));
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(archive, findsOneWidget);

    revoked = true;
    await tester.pump(summaryAccessEvery);
    await tester.pumpAndSettle();
    expect(accessChecks, 3);
    expect(reads, 2);
    expect(archive, findsNothing);
    expect(find.textContaining('Admin must assign'), findsOneWidget);
  });

  testWidgets(
    'Summary and detailed report use one panel with readable figures and complete findings',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            aiSummaryAccessProvider.overrideWith((ref) async => true),
            aiSummariesProvider.overrideWith((ref) async => summaryFixture()),
          ],
          child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ClarityCard), findsOneWidget);
      expect(find.text('Executive summary'), findsOneWidget);
      // The figure tiles and the revenue section both show it.
      expect(find.text('KSh 12,500'), findsWidgets);
      expect(find.byType(ClarityCard), findsOneWidget);
      expect(find.text('1. Weekly tracker'), findsOneWidget);
      expect(find.text('4. Staff'), findsOneWidget);
      expect(find.textContaining('Daily reports'), findsNothing);
      expect(find.text('Taylor Example'), findsOneWidget);
      expect(find.text('Applications submitted'), findsOneWidget);
      expect(find.text('9. Settings'), findsNothing);
      expect(find.text('Updates logged that day'), findsOneWidget);
      expect(find.text('Offer date first recorded'), findsOneWidget);
      expect(find.text('Month-to-date net revenue'), findsOneWidget);
      expect(
        find.text('Recorded Revenue figures are available for review.'),
        findsOneWidget,
      );
      expect(find.text('KSh 25,000'), findsOneWidget);
      expect(find.text('Recorded facts used in this summary'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'saved reports use the mobile index and hide removed fields at large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final data = templateFixture();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            aiSummaryAccessProvider.overrideWith((ref) async => true),
            aiSummariesProvider.overrideWith((ref) async => data),
          ],
          child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Quick View'), findsNothing);
      expect(find.text('KSh 1,200.50', skipOffstage: false), findsWidgets);
      final index = find.byKey(const ValueKey('report-section-index'));
      await tester.drag(
        find.byKey(const ValueKey('report-reading-column')),
        const Offset(0, -640),
      );
      await tester.pumpAndSettle();
      expect(index.hitTestable(), findsOneWidget);
      expect(find.text('Taylor Example'), findsOneWidget);
      expect(find.textContaining('Work items updated'), findsOneWidget);
      expect(find.text('Example Editor'), findsNothing);
      expect(find.text('Daily reports submitted'), findsNothing);
      expect(find.text('Reports submitted'), findsNothing);
      expect(find.text('Team to-do items completed'), findsNothing);
      await tester.tap(find.byTooltip('Back to report controls'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('report-date-picker')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('applications read as groups, sections in reading order', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = templateFixture();
    final row = (data['summaries'] as List).first as Map;
    final blocks = (row['content']['template'] as Map)['detailed'] as List;
    final pipeline = blocks.firstWhere(
      (b) => b is Map && b['columns'] is List && b['columns'][0] == 'Status',
    ) as Map;
    pipeline['rows'] = [
      ['Awaiting offer letter', '4'],
      ['Statement building', '6'],
      ['COE issued / done, proceed to visa', '20'],
      ['Visa Granted', '2'],
      ['On hold', '3'],
      ['To redo IELTS', '1'],
      ['Withdrawn', '1'],
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiSummaryAccessProvider.overrideWith((ref) async => true),
          aiSummariesProvider.overrideWith((ref) async => data),
        ],
        child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
      ),
    );
    await tester.pumpAndSettle();
    Finder inGroup(String group, String text) => find.descendant(
      of: find.byKey(ValueKey('pipeline-$group')),
      matching: find.text(text),
    );
    // Still moving (IELTS redo is a step, not a pause), in step order.
    expect(inGroup('inProgress', '11 · 30%'), findsOneWidget);
    expect(inGroup('inProgress', 'To redo IELTS'), findsOneWidget);
    expect(
      tester.getTopLeft(inGroup('inProgress', 'Statement building')).dy,
      lessThan(
        tester.getTopLeft(inGroup('inProgress', 'Awaiting offer letter')).dy,
      ),
    );
    expect(inGroup('completed', '22 · 59%'), findsOneWidget);
    expect(inGroup('onHold', '3 · 8%'), findsOneWidget);
    expect(inGroup('closed', '1 · 3%'), findsOneWidget);
    // The day in brief comes first, then the sections in reading order.
    final titles = [
      'Summary',
      'Needs attention',
      'Application moves today',
      'New application dates',
      'Where applications stand',
      'Staff activity',
    ];
    final tops = [
      for (final t in titles)
        tester.getTopLeft(find.byKey(ValueKey('report-jump-$t'))).dy,
    ];
    expect(tops, [...tops]..sort());
    expect(find.byKey(const ValueKey('report-brief')), findsOneWidget);
    expect(find.text('Example Editor'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop report index scrolls and selects its section', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var reads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiSummaryAccessProvider.overrideWith((ref) async => true),
          aiSummariesProvider.overrideWith((ref) async {
            final data = templateFixture();
            final row = (data['summaries'] as List).first as Map;
            (row['content']['template'] as Map)['meta'] = 'Refresh ${++reads}';
            return data;
          }),
        ],
        child: const MaterialApp(home: Scaffold(body: AiSummaryScreen())),
      ),
    );
    await tester.pumpAndSettle();
    final jump = find.byKey(
      const ValueKey('report-jump-Application moves today'),
    );
    expect(jump.hitTestable(), findsOneWidget);
    await tester.tap(jump);
    await tester.pumpAndSettle();
    expect(find.text('Sample Client').hitTestable(), findsOneWidget);
    expect(jump.hitTestable(), findsOneWidget);

    final reader = tester.widget<SingleChildScrollView>(
      find.byKey(const ValueKey('report-reading-column')),
    );
    final controller = reader.controller!;
    final previousOffset = controller.offset;
    expect(previousOffset, greaterThan(0));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AiSummaryScreen)),
    );
    container.invalidate(aiSummariesProvider);
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(controller.offset, previousOffset);
    expect(find.text('Sample Client').hitTestable(), findsOneWidget);

    final picker = find.byKey(const ValueKey('report-date-picker'));
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('17 Nov 2026').last);
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
  });

  testWidgets(
    'Desktop navigation updates when AI access arrives asynchronously',
    (tester) async {
      final db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final grant = Completer<bool>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            adminSessionProvider.overrideWith(SignedInSession.new),
            accountsEnabledProvider.overrideWithValue(true),
            aiSummaryAccessProvider.overrideWith((ref) => grant.future),
            aiSummariesProvider.overrideWith((ref) async => summaryFixture()),
          ],
          child: const ClientTrackerApp(),
        ),
      );
      await tester.pumpAndSettle();
      // The last tab of Reports, once it's known they have it.
      await tester.tap(find.byKey(const ValueKey('menu-reports')));
      await tester.pumpAndSettle();
      final tab = find.byKey(const ValueKey('tab-AI summary'));
      expect(tab, findsNothing);
      grant.complete(true);
      await tester.pumpAndSettle();
      expect(tab, findsOneWidget);
      await tester.tap(tab);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('report-date-picker')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
