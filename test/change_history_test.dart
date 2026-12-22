import 'dart:io';

import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/screens/recent_changes/recent_changes_dialog.dart';
import 'package:client_tracker/services/change_history.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/edit_queue.dart';
import 'package:client_tracker/services/student_undo.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/services/undo_handlers.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Recent changes: the person's own last changes on this device, each with
/// Undo, refused when someone changed it again since.
void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
  Future<void> shot(String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../tool/shots/review/$name.png'),
  );

  setUpAll(() async {
    registerUndoHandlers();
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

  const ada = AppUser(
    id: 1,
    username: 'ada',
    fullName: 'Ada Admin',
    role: UserRole.admin,
  );
  const ben = AppUser(
    id: 2,
    username: 'ben',
    fullName: 'Ben Okoth',
    role: UserRole.admin,
  );

  late AppDatabase db;
  setUp(() => db = openInMemoryDatabase());
  tearDown(() => db.close());

  ProviderContainer signedIn(AppUser user) {
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        currentUserProvider.overrideWith(() => _SignedIn(user)),
        sessionProvider.overrideWith(_Session.new),
        currencyProvider.overrideWithValue('KSh'),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  group('the list', () {
    test('kept per person, newest first, at most 50', () {
      final c = signedIn(ada);
      final h = c.read(changeHistoryProvider.notifier);
      for (var i = 0; i < 55; i++) {
        h.record(area: ChangeArea.money, kind: 'money.add', title: 'Change $i');
      }
      final list = c.read(changeHistoryProvider);
      expect(list, hasLength(ChangeHistory.keep));
      expect(list.first.title, 'Change 54');
      expect(list.last.title, 'Change 5');
      expect({for (final x in list) x.id}, hasLength(50));

      // Still there after a restart; someone else on this PC sees nothing.
      expect(signedIn(ada).read(changeHistoryProvider), hasLength(50));
      expect(signedIn(ben).read(changeHistoryProvider), isEmpty);
    });

    test('changes older than two weeks are dropped', () {
      final old = RecentChange(
        id: 1,
        area: ChangeArea.money,
        kind: 'money.add',
        title: 'Old',
        at: DateTime.now().subtract(const Duration(days: 15)),
      );
      final fresh = RecentChange(
        id: 2,
        area: ChangeArea.money,
        kind: 'money.add',
        title: 'Fresh',
        at: DateTime.now().subtract(const Duration(days: 1)),
      );
      db.raw.execute('INSERT INTO sync_state (k, v) VALUES (?, ?);', [
        'recent_changes:1',
        '[${_json(fresh)},${_json(old)}]',
      ]);
      final list = signedIn(ada).read(changeHistoryProvider);
      expect([for (final x in list) x.title], ['Fresh']);
    });

    test('Ctrl+Z reaches only a change from the last few minutes', () {
      RecentChange at(int id, Duration ago) => RecentChange(
        id: id,
        area: ChangeArea.money,
        kind: 'money.add',
        title: 'Change $id',
        at: DateTime.now().subtract(ago),
      );
      db.raw.execute('INSERT INTO sync_state (k, v) VALUES (?, ?);', [
        'recent_changes:1',
        '[${_json(at(2, const Duration(minutes: 30)))},'
            '${_json(at(1, const Duration(minutes: 2)))}]',
      ]);
      final c = signedIn(ada);
      final h = c.read(changeHistoryProvider.notifier);
      // The newest is too old: Ctrl+Z doesn't reach past it either.
      expect(h.latest, isNull);
      expect(h.canUndo(c.read(changeHistoryProvider).first), isTrue);
      h.record(area: ChangeArea.money, kind: 'money.add', title: 'Now');
      expect(h.latest?.title, 'Now');
    });

    test('an unreadable list starts afresh', () {
      db.raw.execute('INSERT INTO sync_state (k, v) VALUES (?, ?);', [
        'recent_changes:1',
        'not json',
      ]);
      expect(signedIn(ada).read(changeHistoryProvider), isEmpty);
    });
  });

  group('money', () {
    test('adding, then undo deletes it', () async {
      final c = signedIn(ada);
      final id = c
          .read(appActionsProvider)
          .addRevenue(DateTime(2026, 12, 21), 500000, note: 'M-Pesa Jane');
      final change = c.read(changeHistoryProvider).single;
      expect(change.title, 'Added a payment');
      expect(change.detail, 'KSh 5,000 · M-Pesa Jane');
      final outcome = await c.read(changeHistoryProvider.notifier).undo(change);
      expect(outcome, UndoOutcome.done);
      expect(RevenueRepository(db).entry(id), isNull);
      expect(c.read(changeHistoryProvider).single.undone, isTrue);
      // Undoing isn't a change of its own.
      expect(c.read(changeHistoryProvider), hasLength(1));
      expect(c.read(changeHistoryProvider.notifier).latest, isNull);
    });

    test('an edit goes back to exactly what it was', () async {
      final c = signedIn(ada);
      final repo = RevenueRepository(db);
      final actions = c.read(appActionsProvider);
      final id = repo.add(
        DateTime(2026, 12, 20),
        500000,
        note: 'Jane',
        at: DateTime(2026, 12, 20, 9, 30),
        purpose: 'Application fee',
      );
      final before = repo.entry(id)!;
      actions.updateRevenue(
        id,
        amountCents: 450000,
        note: 'Jane W.',
        at: DateTime(2026, 12, 21, 14),
        purpose: 'Visa fee',
      );
      // Saving it unchanged isn't noted.
      final now = repo.entry(id)!;
      actions.updateRevenue(
        id,
        amountCents: now.amountCents,
        note: now.note,
        purpose: now.purpose,
      );
      final change = c.read(changeHistoryProvider).single;
      expect(change.detail, 'KSh 5,000 → KSh 4,500');
      expect(
        await c.read(changeHistoryProvider.notifier).undo(change),
        UndoOutcome.done,
      );
      expect(repo.entry(id)!.sameAs(before), isTrue);
    });

    test('a deleted payment comes back', () async {
      final c = signedIn(ada);
      final repo = RevenueRepository(db);
      final id = repo.add(DateTime(2026, 12, 21), 120000, note: 'Refund?');
      final before = repo.entry(id)!;
      c.read(appActionsProvider).deleteRevenue(id);
      final change = c.read(changeHistoryProvider).first;
      expect(change.kind, 'money.delete');
      expect(
        await c.read(changeHistoryProvider.notifier).undo(change),
        UndoOutcome.done,
      );
      expect(repo.entry(id)!.sameAs(before), isTrue);
    });

    test('changed again since: left alone, and can be tried later', () async {
      final c = signedIn(ada);
      final repo = RevenueRepository(db);
      final actions = c.read(appActionsProvider);
      final id = repo.add(DateTime(2026, 12, 21), 100000);
      actions.updateRevenue(id, amountCents: 200000, note: '');
      final first = c.read(changeHistoryProvider).single;
      // Someone else (synced in) changes it afterwards.
      repo.update(id, amountCents: 300000, note: 'by Ben');
      final h = c.read(changeHistoryProvider.notifier);
      expect(await h.undo(first), UndoOutcome.changedSince);
      expect(repo.entry(id)!.amountCents, 300000);
      expect(c.read(changeHistoryProvider).single.undone, isFalse);
      expect(
        undoMessage(first, UndoOutcome.changedSince),
        startsWith('Not undone: it was changed again'),
      );
    });

    test('deleted since, or already back: nothing to undo', () async {
      final c = signedIn(ada);
      final repo = RevenueRepository(db);
      final actions = c.read(appActionsProvider);
      final id = repo.add(DateTime(2026, 12, 21), 100000);
      actions.updateRevenue(id, amountCents: 200000, note: '');
      repo.delete(id);
      final h = c.read(changeHistoryProvider.notifier);
      expect(
        await h.undo(c.read(changeHistoryProvider).single),
        UndoOutcome.gone,
      );

      final id2 = repo.add(DateTime(2026, 12, 21), 5000);
      final kept = repo.entry(id2)!;
      actions.deleteRevenue(id2);
      repo.restore(kept);
      expect(
        await h.undo(c.read(changeHistoryProvider).first),
        UndoOutcome.gone,
      );
    });

    test('no Money page any more: not undone', () async {
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          currentUserProvider.overrideWith(
            () => _SignedIn(
              const AppUser(
                id: 3,
                username: 'tia',
                fullName: 'Tia',
                role: UserRole.team,
                pages: {'home'},
              ),
            ),
          ),
          sessionProvider.overrideWith(_Session.new),
          currencyProvider.overrideWithValue('KSh'),
        ],
      );
      addTearDown(c.dispose);
      final repo = RevenueRepository(db);
      final id = repo.add(DateTime(2026, 12, 21), 100000);
      c
          .read(changeHistoryProvider.notifier)
          .record(
            area: ChangeArea.money,
            kind: 'money.add',
            title: 'Added a payment',
            data: {'after': repo.entry(id)!.toJson()},
          );
      final change = c.read(changeHistoryProvider).single;
      final outcome = await c.read(changeHistoryProvider.notifier).undo(change);
      expect(outcome, UndoOutcome.notAllowed);
      expect(undoMessage(change, outcome), contains('can’t make this kind'));
      expect(repo.entry(id), isNotNull);
    });
  });

  group('to-dos', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<(ProviderContainer, TodoListNotifier)> withTwo() async {
      final c = signedIn(ada);
      final list = c.read(todoListProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      list.add(const TodoItem(id: 0, title: 'Call the embassy'));
      list.add(const TodoItem(id: 0, title: 'Print the forms'));
      return (c, list);
    }

    List<String> titles(ProviderContainer c) => [
      for (final t in c.read(todoListProvider))
        if (!t.deleted && !t.archived) t.title,
    ];

    test('deleted ones come back', () async {
      final (c, list) = await withTwo();
      list.remove([for (final t in c.read(todoListProvider)) t.key]);
      expect(titles(c), isEmpty);
      final change = c.read(changeHistoryProvider).single;
      expect(change.title, 'Deleted 2 to-dos');
      expect(change.detail, 'Call the embassy · Print the forms');
      expect(
        await c.read(changeHistoryProvider.notifier).undo(change),
        UndoOutcome.done,
      );
      expect(titles(c), ['Call the embassy', 'Print the forms']);
      // Already back: nothing more to do.
      list.remove([c.read(todoListProvider).first.key]);
      final again = c.read(changeHistoryProvider).first;
      list.restore([(0, c.read(todoListProvider).firstWhere((t) => true))]);
      expect(
        await c.read(changeHistoryProvider.notifier).undo(again),
        isNot(UndoOutcome.failed),
      );
    });

    test('cleared ones go back on the list', () async {
      final (c, list) = await withTwo();
      final first = c.read(todoListProvider).first;
      list.setDone([first.key], true);
      list.archive([first.key]);
      expect(titles(c), ['Print the forms']);
      final change = c.read(changeHistoryProvider).first;
      expect(change.title, 'Cleared a to-do');
      expect(
        await c.read(changeHistoryProvider.notifier).undo(change),
        UndoOutcome.done,
      );
      expect(titles(c), contains('Call the embassy'));
    });

    test('cleared, back, changed and cleared again: left alone', () async {
      final (c, list) = await withTwo();
      final first = c.read(todoListProvider).first;
      list.setDone([first.key], true);
      list.archive([first.key]);
      final change = c.read(changeHistoryProvider).first;
      list.edit([first.key], (t) => t.copyWith(archived: false));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      list.edit([first.key], (t) => t.copyWith(title: 'Call the embassy now'));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      list.edit([first.key], (t) => t.copyWith(archived: true));
      expect(
        await c.read(changeHistoryProvider.notifier).undo(change),
        UndoOutcome.changedSince,
      );
      expect(
        c.read(todoListProvider).firstWhere((t) => t.key == first.key).title,
        'Call the embassy now',
      );
    });
  });

  group('clients', () {
    Map<String, Object?> read(String status, {String? coe}) => {
      'version': 'v-$status-$coe',
      'columns': [
        {'name': 'Student Name', 'type': 'singleLineText'},
        {'name': 'Status', 'type': 'singleSelect'},
        {'name': 'COE date', 'type': 'date'},
      ],
      'shared': <String>[],
      'me': 1,
      'sees_all': true,
      'manages': true,
      'students': [
        {
          'id': 'recAAA111',
          'n': 'Doreen Kiptoo',
          's': status,
          'd': 'Visa',
          'c': 'Admin',
          'u': 1,
          'f': 1,
          'x': {'COE date': ?coe},
        },
      ],
    };

    final refProvider = Provider<Ref>((ref) => ref);

    (ProviderContainer, List<(String, Map<String, Object?>)>) withDoreen(
      Map<String, Object?> Function() online, {
      bool Function()? refuse,
    }) {
      final calls = <(String, Map<String, Object?>)>[];
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          currentUserProvider.overrideWith(() => _SignedIn(ada)),
          sessionProvider.overrideWith(_Session.new),
          studentsProvider.overrideWithValue(
            StudentsService((name, [params]) async {
              calls.add((name, params ?? const {}));
              if (name == 'students_read') return online();
              if (refuse?.call() ?? false) throw CloudException('not_allowed');
              return {'notes': ''};
            }),
          ),
        ],
      );
      addTearDown(c.dispose);
      c
          .read(studentsCacheProvider.notifier)
          .put(StudentsData.fromJson(read('Ongoing')));
      return (c, calls);
    }

    test('a status goes back when Airtable still has it', () async {
      var online = read('Awaiting COE');
      final (c, calls) = withDoreen(() => online);
      studentChangeNote(
        c.read(refProvider),
        'recAAA111',
        name: 'Doreen Kiptoo',
        status: 'Awaiting COE',
      )?.call();
      final change = c.read(changeHistoryProvider).single;
      expect(change.title, 'Changed Doreen Kiptoo’s status');
      expect(change.detail, 'Ongoing → Awaiting COE');
      expect(
        await c.read(changeHistoryProvider.notifier).undo(change),
        UndoOutcome.done,
      );
      final sent = calls.lastWhere((x) => x.$1 == 'students_update').$2;
      expect(sent, {'p_id': 'recAAA111', 'p_status': 'Ongoing'});
      online = read('Ongoing');
    });

    test('changed again in Airtable since: left alone', () async {
      final (c, calls) = withDoreen(() => read('Visa granted'));
      studentChangeNote(
        c.read(refProvider),
        'recAAA111',
        name: 'Doreen Kiptoo',
        status: 'Awaiting COE',
      )?.call();
      expect(
        await c
            .read(changeHistoryProvider.notifier)
            .undo(c.read(changeHistoryProvider).single),
        UndoOutcome.changedSince,
      );
      expect(calls.where((x) => x.$1 == 'students_update'), isEmpty);
    });

    test('a step day set goes back to empty', () async {
      final (c, calls) = withDoreen(() => read('Ongoing', coe: '2026-12-21'));
      studentChangeNote(
        c.read(refProvider),
        'recAAA111',
        name: 'Doreen Kiptoo',
        steps: {'COE date': DateTime(2026, 12, 21)},
      )?.call();
      final change = c.read(changeHistoryProvider).single;
      expect(change.title, 'Changed Doreen Kiptoo’s COE date');
      expect(change.detail, 'empty → 21 Dec 2026');
      expect(
        await c.read(changeHistoryProvider.notifier).undo(change),
        UndoOutcome.done,
      );
      final sent = calls.lastWhere((x) => x.$1 == 'students_update').$2;
      expect(sent['p_steps'], {'COE date': null});
    });

    test('noted only once Airtable took it, one at a time', () async {
      SharedPreferences.setMockInitialValues({});
      var refuse = true;
      final (c, _) = withDoreen(() => read('Ongoing'), refuse: () => refuse);
      c.listen(editQueueProvider, (_, _) {});
      final queue = c.read(editQueueProvider.notifier);
      await expectLater(
        queue.student(
          'recAAA111',
          name: 'Doreen Kiptoo',
          what: 'Status: Awaiting COE',
          status: 'Awaiting COE',
        ),
        throwsA(isA<CloudException>()),
      );
      expect(c.read(changeHistoryProvider), isEmpty, reason: 'refused');
      // Many at once (bulk) aren't noted.
      refuse = false;
      await queue.student(
        'recAAA111',
        name: 'Doreen Kiptoo',
        what: 'Status: Awaiting COE',
        status: 'Awaiting COE',
        remember: false,
      );
      expect(c.read(changeHistoryProvider), isEmpty);
      await queue.student(
        'recAAA111',
        name: 'Doreen Kiptoo',
        what: 'Status: Awaiting COE',
        status: 'Awaiting COE',
      );
      expect(
        c.read(changeHistoryProvider).single.detail,
        'Ongoing → Awaiting COE',
      );
    });

    test('the same status again, or a note: nothing noted', () {
      final (c, _) = withDoreen(() => read('Ongoing'));
      studentChangeNote(
        c.read(refProvider),
        'recAAA111',
        name: 'Doreen Kiptoo',
        status: 'Ongoing',
      )?.call();
      expect(c.read(changeHistoryProvider), isEmpty);
    });
  });

  group('the Recent changes page', () {
    Future<ProviderContainer> pump(
      WidgetTester tester, {
      Size size = const Size(1280, 860),
      double ratio = 1,
      Brightness brightness = Brightness.light,
      double text = 1,
      bool seed = true,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      final c = signedIn(ada);
      if (seed) {
        c.read(changeHistoryProvider.notifier).clear();
        final actions = c.read(appActionsProvider);
        final repo = RevenueRepository(db);
        final a = repo.add(
          DateTime(2026, 12, 21),
          500000,
          note: 'M-Pesa · Jane Wanjiru',
        );
        actions.updateRevenue(a, amountCents: 450000, note: 'M-Pesa · Jane');
        final b = actions.addRevenue(
          DateTime(2026, 12, 21),
          1250000,
          note: 'Bank transfer · Brian Otieno',
        );
        actions.deleteRevenue(b);
        actions.addRevenue(DateTime(2026, 12, 21), 300000, note: 'Cash');
      }
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: buildAppTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(text)),
              child: child!,
            ),
            home: const Scaffold(body: RecentChangesDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return c;
    }

    testWidgets('lists the changes and undoes one', (tester) async {
      final c = await pump(tester);
      expect(find.text('Today'), findsOne);
      expect(find.text('Added a payment'), findsNWidgets(2));
      expect(find.text('Deleted a payment'), findsOne);
      expect(find.text('Edited a payment'), findsOne);
      final newest = c.read(changeHistoryProvider).first;
      await tester.tap(find.byKey(ValueKey('recent-undo-${newest.id}')));
      await tester.pumpAndSettle();
      expect(find.text('Undone'), findsOne);
      expect(find.byKey(ValueKey('recent-undo-${newest.id}')), findsNothing);
    });

    testWidgets('a change made since is explained, not overwritten', (
      tester,
    ) async {
      final c = await pump(tester);
      final edit = c
          .read(changeHistoryProvider)
          .firstWhere((x) => x.kind == 'money.edit');
      final id = (edit.data['after']! as Map)['id']! as int;
      RevenueRepository(db).update(id, amountCents: 1, note: 'someone else');
      await tester.tap(find.byKey(ValueKey('recent-undo-${edit.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('recent-note-${edit.id}')), findsOne);
      expect(RevenueRepository(db).entry(id)!.amountCents, 1);
    });

    testWidgets('empty: says what will show here', (tester) async {
      await pump(tester, seed: false);
      expect(find.byKey(const ValueKey('recent-empty')), findsOne);
      expect(find.byKey(const ValueKey('recent-clear')), findsNothing);
    });

    testWidgets('screenshots', (tester) async {
      if (!capture) return;
      await pump(tester);
      await shot('recent_changes_desktop');
      await pump(tester, size: const Size(3000, 2000), ratio: 2);
      await shot('recent_changes_hires');
      await pump(
        tester,
        size: const Size(720, 1152),
        brightness: Brightness.dark,
        text: 1.15,
      );
      await shot('recent_changes_tablet_dark');
      await pump(tester, size: const Size(390, 844));
      await shot('recent_changes_phone');
    });
  });
}

String _json(RecentChange c) =>
    '{"id":${c.id},"area":"money","kind":"${c.kind}","title":"${c.title}",'
    '"at":"${c.at.toIso8601String()}"}';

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
