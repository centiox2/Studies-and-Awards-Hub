import 'dart:async';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/services/app_links.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/detail_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'chat_fake.dart' show openMessageMenu;
import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;
import 'inbox_fake.dart';
import 'test_helpers.dart';

class _Me extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 1,
    username: 'amina',
    fullName: 'Amina Wanjiku',
    role: UserRole.admin,
  );
}

void main() {
  late FakeInbox inbox;
  setUpAll(loadShotFonts);

  Finder key(String k) => find.byKey(ValueKey(k));

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    double ratio = 1,
    Brightness brightness = Brightness.light,
    FakeInbox? with_,
    bool tasksDown = false,
  }) async {
    inbox = with_ ?? sampleInbox();
    SharedPreferences.setMockInitialValues({
      'themeMode':
          (brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light)
              .index,
    });
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    seedSampleData(db);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          currentUserProvider.overrideWith(_Me.new),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.inbox)),
          accountsEnabledProvider.overrideWithValue(true),
          reportViewProvider.overrideWithValue(sampleReportsStart()),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              if (tasksDown && name == 'report_list') {
                throw TimeoutException('no answer');
              }
              return sampleReportCalls(name, p);
            }),
          ),
          inboxServiceProvider.overrideWith(
            (ref) => InboxService(
              inbox.call,
              onChanged: () => ref.read(inboxChangedProvider.notifier).bump(),
            ),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k).first);
    await tester.tap(key(k).first);
    await tester.pumpAndSettle();
  }

  Future<void> say(WidgetTester tester, String words) async {
    await tester.enterText(key('comment-field'), words);
    await tester.pump();
    await tap(tester, 'comment-send');
  }

  double top(WidgetTester tester, String k) => tester.getTopLeft(key(k)).dy;

  testWidgets('the list: kept at the top, put away, and by kind', (
    tester,
  ) async {
    await pump(tester);
    expect(key('inbox-nothing-open'), findsOne);
    expect(top(tester, 'inbox-chat-1'), lessThan(top(tester, 'inbox-chat-2')));
    expect(key('inbox-chat-5'), findsNothing);
    expect(key('inbox-task-1'), findsNothing);
    expect(find.text('Ellis: Thanks! I’ll tell my students today.'), findsOne);
    expect(find.text('Yes, until five'), findsOne);

    await tap(tester, 'inbox-filter-people');
    expect(key('inbox-chat-1'), findsNothing);
    expect(key('inbox-chat-3'), findsOne);
    await tap(tester, 'inbox-filter-groups');
    expect(key('inbox-chat-1'), findsOne);
    expect(key('inbox-chat-3'), findsNothing);
    await tap(tester, 'inbox-filter-tasks');
    expect(key('inbox-task-1'), findsOne);
    expect(key('inbox-chat-1'), findsNothing);

    await tap(tester, 'inbox-filter-all');
    await tap(tester, 'inbox-archive');
    expect(key('inbox-chat-5'), findsOne);
    expect(key('inbox-chat-1'), findsNothing);
    await tap(tester, 'inbox-archive-back');
    expect(key('inbox-chat-1'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a chat opens beside the list, is read, and answered', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-3');
    expect(find.text('Only the two of you can open this'), findsOne);
    expect(
      find.textContaining('new offer letter', findRichText: true),
      findsWidgets,
    );
    expect(inbox.last('inbox_chat')['p_chat'], 3);
    expect(inbox.chats[3]!['upto'], 301);
    await say(tester, 'Of course');
    expect(inbox.last('inbox_send')['p_body'], 'Of course');
    expect(find.text('Of course'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  test('why the Inbox can’t be read is said in its own words', () {
    expect(
      describeInboxError(TimeoutException('no answer')),
      allOf(contains('internet'), isNot(contains('Tasks'))),
    );
    expect(
      describeInboxError(CloudException('inbox_closed')),
      contains('Tell an admin'),
    );
  });

  testWidgets('sent on to a chat, also when the tasks can’t be read', (
    tester,
  ) async {
    await pump(tester, tasksDown: true);
    await tap(tester, 'inbox-chat-3');
    await openMessageMenu(tester, 301);
    await tap(tester, 'chat-forward-301');
    expect(key('forward-dialog'), findsOne);
    // Not to the chat it's in.
    expect(key('forward-chat-3'), findsNothing);
    expect(key('forward-chat-2'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('what’s shared shows as a card', (tester) async {
    await pump(tester, size: const Size(1440, 2400));
    await tap(tester, 'inbox-chat-1');
    for (final id in [101, 103, 104, 106]) {
      expect(key('shared-$id'), findsOne, reason: '$id');
    }
    expect(find.text('Devon Achieng'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('found by a name, and by the words of a message', (tester) async {
    await pump(tester);
    await tester.enterText(key('inbox-search'), 'offer letter');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(key('inbox-chat-1'), findsNothing);
    await tap(tester, 'inbox-found-301');
    expect(key('chat-name'), findsOne);
    expect(tester.widget<Text>(key('chat-name')).data, 'Grace Otieno');
    await tester.enterText(key('inbox-search'), 'lunch');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(key('inbox-chat-4'), findsOne);
    // Archived ones are found too.
    await tester.enterText(key('inbox-search'), 'brian');
    await tester.pumpAndSettle();
    expect(key('inbox-chat-5'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one’s own: at the top, muted, unread', (tester) async {
    await pump(tester);
    Future<void> menu(int id, String what) async {
      await tester.longPress(key('inbox-chat-$id'));
      await tester.pumpAndSettle();
      await tap(tester, 'chat-row-$what');
    }

    await menu(2, 'unread');
    expect(inbox.last('inbox_mine'), containsPair('p_marked', true));
    await menu(2, 'mute');
    expect(inbox.chats[2]!['muted'], isTrue);
    await menu(4, 'pin');
    expect(top(tester, 'inbox-chat-4'), lessThan(top(tester, 'inbox-chat-2')));
    await menu(2, 'archive');
    expect(key('inbox-chat-2'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new chat with a colleague', (tester) async {
    await pump(tester, with_: FakeInbox());
    expect(find.text('No chats yet'), findsOne);
    await tap(tester, 'inbox-empty-new');
    expect(key('people-group'), findsOne);
    await tap(tester, 'people-5');
    expect(inbox.last('inbox_direct')['p_user'], 5);
    expect(tester.widget<Text>(key('chat-name')).data, 'Tori Mwangi');
    await say(tester, 'Welcome!');
    expect(key('inbox-chat-900'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a group: made, changed by its manager, and left', (
    tester,
  ) async {
    await pump(tester, with_: FakeInbox());
    await tap(tester, 'inbox-empty-new');
    await tap(tester, 'people-group');
    await tap(tester, 'people-2');
    await tap(tester, 'people-3');
    await tap(tester, 'people-send');
    // A name is needed.
    await tap(tester, 'group-save');
    expect(find.text('Give the group a name.'), findsOne);
    await tester.enterText(key('group-name'), 'Visa team');
    await tap(tester, 'group-save');
    expect(inbox.last('inbox_group')['p_users'], [2, 3]);
    expect(tester.widget<Text>(key('chat-name')).data, 'Visa team');

    await tap(tester, 'chat-who');
    expect(key('group-window'), findsOne);
    await tap(tester, 'group-more-2');
    await tap(tester, 'group-manager-2');
    expect(inbox.last('inbox_group_change')['p_what'], 'manager');
    expect(find.text('Manager'), findsNWidgets(2));
    await tap(tester, 'group-add');
    expect(key('people-2'), findsNothing);
    await tap(tester, 'people-4');
    await tap(tester, 'people-send');
    expect(key('group-person-4'), findsOne);
    await tap(tester, 'group-more-3');
    await tap(tester, 'group-remove-3');
    expect(key('group-person-3'), findsNothing);

    await tap(tester, 'group-leave');
    await tester.tap(find.text('Leave the group').last);
    await tester.pumpAndSettle();
    expect(inbox.last('inbox_group_change')['p_what'], 'leave');
    expect(key('inbox-nothing-open'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only its managers change a group', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-4');
    await tap(tester, 'chat-who');
    expect(key('group-add'), findsNothing);
    expect(key('group-rename'), findsNothing);
    expect(key('group-leave'), findsOne);
    await tap(tester, 'group-more-5');
    expect(key('group-write-5'), findsOne);
    expect(key('group-remove-5'), findsNothing);
  });

  testWidgets('taken out of a group: nothing of it stays', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-4');
    expect(
      find.textContaining('Pilau or chapati', findRichText: true),
      findsWidgets,
    );
    (inbox.chats[4]!['people']! as List<int>).remove(1);
    // Typing is said to the others, which is already refused.
    await tester.enterText(key('comment-field'), 'Pilau');
    await tester.pumpAndSettle();
    expect(key('chat-gone'), findsOne);
    expect(key('comment-field'), findsNothing);
    expect(find.textContaining('chapati'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a page is put with a message', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    await tap(tester, 'chat-attach');
    await tap(tester, 'chat-share-page');
    await tap(tester, 'share-revenue');
    expect(key('chat-sharing'), findsOne);
    await tap(tester, 'comment-send');
    expect(inbox.last('inbox_send')['p_card'], startsWith('sahub://'));
    expect(key('chat-sharing'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone: the chat is a page of its own, and goes back', (
    tester,
  ) async {
    await pump(tester, size: const Size(375, 812));
    expect(key('inbox-new'), findsOne);
    await tap(tester, 'inbox-chat-2');
    expect(key('chat-name'), findsOne);
    expect(key('comment-field'), findsOne);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(key('chat-name'), findsNothing);
    expect(key('inbox-chat-2'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tablet held upright: one at a time', (tester) async {
    await pump(tester, size: const Size(720, 1152));
    await tap(tester, 'inbox-chat-2');
    expect(key('inbox-chat-2'), findsNothing);
    await tap(tester, 'chat-back');
    expect(key('inbox-chat-2'), findsOne);
    expect(tester.takeException(), isNull);
  });

  test('a link opens a chat, at a message', () {
    final link = AppLink.parse(AppLink.chat(7, 31).url)!;
    expect(link.kind, LinkKind.chat);
    expect(AppLink.chat(7, 31).url, 'sahub://chat/7/31');
  });

  test('problems are said in plain words', () {
    for (final code in ['unknown_chat', 'last_manager', 'inbox_full']) {
      expect(describeInboxError(CloudException(code)), isNot(contains('_')));
    }
    expect(leftChat(CloudException('unknown_chat')), isTrue);
    expect(leftChat(StateError('x')), isFalse);
  });

  // UI_REVIEW_CAPTURE=1: the Inbox as it is on each screen.
  for (final (mode, size, scale, ratio, brightness) in shotModes) {
    testWidgets('pictures: $mode', skip: !captureShots, (tester) async {
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-inbox-$name.png'),
      );
      // Phones and tablets are used with a finger, as main() says there.
      TouchScreen.enabled = const {
        'phone',
        'tablet-portrait-dark',
      }.contains(mode);
      addTearDown(() => TouchScreen.enabled = false);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, size: size, ratio: ratio, brightness: brightness);
      await shot('list');
      await tap(tester, 'inbox-chat-1');
      await shot('chat');
      await tap(tester, 'chat-attach');
      await shot('share');
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await tap(tester, 'chat-who');
      await shot('group');
    });
  }
}
