import 'dart:io';

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/models/account_role.dart';
import 'package:client_tracker/screens/settings/action_rights_field.dart';
import 'package:client_tracker/screens/settings/activity_log.dart';
import 'package:client_tracker/screens/settings/roles_dialog.dart';
import 'package:client_tracker/services/account_services.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/cloud_sync.dart';
import 'package:client_tracker/widgets/role_preview_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Rights per action (Settings › Users), previewing a role, and the
/// searchable activity log.
void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
  Future<void> shot(String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../tool/shots/review/$name.png'),
  );

  setUpAll(() async {
    if (!capture) return;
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

  const admin = AppUser(
    id: 1,
    username: 'ada',
    fullName: 'Ada Admin',
    role: UserRole.admin,
  );
  const joy = AppUser(
    id: 2,
    username: 'joy',
    fullName: 'Joy Wanjiru',
    role: UserRole.team,
    blocked: {'review', 'export_students'},
  );
  const junior = AccountRole(
    id: 7,
    name: 'Junior officer',
    base: UserRole.team,
    pages: {'home', 'dailyReports', 'students'},
    blocked: {'assign', 'delete_tasks', 'drive_folders'},
  );

  group('the rules', () {
    test('only known actions are read', () {
      expect(ActionRight.parse(['review', 'nope', 3]), {'review'});
      expect(ActionRight.parse(null), isEmpty);
      expect(ActionRight.describe({}), 'Every action');
      expect(ActionRight.describe({'review'}), '1 action taken away');
      expect(
        ActionRight.describe({'review', 'assign', 'nope'}),
        '2 actions taken away',
      );
      // Every code is one the online database knows.
      expect(
        ActionRight.values.map((a) => a.code).toSet(),
        hasLength(ActionRight.values.length),
      );
    });

    test('admins keep every action', () {
      final boss = AppUser.fromJson({
        ...admin.toJson(),
        'blocked': ['review'],
      });
      expect(boss.may(ActionRight.review), isTrue);
      expect(joy.may(ActionRight.review), isFalse);
      expect(joy.may(ActionRight.assign), isTrue);
      final back = AppUser.fromJson(joy.toJson());
      expect(back.blocked, joy.blocked);
    });

    test('a role matches only with the same actions', () {
      bool matches(Set<String> blocked, {UserRole role = UserRole.team}) =>
          junior.matches(
            role: role,
            access: ReportAccess.employee,
            pages: junior.pages,
            cards: const {},
            blocked: blocked,
          );
      expect(matches(junior.blocked), isTrue);
      expect(matches({'assign'}), isFalse);
      expect(matches({...junior.blocked, 'review'}), isFalse);
      expect(AccountRole.fromJson(junior.toJson()).blocked, junior.blocked);
    });

    test('approving and deleting tasks can be taken away', () {
      final sent = ActivityReport(
        id: 10,
        userId: 2,
        assignedBy: 1,
        reviewerId: 1,
        description: 'Call the embassy',
        review: ReviewState.submitted,
        openedAt: DateTime(2026),
      );
      expect(TaskRights(sent, me: 1).review, isTrue);
      expect(TaskRights(sent, me: 1, blocked: {'review'}).review, isFalse);
      final mine = ActivityReport(
        id: 11,
        userId: 2,
        description: 'Tidy the files',
        openedAt: DateTime(2026),
      );
      expect(TaskRights(mine, me: 2).delete, isTrue);
      expect(
        TaskRights(mine, me: 2, blocked: {'delete_tasks'}).delete,
        isFalse,
      );
      final given = ActivityReport(
        id: 12,
        userId: 2,
        assignedBy: 1,
        description: 'Book the medical',
        openedAt: DateTime(2026),
      );
      expect(TaskRights(given, me: 1).cancel, isTrue);
      expect(
        TaskRights(given, me: 1, blocked: {'delete_tasks'}).cancel,
        isFalse,
      );
    });
  });

  group('previewing a role', () {
    ProviderContainer signedIn(AppUser user) {
      final c = ProviderContainer(
        overrides: [
          currentUserProvider.overrideWith(() => _SignedIn(user)),
          sessionProvider.overrideWith(_Session.new),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('an admin sees the app as the role gives it, then goes back', () {
      final c = signedIn(admin);
      final me = c.read(currentUserProvider.notifier);
      me.preview(junior);
      final seen = c.read(currentUserProvider)!;
      expect(seen.id, admin.id);
      expect(seen.role, UserRole.team);
      expect(seen.pages, junior.pages);
      expect(seen.roleId, junior.id);
      expect(c.read(rolePreviewProvider)?.name, 'Junior officer');
      expect(c.read(sessionProvider), UserRole.team);
      expect(c.read(mayDoProvider(ActionRight.assign)), isFalse);
      expect(c.read(mayDoProvider(ActionRight.review)), isTrue);

      // Their own details arriving meanwhile wait for the end.
      me.update(admin.copyWith(lastSignIn: DateTime(2026, 12, 21)));
      expect(c.read(currentUserProvider)!.role, UserRole.team);

      me.endPreview();
      final back = c.read(currentUserProvider)!;
      expect(back.role, UserRole.admin);
      expect(back.lastSignIn, DateTime(2026, 12, 21));
      expect(back.pages, isNull);
      expect(c.read(rolePreviewProvider), isNull);
      expect(c.read(mayDoProvider(ActionRight.assign)), isTrue);
    });

    test('only admins preview, and signing out ends it', () {
      final c = signedIn(joy);
      c.read(currentUserProvider.notifier).preview(junior);
      expect(c.read(rolePreviewProvider), isNull);
      expect(c.read(currentUserProvider), same(joy));

      final a = signedIn(admin);
      a.read(currentUserProvider.notifier).preview(junior);
      a.read(currentUserProvider.notifier).signedOut();
      expect(a.read(rolePreviewProvider), isNull);
      expect(a.read(currentUserProvider), isNull);
    });

    testWidgets('the banner says so and stops it', (tester) async {
      tester.view.physicalSize = const Size(1200, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = signedIn(admin);
      c.read(currentUserProvider.notifier).preview(junior);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            builder: (context, child) => RolePreviewBanner(child: child!),
            home: const Scaffold(body: Center(child: Text('The app'))),
          ),
        ),
      );
      expect(find.text('The app'), findsOneWidget);
      expect(find.textContaining('Previewing as Junior officer'), findsOne);
      if (capture) await shot('rights_preview_banner_desktop');
      await tester.tap(find.byKey(const ValueKey('role-preview-stop')));
      await tester.pump();
      expect(find.byKey(const ValueKey('role-preview-banner')), findsNothing);
      expect(c.read(currentUserProvider)!.role, UserRole.admin);
    });
  });

  group('choosing actions', () {
    Future<void> pumpField(
      WidgetTester tester, {
      required UserRole level,
      required Set<String> blocked,
      required ValueChanged<Set<String>> onChanged,
      bool money = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ActionRightsField(
                level: level,
                blocked: blocked,
                seesMoney: money,
                onChanged: onChanged,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('unticking takes an action away', (tester) async {
      Set<String>? changed;
      await pumpField(
        tester,
        level: UserRole.team,
        blocked: const {},
        onChanged: (v) => changed = v,
      );
      // No revenue: no money actions.
      expect(find.byKey(const ValueKey('action-receipts')), findsNothing);
      expect(
        find.text(
          'Every action the Team level allows. Untick one to '
          'take it away.',
        ),
        findsOne,
      );
      await tester.tap(find.byKey(const ValueKey('action-review')));
      expect(changed, {'review'});

      await pumpField(
        tester,
        level: UserRole.team,
        blocked: const {'review'},
        money: true,
        onChanged: (v) => changed = v,
      );
      expect(find.byKey(const ValueKey('action-receipts')), findsOne);
      expect(find.text('Taken away: approve or return tasks.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('action-review')));
      expect(changed, isEmpty);
    });

    testWidgets('admins keep everything', (tester) async {
      await pumpField(
        tester,
        level: UserRole.admin,
        blocked: const {'review'},
        onChanged: (_) {},
      );
      expect(find.text('Admins can do everything.'), findsOne);
      expect(find.byType(FilterChip), findsNothing);
    });

    Future<_Sync> pumpEditor(
      WidgetTester tester, {
      AccountRole? role,
      Size size = const Size(900, 1100),
      double ratio = 1,
      Brightness brightness = Brightness.light,
      double text = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      final sync = _Sync();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [cloudSyncProvider.overrideWith(() => sync)],
          child: MaterialApp(
            theme: buildAppTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(text)),
              child: child!,
            ),
            home: Scaffold(
              body: RoleEditor(role: role, taken: [?role]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return sync;
    }

    testWidgets('a role saves the actions it takes away', (tester) async {
      final sync = await pumpEditor(tester, role: junior);
      expect(find.text('ACTIONS'), findsOne);
      await tester.ensureVisible(
        find.byKey(const ValueKey('role-action-review')),
      );
      await tester.tap(find.byKey(const ValueKey('role-action-review')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('role-save')));
      await tester.pumpAndSettle();
      expect(sync.saved, {...junior.blocked, 'review'});
    });

    testWidgets('an admin role takes nothing away', (tester) async {
      final sync = await pumpEditor(
        tester,
        role: const AccountRole(
          id: 3,
          name: 'Office admin',
          base: UserRole.admin,
        ),
      );
      expect(find.text('Admins can do everything.'), findsOne);
      await tester.tap(find.byKey(const ValueKey('role-save')));
      await tester.pumpAndSettle();
      expect(sync.saved, isEmpty);
    });

    testWidgets('screenshots of a role with actions taken away', (
      tester,
    ) async {
      if (!capture) return;
      await pumpEditor(tester, role: junior);
      await shot('rights_role_editor_desktop');
      await pumpEditor(
        tester,
        role: junior,
        size: const Size(3000, 2000),
        ratio: 2,
      );
      await shot('rights_role_editor_hires');
      await pumpEditor(
        tester,
        role: junior,
        size: const Size(720, 1152),
        brightness: Brightness.dark,
        text: 1.15,
      );
      await shot('rights_role_editor_tablet_dark');
    });
  });

  group('the activity log', () {
    final now = DateTime.now();
    Map<String, Object?> entry(
      int id,
      String table,
      String action, {
      Duration ago = Duration.zero,
      String actor = 'Ada Admin',
      int? actorId = 1,
      Map<String, Object?>? before,
      Map<String, Object?>? after,
      List<String> changed = const [],
    }) => {
      'id': id,
      'at': now.subtract(ago).toUtc().toIso8601String(),
      'actor': actor,
      'actor_id': actorId,
      'action': action,
      'table_name': table,
      'record_id': '${after?['id'] ?? before?['id'] ?? id}',
      'changed': changed,
      'old_row': before,
      'new_row': after,
    };

    late List<Map<String, Object?>> filters;
    final rows = [
      entry(
        9,
        'revenue_entries',
        'changed',
        before: {'id': 40, 'amount_cents': 500000, 'date': '2026-12-20'},
        after: {'id': 40, 'amount_cents': 700000, 'date': '2026-12-20'},
        changed: ['amount_cents'],
      ),
      entry(
        8,
        'account_roles',
        'added',
        ago: const Duration(minutes: 30),
        after: {'id': 7, 'name': 'Junior officer', 'base_role': 'team'},
      ),
      entry(
        7,
        'student_documents',
        'deleted',
        ago: const Duration(days: 1),
        actor: 'Joy Wanjiru',
        actorId: 2,
        before: {'id': 3, 'label': 'Passport', 'expires': '2027-03-01'},
      ),
    ];

    Future<void> pumpLog(
      WidgetTester tester, {
      Size size = const Size(1000, 800),
      double ratio = 1,
      Brightness brightness = Brightness.light,
      double text = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      filters = [];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            auditServiceProvider.overrideWithValue(
              AuditService((name, [params]) async {
                expect(name, 'audit_search');
                final f = Map<String, Object?>.from(params!['p_filter'] as Map);
                filters.add(f);
                final tables = f['tables'] as List?;
                final q = '${f['q'] ?? ''}'.toLowerCase();
                return {
                  'entries': [
                    for (final r in rows)
                      if ((tables == null ||
                              tables.contains(r['table_name'])) &&
                          (f['actor_id'] == null ||
                              f['actor_id'] == r['actor_id']) &&
                          (q.isEmpty || '$r'.toLowerCase().contains(q)))
                        r,
                  ],
                  'more': false,
                };
              }),
            ),
            currencyProvider.overrideWithValue('KSh'),
            auditPeopleProvider.overrideWith((ref) async => const [admin, joy]),
          ],
          child: MaterialApp(
            theme: buildAppTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(text)),
              child: child!,
            ),
            home: const Scaffold(body: ActivityLogDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('changes by day, narrowed and opened', (tester) async {
      await pumpLog(tester);
      expect(filters.single, {'limit': 100});
      expect(find.text('TODAY'), findsOne);
      expect(find.text('YESTERDAY'), findsOne);
      expect(find.text('changed payment'), findsOne);
      expect(find.textContaining('3 changes'), findsOne);

      // Words: asked for once typing stops.
      await tester.enterText(
        find.byKey(const ValueKey('activity-search')),
        'passport',
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(filters, hasLength(1));
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(filters.last['q'], 'passport');
      expect(find.text('deleted client document'), findsOne);
      expect(find.text('changed payment'), findsNothing);
      expect(find.textContaining('1 change match'), findsOne);

      // Clearing everything.
      await tester.tap(find.byKey(const ValueKey('activity-clear')));
      await tester.pumpAndSettle();
      expect(filters.last, {'limit': 100});

      // An area.
      await tester.tap(find.byKey(const ValueKey('activity-area')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('People & roles').last);
      await tester.pumpAndSettle();
      expect(filters.last['tables'], [
        'app_users',
        'account_roles',
        'departments',
        'staff_profiles',
      ]);
      expect(find.text('added role'), findsOne);

      // Who.
      await tester.tap(find.byKey(const ValueKey('activity-clear')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('activity-person')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Joy Wanjiru').last);
      await tester.pumpAndSettle();
      expect(filters.last['actor_id'], 2);
      expect(find.text('Joy Wanjiru'), findsWidgets);
      expect(find.text('changed payment'), findsNothing);

      // The details of one change.
      await tester.tap(find.byKey(const ValueKey('activity-clear')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('activity-entry-9')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('activity-entry')), findsOne);
      expect(find.text('Payment changed'), findsOne);
      expect(
        find.byKey(const ValueKey('activity-field-amount_cents')),
        findsOne,
      );
      expect(find.text('KSh 5,000'), findsOne);
      expect(find.text('KSh 7,000'), findsOne);
      if (capture) await shot('rights_activity_entry_desktop');
    });

    testWidgets('nothing matching says so', (tester) async {
      await pumpLog(tester);
      await tester.enterText(
        find.byKey(const ValueKey('activity-search')),
        'zzz',
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(find.text('No changes match. Try fewer filters.'), findsOne);
    });

    testWidgets('screenshots of the activity log', (tester) async {
      if (!capture) return;
      await pumpLog(tester);
      await shot('rights_activity_log_desktop');
      await pumpLog(tester, size: const Size(3000, 2000), ratio: 2);
      await shot('rights_activity_log_hires');
      await pumpLog(
        tester,
        size: const Size(720, 1152),
        brightness: Brightness.dark,
        text: 1.15,
      );
      await shot('rights_activity_log_tablet_dark');
      await pumpLog(tester, size: const Size(390, 844));
      await shot('rights_activity_log_phone');
    });
  });
}

class _SignedIn extends CurrentUserNotifier {
  _SignedIn(this.user);
  final AppUser user;

  @override
  AppUser? build() => user;
}

/// As with personal accounts: the role is the signed-in person's.
class _Session extends SessionNotifier {
  @override
  UserRole? build() => ref.watch(currentUserProvider)?.role;
}

class _Sync extends CloudSyncController {
  Set<String>? saved;

  @override
  CloudSyncState build() => const CloudSyncState();

  @override
  Future<AccountRole> saveRole({
    int? id,
    required String name,
    required UserRole base,
    required ReportAccess reportAccess,
    required Set<String>? pages,
    required Set<String> cards,
    Set<String> blocked = const {},
  }) async {
    saved = blocked;
    return AccountRole(
      id: id ?? 99,
      name: name,
      base: base,
      reportAccess: reportAccess,
      pages: pages,
      cards: cards,
      blocked: blocked,
    );
  }
}
