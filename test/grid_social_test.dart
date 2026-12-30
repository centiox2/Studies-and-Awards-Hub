import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/open_link.dart';
import 'package:client_tracker/screens/tables/grid_talk.dart';
import 'package:client_tracker/screens/tables/tables_screen.dart';
import 'package:client_tracker/services/app_links.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/grid_here.dart';
import 'package:client_tracker/services/grid_social.dart';
import 'package:client_tracker/services/grid_tables.dart';
import 'package:client_tracker/services/profile_service.dart'
    show staffDirectoryProvider;
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'review_fonts.dart';
import 'grid_fake.dart' show slideTo;
import 'test_helpers.dart';

/// Comments on a record, following it, what others changed, and links to a
/// record (docs/tables.md; the server's side: tool/grid_social_sql_test.mjs).

class _Me extends CurrentUserNotifier {
  @override
  AppUser? build() => AppUser(
    id: 1,
    username: 'ellis',
    fullName: 'Ellis Moran',
    role: UserRole.admin,
  );
}

class _Role extends AdminSessionNotifier {
  @override
  UserRole? build() => UserRole.admin;
}

String _rec(int i) => 'rec${'$i'.padLeft(14, '0')}';

/// The online database, as these need it.
class _Cloud {
  _Cloud({this.level = 3, this.records = 12});
  int level;
  final int records;
  int version = 5;
  final calls = <(String, Map<String, Object?>)>[];

  /// What a call of this name is refused with.
  final fail = <String, Object>{};
  Completer<void>? hold;

  Set<String> changed = {};
  Set<String> follows = {};
  Set<int> news = {};

  /// The others in table 1, and in the other tables.
  List<Map<String, Object?>> here = [], busy = [];

  Map<String, Object?> person(
    int id,
    String name, {
    int? at,
    int? field,
    bool editing = false,
  }) => {
    'id': id,
    'name': name,
    'rec': at == null ? null : _rec(at),
    'field': field,
    'editing': editing,
    'lately': editing,
  };
  final gone = <String>{};
  final comments = <String, List<Map<String, Object?>>>{};
  int _next = 1;

  void say(
    int i,
    String who,
    String body, {
    int user = 2,
    DateTime? at,
    bool edited = false,
  }) => (comments[_rec(i)] ??= []).add({
    'id': _next++,
    'user_id': user,
    'who': who,
    'body': body,
    'at': (at ?? DateTime.now()).toUtc().toIso8601String(),
    'edited': edited,
  });

  Iterable<Map<String, Object?>> named(String name) => [
    for (final (n, p) in calls)
      if (n == name) p,
  ];

  Map<String, Object?> _talk(String rec) => {
    'comments': [
      for (final c in comments[rec] ?? const <Map<String, Object?>>[])
        {
          ...c,
          'mine': c['user_id'] == 1,
          'may_delete': c['user_id'] == 1 || level == 3,
        },
    ],
    'people': [
      {'id': 2, 'full_name': 'Devon Lake', 'username': 'devon'},
      {'id': 3, 'full_name': 'Tori Banks', 'username': 'tori'},
    ],
    'following': follows.contains(rec),
  };

  (String, Map<String, Object?>) _find(Object? id) {
    for (final e in comments.entries) {
      for (final c in e.value) {
        if (c['id'] == id) return (e.key, c);
      }
    }
    throw CloudException('unknown_comment');
  }

  Future<Object?> call(String name, [Map<String, Object?>? params]) async {
    final p = params ?? const {};
    calls.add((name, p));
    if (name == 'grid_comment_add') {
      if (hold case final h?) await h.future;
    }
    if (fail[name] case final e?) throw e;
    switch (name) {
      case 'grid_list':
        return [
          for (final (id, n) in const [(1, 'Visas'), (2, 'Housing')])
            {
              'id': id,
              'name': n,
              'group': 'Work',
              'source': 'airtable',
              'level': level,
              'archived': false,
              'records': records,
            },
        ];
      case 'grid_read':
        final full = p['p_since'] == null;
        return {
          'version': version,
          'stamp': '1:$level',
          'level': level,
          'full': full,
          'source': 'airtable',
          'fields': const [
            {'id': 11, 'name': 'Name', 'type': 'text', 'options': {}},
            {'id': 12, 'name': 'Notes', 'type': 'text', 'options': {}},
            {'id': 13, 'name': 'Due', 'type': 'date', 'options': {}},
          ],
          'views': const [],
          'rows': [
            if (full)
              for (var i = 0; i < records; i++)
                if (!gone.contains(_rec(i)))
                  {
                    'rec': _rec(i),
                    'v': 5,
                    'pos': i,
                    'cells': {
                      '11': _names[i % _names.length],
                      '12': 'Waiting for the reply to letter ${i + 1}',
                      '13': '2027-01-${'${i % 28 + 1}'.padLeft(2, '0')}',
                    },
                    'updated_at': '2026-12-22T06:36:00Z',
                  },
          ],
          'gone': full ? const <String>[] : [...gone],
        };
      case 'grid_record_history':
        return const [];
      case 'grid_marks':
        final open = p['p_open'] == true;
        if (open) news.remove(p['p_table']);
        final here = p['p_table'] == 1;
        return {
          'upto': version,
          'changed': here ? [...changed] : const [],
          'comments': here
              ? {
                  for (final e in comments.entries)
                    if (e.value.isNotEmpty) e.key: e.value.length,
                }
              : const {},
          'follows': here ? [...follows] : const [],
        };
      case 'grid_news':
        return [...news];
      case 'grid_here':
        return p['p_leave'] == true
            ? const <String, Object?>{}
            : {
                'version': version,
                'people': p['p_table'] == 1 ? [...here] : const [],
                'tables': [...busy],
              };
      case 'grid_seen_set':
        p['p_rec'] == null ? changed.clear() : changed.remove(p['p_rec']);
        return null;
      case 'grid_follow_set':
        final rec = '${p['p_rec']}';
        p['p_on'] == true ? follows.add(rec) : follows.remove(rec);
        return null;
      case 'grid_comments':
        return _talk('${p['p_rec']}');
      case 'grid_comment_add':
        final rec = '${p['p_rec']}';
        say(
          int.parse(rec.substring(3)),
          'Ellis Moran',
          '${p['p_body']}',
          user: 1,
        );
        follows.add(rec);
        version++;
        return _talk(rec);
      case 'grid_comment_edit':
        final (rec, c) = _find(p['p_id']);
        c['body'] = p['p_body'];
        c['edited'] = true;
        version++;
        return _talk(rec);
      case 'grid_comment_delete':
        final (rec, c) = _find(p['p_id']);
        comments[rec]!.remove(c);
        version++;
        return _talk(rec);
    }
    throw StateError('unexpected $name');
  }
}

const _names = [
  'Aria Holt',
  'Bo Lindqvist',
  'Cleo Marsh',
  'Dara Finch',
  'Eli Novak',
  'Faye Orr',
  'Gus Petrie',
];

void main() {
  setUpAll(loadReviewFonts);

  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = openWorkspaceTestDatabase();
  });
  tearDown(() => db.close());

  late BuildContext appContext;
  late WidgetRef appRef;

  Future<ProviderContainer> pump(
    WidgetTester tester,
    _Cloud cloud, {
    Size size = const Size(1440, 900),
    double text = 1,
    double ratio = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountsEnabledProvider.overrideWithValue(true),
        sessionProvider.overrideWith(_Role.new),
        currentUserProvider.overrideWith(_Me.new),
        gridServiceProvider.overrideWithValue(GridService(cloud.call)),
        staffDirectoryProvider.overrideWith((ref) async => const []),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                appContext = context;
                appRef = ref;
                return const TablesScreen();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Finder key(String k) => find.byKey(ValueKey(k));
  Future<void> tap(WidgetTester tester, String k) async {
    await slideTo(tester, k);
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String k, String text) async {
    await tester.enterText(key(k), text);
    await tester.pumpAndSettle();
  }

  /// The next look for changes, 20 seconds on.
  Future<void> look(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
  }

  String? copied;
  void clipboard(WidgetTester tester) {
    copied = null;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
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
  }

  group('links', () {
    test('to a table, a record, and its comments', () {
      for (final url in [
        'sahub://table/3',
        'sahub://table/3/${_rec(4)}',
        'sahub://table/3/${_rec(4)}/comments',
      ]) {
        final link = AppLink.parse(url)!;
        expect(link.kind, LinkKind.table);
        expect(link.url, url);
        expect(linkTab(link), AppTab.tables);
      }
      expect(AppLink.record(3, _rec(4)).url, 'sahub://table/3/${_rec(4)}');
      for (final url in [
        'sahub://table',
        'sahub://table/0',
        'sahub://table/x',
        'sahub://table/3/other',
        'sahub://table/3/rec1',
        'sahub://table/3/${_rec(4)}/more',
        'sahub://table/${'9' * 40}',
      ]) {
        expect(AppLink.parse(url), isNull, reason: url);
      }
    });

    test('in a comment, without what comes after them', () {
      List<String> links(String t) => [
        for (final p in gridCommentParts(t))
          if (p.link.isNotEmpty) p.link,
      ];
      expect(links('nothing here, @devon'), isEmpty);
      expect(links('See https://example.com/a?b=1.'), [
        'https://example.com/a?b=1',
      ]);
      expect(links('(www.example.com)'), ['https://www.example.com']);
      expect(links('https://example.com/a_(b), then sahub://task/4'), [
        'https://example.com/a_(b)',
        'sahub://task/4',
      ]);
      const text = 'One https://example.com two.';
      expect(gridCommentParts(text).map((p) => p.text).join(), text);
      expect(links('https:// and http://'), isEmpty);
    });

    testWidgets('open the table, and the record over it', (tester) async {
      final cloud = _Cloud()..say(4, 'Devon Lake', 'Who has the letter?');
      final container = await pump(tester, cloud);
      container.read(navTabProvider.notifier).set(AppTab.home);
      unawaited(openAppLink(appContext, appRef, AppLink.record(1, _rec(4))));
      await tester.pumpAndSettle();
      expect(container.read(navTabProvider), AppTab.tables);
      expect(key('grid-record-dialog'), findsOneWidget);
      expect(find.text('Who has the letter?'), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      unawaited(
        openAppLink(
          appContext,
          appRef,
          AppLink.record(1, _rec(4), comments: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Who has the letter?'), findsOneWidget);
    });

    testWidgets('say so when the record is deleted, or the table isn’t '
        'theirs', (tester) async {
      final cloud = _Cloud()..gone.add(_rec(4));
      await pump(tester, cloud);
      expect(
        await tester.runAsync(
          () => openAppLink(appContext, appRef, AppLink.record(1, _rec(4))),
        ),
        isFalse,
      );
      await tester.pumpAndSettle();
      expect(find.text('That record was deleted.'), findsOneWidget);
      expect(key('grid-record-dialog'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();

      expect(
        await tester.runAsync(
          () => openAppLink(appContext, appRef, AppLink.record(77, _rec(4))),
        ),
        isFalse,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('a table you don’t have'), findsOneWidget);
      expect(key('grid-record-dialog'), findsNothing);
    });

    testWidgets('are copied from the record and the right-click menu', (
      tester,
    ) async {
      clipboard(tester);
      await pump(tester, _Cloud());
      await tester.tapAt(
        tester.getCenter(key('grid-cell-${_rec(2)}-12')),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tap(tester, 'grid-do-link');
      expect(copied, 'sahub://table/1/${_rec(2)}');
      expect(find.text(gridLinkCopied), findsOneWidget);
      copied = null;
      await tap(tester, 'grid-open-${_rec(3)}');
      await tap(tester, 'grid-record-copy-link');
      expect(copied, 'sahub://table/1/${_rec(3)}');
      copied = null;
      await tap(tester, 'grid-record-more');
      await tap(tester, 'grid-record-link');
      expect(copied, 'sahub://table/1/${_rec(3)}');
    });
  });

  group('comments', () {
    testWidgets('are written, changed and deleted', (tester) async {
      final cloud = _Cloud()
        ..say(0, 'Devon Lake', 'Ask @tori about https://example.com/x.');
      await pump(tester, cloud);
      expect(key('grid-comments-${_rec(0)}'), findsOneWidget);
      await tap(tester, 'grid-open-${_rec(0)}');
      expect(find.text('Comments 1'), findsOneWidget);
      await tap(tester, 'grid-record-comments');
      expect(find.textContaining('Devon Lake · today'), findsOneWidget);
      // Not one's own: no Edit. Whoever manages the table may delete it.
      expect(key('grid-comment-edit-1'), findsNothing);
      expect(key('grid-comment-delete-1'), findsOneWidget);
      expect(
        find.text('Comments stay in the app; they aren’t sent to Airtable.'),
        findsOneWidget,
      );

      await type(tester, 'grid-comment-field', ' Done @devon ');
      await tap(tester, 'grid-comment-send');
      final sent = cloud.named('grid_comment_add').single;
      expect(sent['p_body'], 'Done @devon');
      expect(sent['p_table'], 1);
      expect(sent['p_rec'], _rec(0));
      expect(find.text('Comments 2'), findsOneWidget);
      expect(find.textContaining('You · today'), findsOneWidget);
      expect(
        tester.widget<TextField>(key('grid-comment-field')).controller!.text,
        '',
      );
      // The newest is first.
      expect(
        tester.getTopLeft(key('grid-comment-2')).dy,
        lessThan(tester.getTopLeft(key('grid-comment-1')).dy),
      );
      // Writing one follows the record.
      expect(find.byTooltip('Stop following this record'), findsOneWidget);

      // Another part of the record looked at meanwhile: it's still there.
      await tap(tester, 'grid-comment-edit-2');
      await type(tester, 'grid-comment-edit-field', 'All done');
      await tap(tester, 'grid-record-details');
      await tap(tester, 'grid-record-comments');
      await tap(tester, 'grid-comment-edit-2');
      expect(find.text('All done'), findsOneWidget);
      await tap(tester, 'grid-comment-edit-save');
      expect(cloud.named('grid_comment_edit').single['p_body'], 'All done');
      expect(find.textContaining('· edited'), findsOneWidget);

      await tap(tester, 'grid-comment-delete-2');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(cloud.named('grid_comment_delete'), isEmpty);
      await tap(tester, 'grid-comment-delete-2');
      await tap(tester, 'grid-comment-delete-go');
      expect(find.text('Comments 1'), findsOneWidget);
      expect(find.textContaining('All done'), findsNothing);
    });

    testWidgets('a reader writes them too, and can’t delete others’', (
      tester,
    ) async {
      final cloud = _Cloud(level: 1)..say(0, 'Devon Lake', 'Hello');
      await pump(tester, cloud);
      await tap(tester, 'grid-open-${_rec(0)}');
      await tap(tester, 'grid-record-comments');
      expect(key('grid-comment-delete-1'), findsNothing);
      await type(tester, 'grid-comment-field', 'Hi');
      await tap(tester, 'grid-comment-send');
      expect(key('grid-comment-delete-2'), findsOneWidget);
    });

    testWidgets('@ lists who may see the table; Ctrl+Enter sends', (
      tester,
    ) async {
      final cloud = _Cloud();
      await pump(tester, cloud);
      await tap(tester, 'grid-open-${_rec(0)}');
      await tap(tester, 'grid-record-comments');
      await type(tester, 'grid-comment-field', 'Look @');
      expect(key('grid-mention-devon'), findsOneWidget);
      await tap(tester, 'grid-mention-tori');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(cloud.named('grid_comment_add').single['p_body'], 'Look @tori');
    });

    testWidgets('one that couldn’t be sent stays, and is the same one when '
        'sent again; closed, it’s kept', (tester) async {
      final cloud = _Cloud()..fail['grid_comment_add'] = CloudException('slow');
      await pump(tester, cloud);
      await tap(tester, 'grid-open-${_rec(0)}');
      await tap(tester, 'grid-record-comments');
      await type(tester, 'grid-comment-field', 'Kept words');
      await tap(tester, 'grid-comment-send');
      expect(
        find.textContaining('What you wrote is still here.'),
        findsOneWidget,
      );
      await tap(tester, 'grid-comment-send');
      final keys = {
        for (final p in cloud.named('grid_comment_add')) p['p_key'],
      };
      expect(keys, hasLength(1));
      expect(keys.single, isNotNull);
      // Changed, it's another one.
      await type(tester, 'grid-comment-field', 'Kept words, and more');
      await tap(tester, 'grid-comment-send');
      expect(cloud.named('grid_comment_add').last['p_key'], isNot(keys.single));

      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tap(tester, 'grid-open-${_rec(0)}');
      await tap(tester, 'grid-record-comments');
      expect(find.text('Kept words, and more'), findsOneWidget);
      expect(key('grid-comment-draft-restored'), findsOneWidget);
      cloud.fail.clear();
      await tap(tester, 'grid-comment-send');
      expect(key('grid-comment-draft-restored'), findsNothing);
      expect(find.text('Comments 1'), findsOneWidget);
    });

    testWidgets('that can’t be read say so, and are read again', (
      tester,
    ) async {
      final cloud = _Cloud()
        ..say(0, 'Devon Lake', 'Hello')
        ..fail['grid_comments'] = Exception('offline');
      await pump(tester, cloud);
      await tap(tester, 'grid-open-${_rec(0)}');
      await tap(tester, 'grid-record-comments');
      expect(find.text('Couldn’t read the comments'), findsOneWidget);
      cloud.fail.clear();
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Hello'), findsOneWidget);
    });

    testWidgets('someone else’s comes in while it’s open', (tester) async {
      final cloud = _Cloud();
      await pump(tester, cloud);
      await tap(tester, 'grid-open-${_rec(0)}');
      await tap(tester, 'grid-record-comments');
      expect(find.text('No comments yet'), findsOneWidget);
      cloud
        ..say(0, 'Tori Banks', 'Just now')
        ..version = 6;
      await look(tester);
      expect(find.text('Just now'), findsOneWidget);
      expect(find.text('Comments 1'), findsOneWidget);
    });

    testWidgets('the app’s own links open from the app', (tester) async {
      final cloud = _Cloud()..say(0, 'Devon Lake', 'Like sahub://task/4 again');
      final container = await pump(tester, cloud);
      await tap(tester, 'grid-open-${_rec(0)}');
      await tap(tester, 'grid-record-comments');
      // The middle of it is in the link.
      await tester.tap(find.byType(GridCommentText));
      await tester.pumpAndSettle();
      expect(key('grid-record-dialog'), findsNothing);
      expect(container.read(pendingLinkProvider), AppLink.task(4));
    });
  });

  group('what others changed', () {
    testWidgets('has a dot until it’s looked at', (tester) async {
      final cloud = _Cloud()..changed = {_rec(1), _rec(3)};
      await pump(tester, cloud);
      expect(key('grid-changed-${_rec(1)}'), findsOneWidget);
      expect(key('grid-changed-${_rec(3)}'), findsOneWidget);
      expect(key('grid-changed-${_rec(2)}'), findsNothing);
      await tap(tester, 'grid-open-${_rec(1)}');
      expect(cloud.named('grid_seen_set').single, {
        'p_table': 1,
        'p_rec': _rec(1),
        'p_upto': 5,
      });
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(key('grid-changed-${_rec(1)}'), findsNothing);
      expect(key('grid-changed-${_rec(3)}'), findsOneWidget);
      // Read again only when the table changed.
      final reads = cloud.named('grid_marks').length;
      await look(tester);
      expect(cloud.named('grid_marks').length, reads);
      cloud
        ..changed = {_rec(2), _rec(3)}
        ..version = 6;
      await look(tester);
      expect(cloud.named('grid_marks').length, reads + 1);
      expect(key('grid-changed-${_rec(2)}'), findsOneWidget);
    });

    testWidgets('is all marked as seen from the menu', (tester) async {
      final cloud = _Cloud()..changed = {_rec(1), _rec(3)};
      await pump(tester, cloud);
      await tap(tester, 'grid-more');
      await tap(tester, 'grid-seen-all');
      expect(cloud.named('grid_seen_set').single, {'p_table': 1, 'p_upto': 5});
      expect(key('grid-changed-${_rec(1)}'), findsNothing);
      await tap(tester, 'grid-more');
      expect(key('grid-seen-all'), findsNothing);
    });

    testWidgets('puts a dot on the table’s tab until it’s opened', (
      tester,
    ) async {
      final cloud = _Cloud()..news = {2};
      await pump(tester, cloud);
      expect(key('grid-news-2'), findsOneWidget);
      expect(key('grid-news-1'), findsNothing);
      await tap(tester, 'tables-item-2');
      expect(key('grid-news-2'), findsNothing);
    });

    testWidgets('nothing breaks on a server without any of it', (tester) async {
      final cloud = _Cloud();
      for (final name in ['grid_marks', 'grid_news', 'grid_comments']) {
        cloud.fail[name] = CloudException('needs_update');
      }
      await pump(tester, cloud);
      expect(find.text('Aria Holt'), findsWidgets);
      await tap(tester, 'grid-open-${_rec(0)}');
      await tap(tester, 'grid-record-comments');
      expect(find.text('Couldn’t read the comments'), findsOneWidget);
    });
  });

  testWidgets('a record is followed, and not any more', (tester) async {
    final cloud = _Cloud();
    await pump(tester, cloud);
    await tap(tester, 'grid-open-${_rec(0)}');
    await tap(tester, 'grid-record-follow');
    expect(cloud.follows, {_rec(0)});
    expect(find.textContaining('You follow this record.'), findsOneWidget);
    await tap(tester, 'grid-record-follow');
    expect(cloud.follows, isEmpty);
    // It didn't work: as it was, and said so.
    cloud.fail['grid_follow_set'] = Exception('offline');
    await tap(tester, 'grid-record-follow');
    expect(
      find.byTooltip('Follow: be told when this record changes'),
      findsOneWidget,
    );
    expect(find.textContaining('Couldn’t reach'), findsOneWidget);
  });

  group('who else is here', () {
    testWidgets('the cell someone changes is framed with their name, and the '
        'list goes to it', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud();
      cloud
        ..here = [
          cloud.person(2, 'Devon Lake', at: 2, field: 12, editing: true),
          cloud.person(3, 'Tori Banks'),
        ]
        ..busy = [
          {'table': 2, 'id': 5, 'name': 'Amina Reyes'},
        ];
      await pump(tester, cloud);
      final frame = key('grid-here-${_rec(2)}-2');
      expect(frame, findsOneWidget);
      expect(
        tester.getRect(frame),
        tester.getRect(key('grid-cell-${_rec(2)}-12')),
      );
      expect(find.text('Devon'), findsOneWidget);
      expect(find.text('Devon is editing'), findsOneWidget);
      // On the other table's tab.
      expect(key('grid-busy-2'), findsOneWidget);
      expect(key('grid-busy-1'), findsNothing);

      await tap(tester, 'grid-here');
      expect(find.text('Editing Notes · Cleo Marsh'), findsOneWidget);
      expect(find.text('Looking at this table'), findsOneWidget);
      await tap(tester, 'grid-here-person-2');
      final told = cloud.named('grid_here').last;
      expect((told['p_rec'], told['p_field']), (null, null));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final now = cloud.named('grid_here').last;
      expect((now['p_rec'], now['p_field']), (_rec(2), 12));

      // They leave: so does the frame, at the next look.
      cloud
        ..here = []
        ..busy = [];
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(frame, findsNothing);
      expect(key('grid-here'), findsNothing);
      expect(key('grid-busy-2'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the others are told which cell is being typed in, and that '
        'the page was left', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final cloud = _Cloud();
      final container = await pump(tester, cloud);
      Future<Map<String, Object?>> told() async {
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        return cloud.named('grid_here').last;
      }

      await tester.tap(key('grid-cell-${_rec(1)}-12'));
      await tester.pumpAndSettle();
      var last = await told();
      expect(
        (last['p_rec'], last['p_field'], last['p_editing']),
        (_rec(1), 12, false),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      last = await told();
      expect((last['p_rec'], last['p_editing']), (_rec(1), true));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      last = await told();
      expect(last['p_editing'], false);

      // The whole record, and back at the cell once it's closed.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      last = await told();
      expect((last['p_rec'], last['p_field']), (_rec(1), null));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      last = await told();
      expect((last['p_rec'], last['p_field']), (_rec(1), 12));

      await tap(tester, 'tables-item-2');
      expect(
        cloud
            .named('grid_here')
            .where((p) => p['p_leave'] == true)
            .single['p_table'],
        1,
      );
      expect(container.read(gridHereProvider(2)).people, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('what someone here saved is read within seconds; a server '
        'without this is asked once', (tester) async {
      final cloud = _Cloud();
      cloud.here = [cloud.person(2, 'Devon Lake')];
      await pump(tester, cloud);
      final reads = cloud.named('grid_read').length;
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(cloud.named('grid_read').length, reads);
      cloud.version++;
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(cloud.named('grid_read').length, reads + 1);

      cloud.fail['grid_here'] = CloudException('needs_update');
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('Devon is here'), findsNothing);
      final asked = cloud.named('grid_here').length;
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(cloud.named('grid_here').length, asked);
    });
  });

  testWidgets('a dot cleared while the marks were being read stays cleared', (
    tester,
  ) async {
    final cloud = _Cloud()..changed = {_rec(1)};
    final container = await pump(tester, cloud);
    final marks = container.read(gridMarksProvider(1).notifier);
    unawaited(marks.load());
    marks.seen(_rec(1));
    await marks.load();
    expect(container.read(gridMarksProvider(1)).changed, isEmpty);
    // Following it, the same.
    unawaited(marks.load());
    await marks.follow(_rec(1), true);
    expect(container.read(gridMarksProvider(1)).follows, {_rec(1)});
    // Something newer came with that read: asked again once it's cleared.
    cloud
      ..changed = {_rec(2)}
      ..version = 6;
    await marks.load();
    unawaited(marks.load());
    marks.seen(_rec(2));
    cloud.version = 7;
    await tester.pumpAndSettle();
    expect(container.read(gridMarksProvider(1)).changed, isEmpty);
    expect(container.read(gridMarksProvider(1)).upto, 7);
  });

  for (final (mode, size, text, ratio, brightness) in [
    ('desktop', const Size(1440, 900), 1.0, 1.0, Brightness.light),
    ('desktop-dark', const Size(1440, 900), 1.0, 1.0, Brightness.dark),
    ('tablet-portrait', const Size(720, 1152), 1.15, 1.0, Brightness.light),
    ('tablet-portrait-dark', const Size(720, 1152), 1.15, 1.0, Brightness.dark),
    ('phone', const Size(375, 812), 1.0, 1.0, Brightness.light),
    ('phone-dark', const Size(375, 812), 1.0, 1.0, Brightness.dark),
    ('hi-res', const Size(3000, 2000), 1.0, 2.0, Brightness.light),
  ]) {
    final phone = size.width < 600;

    // Everything fits at every size, and is there to press.
    Future<void> walk(
      WidgetTester tester,
      Future<void> Function(String name) shot,
    ) async {
      if (size.width > 1000) {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      }
      try {
        final now = DateTime.now();
        final cloud = _Cloud(records: 1230)
          ..changed = {_rec(0), _rec(2), _rec(5), _rec(11), _rec(1215)}
          ..news = {2}
          ..busy = [
            {'table': 2, 'id': 5, 'name': 'Amina Reyes'},
          ]
          ..say(
            0,
            'Tori Banks',
            'The college wrote back. They want the second page again.',
            user: 3,
            at: now.subtract(const Duration(days: 3)),
          )
          ..say(
            0,
            'Ellis Moran',
            'Sent it this morning, see https://example.com/letters/14. '
                '@devon can you check it arrived?',
            user: 1,
            at: now.subtract(const Duration(hours: 1)),
            edited: true,
          )
          ..say(0, 'Devon Lake', 'It did, thank you @ellis')
          ..say(2, 'Devon Lake', 'Hello')
          ..say(4, 'Devon Lake', 'Hello');
        cloud.here = [
          cloud.person(2, 'Devon Lake', at: 3, field: 12, editing: true),
          cloud.person(3, 'Tori Banks', at: 6, field: 11, editing: true),
          cloud.person(4, 'Jem Okoro', at: 8, field: 13),
        ];
        await pump(
          tester,
          cloud,
          size: size,
          text: text,
          ratio: ratio,
          brightness: brightness,
        );
        if (phone) {
          await shot('list');
          await tap(tester, 'tables-item-1');
        }
        expect(key('grid-changed-${_rec(0)}'), findsOneWidget);
        await shot('table');
        if (phone) {
          await tester.tap(find.text('Aria Holt').first);
          await tester.pumpAndSettle();
        } else {
          await tester.drag(
            key('grid-cell-${_rec(4)}-11'),
            const Offset(0, -500000),
            kind: PointerDeviceKind.touch,
          );
          await tester.pumpAndSettle();
          await shot('table-end');
          await tester.drag(
            key('grid-cell-${_rec(1229)}-11'),
            const Offset(0, 500000),
            kind: PointerDeviceKind.touch,
          );
          await tester.pumpAndSettle();
          await tap(tester, 'grid-open-${_rec(0)}');
        }
        await tap(tester, 'grid-record-follow');
        await shot('record');
        await tap(tester, 'grid-record-comments');
        await shot('comments');
        await tester.ensureVisible(key('grid-comment-edit-2'));
        await tester.pumpAndSettle();
        await tap(tester, 'grid-comment-edit-2');
        await tester.ensureVisible(key('grid-comment-edit-save'));
        await tester.pumpAndSettle();
        await shot('comment-edit');
        await tap(tester, 'grid-comment-edit-cancel');
        await tester.ensureVisible(key('grid-comment-field'));
        await tester.pumpAndSettle();
        await type(tester, 'grid-comment-field', 'Ask @');
        expect(key('grid-mention-tori').hitTestable(), findsOneWidget);
        await shot('mention');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }

    testWidgets(
      'fits at $mode',
      (tester) => walk(tester, (_) async {
        expect(tester.takeException(), isNull);
      }),
    );

    testWidgets(
      'pictures of comments at $mode',
      skip: !reviewCapture,
      (tester) => walk(
        tester,
        (name) => expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-social-$name.png'),
        ),
      ),
    );
  }
}
