import 'dart:async';
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/services/alert_sound.dart';
import 'package:client_tracker/services/app_links.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/screens/inbox/presence.dart';
import 'package:client_tracker/screens/settings/chat_storage_section.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/cloud_sync.dart';
import 'package:client_tracker/widgets/detail_pane.dart';
import 'package:client_tracker/widgets/emoji_sheet.dart';
import 'package:client_tracker/widgets/notification_card.dart';
import 'package:client_tracker/widgets/parts/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  /// The sounds played, by how loud.
  final heard = <double>[];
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
    heard.clear();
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
          alertPlayerProvider.overrideWithValue((
            sound, {
            double volume = 1,
            bool anyway = false,
          }) async {
            heard.add(volume);
            return true;
          }),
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
    final here = key(k).evaluate().isNotEmpty;
    await tester.ensureVisible(
      // One just past the edge of the list too.
      (here ? key(k) : find.byKey(ValueKey(k), skipOffstage: false)).first,
    );
    await tester.pumpAndSettle();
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
    // Each part under its heading.
    expect(key('inbox-part-Pinned'), findsOne);
    expect(
      top(tester, 'inbox-part-Pinned'),
      lessThan(top(tester, 'inbox-chat-1')),
    );
    expect(key('inbox-part-Earlier'), findsOne);
    // A task's conversation among them, by when something was last said.
    expect(
      top(tester, 'inbox-task-1'),
      allOf(
        greaterThan(top(tester, 'inbox-chat-1')),
        lessThan(top(tester, 'inbox-chat-2')),
      ),
    );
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
    expect(key('inbox-task-1'), findsNothing);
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

  testWidgets('Enter in the search opens the first one found', (tester) async {
    await pump(tester);
    await tester.enterText(key('inbox-search'), 'grace');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(key('chat-name')).data, 'Grace Otieno');
    expect(tester.takeException(), isNull);
  });

  testWidgets('messages that can’t be searched are said to be, not “nothing”', (
    tester,
  ) async {
    await pump(tester, with_: sampleInbox()..searchDown = true);
    await tester.enterText(key('inbox-search'), 'offer letter');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(key('inbox-not-searched'), findsOne);
    expect(find.text('Nothing found'), findsNothing);
    // Names are still found.
    await tester.enterText(key('inbox-search'), 'grace');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(key('inbox-chat-3'), findsOne);
    expect(key('inbox-not-searched'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only what’s unread, until it’s all been read', (tester) async {
    await pump(tester);
    expect(key('inbox-chat-2'), findsOne);
    await tap(tester, 'inbox-chat-2');
    await tap(tester, 'inbox-filter-unread');
    final list = ProviderScope.containerOf(tester.element(key('inbox-search')))
        .read(inboxListProvider)
        .value!;
    for (final c in list.chats) {
      if (c.archived || c.id == 2) continue;
      expect(
        key('inbox-chat-${c.id}'),
        c.isNew ? findsOne : findsNothing,
        reason: c.title(1),
      );
    }
    // The open one stays, though it's read.
    expect(key('inbox-chat-2'), findsOne);
    expect(key('inbox-archive'), findsNothing);
    await tap(tester, 'inbox-filter-all');
    expect(key('inbox-archive'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('from a chat to who it’s with', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-3');
    await tap(tester, 'chat-who');
    expect(key('person-profile'), findsOne);
    // Not back to the chat it was opened from.
    expect(key('person-profile-message'), findsNothing);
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

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(ClientTrackerApp)));

  /// Someone says something in [chat]; the online database rings.
  Future<void> hear(WidgetTester tester, int chat, int id, String body) async {
    (inbox.chats[chat]!['messages']! as List<Map<String, Object?>>).add(
      inbox.message(id, 2, body, 0),
    );
    inbox.chats[chat]!['upto'] = id - 1;
    container(tester).read(inboxRingProvider.notifier).ring();
    await tester.pumpAndSettle();
  }

  testWidgets('a message in the open chat is heard, softly; not when muted', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    expect(heard, isEmpty);
    await hear(tester, 2, 950, 'On my way');
    expect(find.text('On my way', findRichText: true), findsWidgets);
    expect(heard, [AlertSounds.frontVolume]);
    // Your own aren't.
    await say(tester, 'See you');
    expect(heard, hasLength(1));

    await pump(tester);
    await tap(tester, 'inbox-chat-4');
    await hear(tester, 4, 951, 'Chapati it is');
    expect(heard, isEmpty);
  });

  testWidgets('a notification opens the message, also one that isn’t in the '
      'copy kept here', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    await tap(tester, 'inbox-chat-1');
    // Said since: nothing rang.
    (inbox.chats[2]!['messages']! as List<Map<String, Object?>>).add(
      inbox.message(960, 2, 'The letter came', 0),
    );
    container(tester)
        .read(chatRequestProvider.notifier)
        .open(const ChatRequest(2, message: 960));
    await tester.pumpAndSettle();
    expect(find.text('The letter came', findRichText: true), findsWidgets);
    expect(find.textContaining('isn’t there'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('@ offers everyone, and says who isn’t in the chat', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    await tester.enterText(key('comment-field'), 'Ask @');
    await tester.pumpAndSettle();
    expect(key('mention-list'), findsOne);
    expect(key('mention-ellis'), findsOne);
    expect(key('mention-grace'), findsOne);
    expect(find.text('Not in this chat'), findsWidgets);
    await tap(tester, 'mention-ellis');
    expect(find.textContaining('@ellis', findRichText: true), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('who is writing shows under the chat’s name in the list', (
    tester,
  ) async {
    await pump(tester);
    expect(find.textContaining('typing'), findsNothing);
    inbox.writing[2] = [2];
    container(tester).read(inboxTypingRingProvider.notifier).ring();
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: key('inbox-chat-2'),
        matching: find.textContaining('typing'),
      ),
      findsOne,
    );
    inbox.writing.clear();
    container(tester).read(inboxTypingRingProvider.notifier).ring();
    await tester.pumpAndSettle();
    expect(find.textContaining('typing'), findsNothing);
  });

  testWidgets('the online database’s bell says someone writes, not only '
      'that something is new', (tester) async {
    // As it comes over the wire: the row's number tells which bell it is.
    expect(CloudChange.bell(const {'id': 2, 'at': 'x'}).typing, isTrue);
    expect(CloudChange.bell(const {'id': 1, 'at': 'x'}).typing, isFalse);
    expect(CloudChange.bell(const {}).typing, isFalse);
  });

  testWidgets('who was writing before the Inbox opened shows at once, on a '
      'task too', (tester) async {
    final busy = sampleInbox()
      ..writing[1] = [3, 4]
      ..writingTasks[1] = [2];
    await pump(tester, with_: busy);
    expect(find.text('Grace and Brian are typing…'), findsOne);
    expect(
      find.descendant(
        of: key('inbox-task-1'),
        matching: find.text('Ellis is typing…'),
      ),
      findsOne,
    );
  });

  testWidgets('in the open chat, dots where the next message will be; the '
      'list hears of it from there too', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    expect(key('chat-typing'), findsNothing);
    inbox.writing[2] = [2];
    // No bell: the open chat reads every few seconds.
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));
    expect(key('chat-typing'), findsOne);
    expect(
      find.descendant(of: key('inbox-chat-2'), matching: find.text('typing…')),
      findsOne,
    );
    inbox.writing.clear();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(key('chat-typing'), findsNothing);
  });

  testWidgets('what isn’t sent shows in the list as a draft', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    await tester.enterText(key('comment-field'), 'I’ll ask her');
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Draft:', findRichText: true), findsNothing);
    await tap(tester, 'inbox-chat-3');
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: key('inbox-chat-2'),
        matching: find.text('Draft: I’ll ask her', findRichText: true),
      ),
      findsOne,
    );
    await tap(tester, 'inbox-chat-2');
    await tap(tester, 'comment-send');
    await tap(tester, 'inbox-chat-3');
    expect(find.textContaining('Draft:', findRichText: true), findsNothing);
  });

  testWidgets('a group where one was named says so', (tester) async {
    await pump(tester, with_: sampleInbox()..named.add(1));
    expect(find.bySemanticsLabel(RegExp('You were named')), findsOne);
    await tap(tester, 'inbox-chat-1');
    expect(find.bySemanticsLabel(RegExp('You were named')), findsNothing);
  });

  testWidgets('any of the app’s emoji can be a reaction', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    await openMessageMenu(tester, 201);
    await tap(tester, 'react-201-more');
    await tap(tester, 'react-any-201-🎓');
    expect(inbox.last('inbox_react')['p_emoji'], '🎓');
    expect(key('reaction-201-🎓'), findsOne);
    // The online database takes exactly those.
    final sql = File('supabase/migrations/20270201090000_inbox_better.sql')
        .readAsStringSync();
    final from = sql.indexOf('function private.emoji_ok');
    final taken = RegExp("'([^']+)'").allMatches(
      sql.substring(sql.indexOf('array[', from), sql.indexOf(']', from)),
    );
    expect([for (final m in taken) m.group(1)], appEmoji);
  });

  testWidgets('who has seen a message in a group, and who hasn’t', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-1');
    await openMessageMenu(tester, 104);
    await tap(tester, 'chat-info-104');
    expect(key('message-info'), findsOne);
    expect(find.text('Seen'), findsOne);
    expect(find.text('Reached, not seen yet'), findsOne);
    expect(find.text('Not reached yet'), findsNothing);
    expect(key('seen-person-2'), findsOne);
    expect(key('seen-person-3'), findsOne);
    expect(key('seen-person-1'), findsNothing);
  });

  testWidgets('one tick, two, and two in colour, in the chat and in the list', (
    tester,
  ) async {
    await pump(tester);
    inbox.off.add(3);
    await tap(tester, 'inbox-chat-1');
    await say(tester, 'The fee letters are ready');
    final id =
        (inbox.chats[1]!['messages']! as List<Map<String, Object?>>).last['id'];
    Finder inRow(String k) =>
        find.descendant(of: key('inbox-chat-1'), matching: key(k));
    expect(key('tick-sent-$id'), findsOne);
    expect(inRow('ticks-sent'), findsOne);

    // Their app is on: the list follows the chat, at once.
    inbox.off.clear();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(key('tick-got-$id'), findsOne);
    expect(inRow('ticks-got'), findsOne);

    inbox.read.addAll([1, 2, 3, 4, 5]);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(key('tick-seen-$id'), findsOne);
    expect(inRow('ticks-seen'), findsOne);
  });

  test('a group’s ticks don’t wait for someone who has left the office', () {
    const people = [
      ChatPerson(id: 1, name: 'Amina'),
      ChatPerson(id: 2, name: 'Ellis', upto: 9),
      ChatPerson(id: 3, name: 'Grace', active: false),
    ];
    List<int> others(List<ChatPerson> all) => [
      for (final p in ChatPerson.others(all, 1)) p.id,
    ];
    expect(others(people), [2]);
    expect(others([people.first, people.last]), [3]);
    expect(people[1].got, 9, reason: 'seen: it reached them too');
  });

  testWidgets('words are found in one chat, and gone to', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    await tap(tester, 'chat-find');
    await tester.enterText(key('chat-find-search'), 'office');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(inbox.last('inbox_search')['p_chat'], 2);
    await tap(tester, 'chat-find-201');
    expect(key('chat-find-search'), findsNothing);
    expect(key('message-201'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a chat’s photos, files and links in one place', (tester) async {
    final busy = sampleInbox();
    Map<String, Object?> file(int id, String name, String mime) => {
      'id': id,
      'report_id': 6,
      'user_id': 2,
      'name': name,
      'mime': mime,
      'size': 2048,
      'created_at': FakeInbox.ago(50),
    };
    busy.add(
      6,
      people: [1, 2],
      messages: [
        busy.message(
          601,
          2,
          'Here they are',
          40,
          more: {
            'files': [
              file(71, 'Passport.jpg', 'image/jpeg'),
              file(72, 'Offer.pdf', 'application/pdf'),
            ],
          },
        ),
        busy.message(602, 2, 'See https://example.com/rules', 30),
      ],
    );
    await pump(tester, with_: busy);
    await tap(tester, 'inbox-chat-6');
    await tap(tester, 'chat-things');
    expect(key('thing-photo-71'), findsOne);
    await tap(tester, 'things-files');
    expect(key('thing-file-72'), findsOne);
    await tap(tester, 'things-links');
    expect(find.textContaining('example.com'), findsWidgets);
    await tap(tester, 'thing-go-602');
    expect(key('things-window'), findsNothing);
    expect(key('message-602'), findsOne);
  });

  testWidgets('further up, new messages are counted and nothing jumps', (
    tester,
  ) async {
    final busy = sampleInbox();
    busy.add(
      6,
      people: [1, 2],
      messages: [
        for (var i = 0; i < 40; i++)
          busy.message(600 + i, 2, 'Line $i of a long talk', 200 - i),
      ],
    );
    await pump(tester, with_: busy);
    await tap(tester, 'inbox-chat-6');
    expect(key('chat-to-end'), findsNothing);
    await tester.drag(key('chat-list'), const Offset(0, 700));
    await tester.pump(const Duration(milliseconds: 100));
    // The day of what's on top, while it moves.
    expect(
      find.byWidgetPredicate(
        (w) => w.key is ValueKey && '${w.key}'.contains('chat-day-'),
      ),
      findsWidgets,
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(key('chat-to-end'), findsOne);
    final reading = find.byWidgetPredicate(
      (w) => w.key is ValueKey && '${w.key}'.contains('message-61'),
    );
    final at = tester.getTopLeft(reading.first).dy;
    for (final id in [700, 701]) {
      (busy.chats[6]!['messages']! as List).add(
        busy.message(id, 2, 'One more', 0),
      );
    }
    container(tester).read(inboxRingProvider.notifier).ring();
    await tester.pumpAndSettle();
    expect(key('chat-below-2'), findsOne);
    expect(tester.getTopLeft(reading.first).dy, closeTo(at, 2));
    await tap(tester, 'chat-to-end');
    expect(key('chat-to-end'), findsNothing);
    expect(key('message-701'), findsOne);
  });

  testWidgets('with a finger, a message drawn to the side is answered', (
    tester,
  ) async {
    await pump(tester, size: const Size(390, 844));
    await tap(tester, 'inbox-chat-2');
    await tester.drag(key('message-201'), const Offset(30, 0));
    await tester.pumpAndSettle();
    expect(key('reply-box'), findsNothing);
    await tester.drag(key('message-201'), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(key('reply-box'), findsOne);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Up in an empty box changes one’s last message', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    await tester.tap(key('comment-field'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(key('chat-editing'), findsOne);
    expect(find.text('Yes, until five'), findsWidgets);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('with less motion asked for, everything is there at once', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    await say(tester, 'On my way');
    expect(find.text('On my way', findRichText: true), findsWidgets);
    inbox.writing[2] = [2];
    container(tester).read(inboxTypingRingProvider.notifier).ring();
    await tester.pump();
    await tester.pump();
    expect(key('chat-typing'), findsOne);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one window to share from: a payment is found and sent', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    await tap(tester, 'chat-attach');
    for (final gone in [
      'chat-share-student',
      'chat-share-client',
      'chat-share-table',
    ]) {
      expect(key(gone), findsNothing);
    }
    await tap(tester, 'chat-share-task');
    for (final tab in ['task', 'revenue', 'news', 'page']) {
      expect(key('share-tab-$tab'), findsOne);
    }
    await tap(tester, 'share-tab-revenue');
    final payments = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('share-payment-'),
    );
    expect(payments, findsWidgets);
    final id = (tester.widget(payments.first).key! as ValueKey<String>).value
        .substring('share-payment-'.length);
    await tester.tap(payments.first);
    await tester.pumpAndSettle();
    expect(key('chat-sharing'), findsOne);
    await tap(tester, 'comment-send');
    expect(inbox.last('inbox_send')['p_card'], 'sahub://payment/$id');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a notification’s card: opens it, or marks it as read', (
    tester,
  ) async {
    await pump(tester);
    var opened = 0, read = 0;
    void show() =>
        ScaffoldMessenger.of(tester.element(key('inbox-list'))).showSnackBar(
          SnackBar(
            content: NotificationNotice(
              text: 'Ellis Ndegwa',
              detail: 'Are you in the office today?',
              who: 'Ellis Ndegwa',
              place: 'Inbox',
              onOpen: () => opened++,
              onRead: () => read++,
            ),
          ),
        );
    show();
    await tester.pumpAndSettle();
    expect(key('notification-card'), findsOne);
    await tap(tester, 'notification-read');
    expect((opened, read), (0, 1));
    expect(key('notification-card'), findsNothing);
    show();
    await tester.pumpAndSettle();
    await tap(tester, 'notification-card');
    expect((opened, read), (1, 1));
    expect(key('notification-card'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone’s keyboard: the chat is laid out once, over it', (
    tester,
  ) async {
    await pump(tester, size: const Size(375, 812));
    await tap(tester, 'inbox-chat-2');
    final before = tester.getBottomLeft(key('comment-field')).dy;
    for (final up in [80.0, 180.0, 300.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: up);
      await tester.pump(const Duration(milliseconds: 16));
      // Moved along with it at once.
      expect(
        tester.getBottomLeft(key('comment-field')).dy,
        closeTo(before - up, 40),
      );
    }
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(key('comment-field')).dy, lessThan(812 - 300));
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(key('comment-field')).dy, closeTo(before, .5));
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

  test('a link opens a payment', () {
    final link = AppLink.parse(AppLink.payment(12).url)!;
    expect((link.kind, link.id), (LinkKind.payment, '12'));
    expect(AppLink.parse('sahub://payment/x'), isNull);
  });

  testWidgets('a poll: asked, voted in, and the vote taken back', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-1');
    await tap(tester, 'chat-attach');
    await tap(tester, 'chat-attach-poll');
    // A question and two answers are needed.
    await tap(tester, 'poll-send');
    expect(find.text('Write what you want to ask.'), findsOne);
    await tester.enterText(key('poll-question'), 'When do we meet?');
    await tester.enterText(key('poll-answer-0'), 'Monday');
    await tester.enterText(key('poll-answer-1'), 'monday');
    await tap(tester, 'poll-send');
    expect(find.text('“monday” is there twice.'), findsOne);
    await tester.enterText(key('poll-answer-1'), 'Friday');
    await tap(tester, 'poll-send');
    expect(inbox.last('inbox_poll_ask')['p_options'], ['Monday', 'Friday']);
    expect(key('poll-maker'), findsNothing);
    expect(find.text('When do we meet?'), findsWidgets);
    await tap(tester, 'poll-option-1');
    expect(inbox.last('inbox_vote')['p_choices'], [1]);
    expect(find.text('1 person voted · See who'), findsOne);
    // One answer: the other takes its place.
    await tap(tester, 'poll-option-0');
    expect(inbox.last('inbox_vote')['p_choices'], [0]);
    await tap(tester, 'poll-votes');
    expect(key('poll-votes-window'), findsOne);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, 'poll-option-0');
    expect(inbox.last('inbox_vote')['p_choices'], isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a poll that ends, keeps votes secret and takes answers', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-1');
    await tap(tester, 'chat-attach');
    await tap(tester, 'chat-attach-poll');
    await tester.enterText(key('poll-question'), 'Shall we?');
    // Ready answers, and there's always room for one more.
    await tap(tester, 'poll-yes-no');
    expect(key('poll-answer-2'), findsOne);
    expect(key('poll-yes-no'), findsNothing);
    await tap(tester, 'poll-open');
    await tap(tester, 'poll-hidden');
    expect(find.textContaining('nobody is told who'), findsOne);
    await tap(tester, 'poll-end');
    await tap(tester, 'time-ahead-0');
    await tap(tester, 'poll-send');
    final sent = inbox.last('inbox_poll_ask');
    expect(sent['p_options'], ['Yes', 'No']);
    expect((sent['p_hidden'], sent['p_open']), (true, true));
    expect(DateTime.parse('${sent['p_ends']}').isAfter(DateTime.now()), isTrue);
    expect(find.textContaining('Choose one · Ends '), findsOne);
    expect(find.text('Votes are secret'), findsOne);
    await tap(tester, 'poll-option-0');
    // Who voted isn't there to be seen.
    expect(find.text('1 person voted'), findsOne);
    await tap(tester, 'poll-votes');
    expect(key('poll-votes-window'), findsNothing);
    await tap(tester, 'poll-add-answer');
    await tap(tester, 'poll-add-send');
    expect(find.text('Write the answer.'), findsOne);
    await tester.enterText(key('poll-add-text'), 'Maybe');
    await tap(tester, 'poll-add-send');
    expect(inbox.last('inbox_poll_add')['p_text'], 'Maybe');
    expect(key('poll-option-2'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a vote runs the bar to its new length, and shows who waits', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-1');
    await tap(tester, 'chat-attach');
    await tap(tester, 'chat-attach-poll');
    await tester.enterText(key('poll-question'), 'When?');
    await tester.enterText(key('poll-answer-0'), 'Monday');
    await tester.enterText(key('poll-answer-1'), 'Friday');
    await tap(tester, 'poll-send');
    double bar() => tester
        .widget<FilledBar>(
          find.descendant(
            of: key('poll-option-0'),
            matching: find.byType(FilledBar),
          ),
        )
        .share;
    expect(bar(), 0);
    await tester.tap(key('poll-option-0'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(bar(), inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(bar(), 1);
    await tap(tester, 'poll-votes');
    expect(find.text('100%'), findsOne);
    expect(find.text('Not voted yet'), findsOne);
    expect(tester.takeException(), isNull);
  });

  test('a poll ends by itself', () {
    final now = DateTime(2027, 1, 4, 12);
    ChatPoll until(DateTime? at) => ChatPoll(options: const [], ends: at);
    expect(until(null).over(now), isFalse);
    expect(until(now.add(const Duration(seconds: 1))).over(now), isFalse);
    expect(until(now).over(now), isTrue);
  });

  testWidgets('sent later: it waits, and can go now', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    // Nothing written yet.
    await tap(tester, 'chat-attach');
    await tap(tester, 'chat-attach-later');
    expect(
      find.text('Write the message first, then choose when it goes.'),
      findsOne,
    );
    await tester.enterText(key('comment-field'), 'Good morning!');
    await tester.pumpAndSettle();
    await tap(tester, 'chat-attach');
    await tap(tester, 'chat-attach-later');
    await tap(tester, 'time-ahead-0');
    expect(inbox.last('inbox_later_add')['p_body'], 'Good morning!');
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller!.text,
      isEmpty,
    );
    await tap(tester, 'chat-later');
    expect(key('later-window'), findsOne);
    final id = inbox.later.single['id'];
    await tap(tester, 'later-more-$id');
    await tap(tester, 'later-now-$id');
    expect(inbox.last('inbox_later_change')['p_what'], 'now');
    expect(find.text('Nothing waits here'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('words typed while the last ones go for later stay', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-2');
    await tester.enterText(key('comment-field'), 'Good morning!');
    await tester.pumpAndSettle();
    await tap(tester, 'chat-attach');
    await tap(tester, 'chat-attach-later');
    inbox.slow = Completer<void>();
    await tester.tap(key('time-ahead-0'));
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(key('comment-field'), 'Good morning! And this');
    await tester.pump();
    inbox.slow!.complete();
    await tester.pumpAndSettle();
    expect(inbox.last('inbox_later_add')['p_body'], 'Good morning!');
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller!.text,
      'And this',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a message kept at the top, and starred to find later', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-1');
    await openMessageMenu(tester, 107);
    await tap(tester, 'chat-top-107');
    expect(key('chat-top'), findsOne);
    await tap(tester, 'chat-top-off');
    expect(key('chat-top'), findsNothing);
    await openMessageMenu(tester, 107);
    await tap(tester, 'chat-star-107');
    await tap(tester, 'inbox-more');
    await tap(tester, 'inbox-starred');
    expect(key('starred-107'), findsOne);
    await tap(tester, 'starred-off-107');
    expect(find.text('No starred messages'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('several messages chosen: deleted together', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-1');
    await openMessageMenu(tester, 102);
    await tap(tester, 'chat-select-102');
    expect(key('chat-chosen-bar'), findsOne);
    await tap(tester, 'chat-pick-104');
    await tap(tester, 'chosen-delete');
    await tap(tester, 'chat-delete-go');
    expect(inbox.last('inbox_delete_many')['p_messages'], [102, 104]);
    expect(key('chat-chosen-bar'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a status: chosen, seen by the others, and taken off', (
    tester,
  ) async {
    final with_ = sampleInbox()
      ..status[2] = {'text': 'With a client', 'until': null}
      ..seenAt[2] = FakeInbox.ago(0);
    await pump(tester, with_: with_);
    expect(find.textContaining('With a client', findRichText: true), findsOne);
    await tap(tester, 'inbox-chat-2');
    expect(
      tester.widget<Text>(key('chat-people')).data,
      'Online · With a client',
    );
    await tap(tester, 'inbox-more');
    await tap(tester, 'inbox-status');
    await tap(tester, 'status-often-1');
    await tap(tester, 'status-until-hour');
    await tap(tester, 'status-seen');
    await tap(tester, 'status-save');
    final sent = inbox.last('inbox_presence_set');
    expect(sent['p_status'], 'In a meeting');
    expect(sent['p_until'], isNotNull);
    expect(sent['p_hide_seen'], isTrue);
    expect(key('status-window'), findsNothing);
    await tap(tester, 'inbox-more');
    await tap(tester, 'inbox-status');
    await tap(tester, 'status-clear');
    expect(inbox.last('inbox_presence_set')['p_status'], '');
    expect(tester.takeException(), isNull);
  });

  testWidgets('announcements: opened by an admin, nobody leaves them', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'inbox-more');
    await tap(tester, 'inbox-announce');
    expect(tester.widget<Text>(key('chat-name')).data, 'Announcements');
    await tap(tester, 'chat-more');
    expect(key('chat-find'), findsOne);
    expect(key('chat-leave'), findsNothing);
    expect(key('chat-group'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('what a group is for', (tester) async {
    await pump(tester);
    await tap(tester, 'inbox-chat-1');
    await tap(tester, 'chat-who');
    await tap(tester, 'group-describe');
    await tester.enterText(key('about-text'), 'The February intake');
    await tap(tester, 'about-save');
    expect(inbox.last('inbox_group_look')['p_about'], 'The February intake');
    expect(find.text('The February intake'), findsOne);
    expect(tester.takeException(), isNull);
  });

  test('when someone was last here, and until when they’re busy', () {
    final now = DateTime(2027, 1, 1, 14, 30);
    expect(seenWords(DateTime(2027, 1, 1, 14, 29), now), 'Online');
    expect(
      seenWords(DateTime(2027, 1, 1, 9, 5), now),
      'Last seen today at 09:05',
    );
    expect(
      seenWords(DateTime(2026, 12, 31, 17), now),
      'Last seen yesterday at 17:00',
    );
    expect(
      seenWords(DateTime(2026, 12, 24, 17), now),
      'Last seen 24 December 2026 at 17:00',
    );
    expect(
      statusWords(
        PersonStatus('With a client', until: DateTime(2027, 1, 1, 15)),
        now,
      ),
      'With a client until 15:00',
    );
    expect(
      statusWords(PersonStatus('Away', until: DateTime(2027, 1, 4, 8)), now),
      'Away until 4 January',
    );
  });

  testWidgets('room for chat files: old ones are cleared after asking', (
    tester,
  ) async {
    await pump(tester);
    // The app goes first: a scope can't change what it overrides.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          inboxServiceProvider.overrideWith((ref) => InboxService(inbox.call)),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(
            body: SingleChildScrollView(child: ChatStorageSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(key('chat-storage-full'), findsOne);
    expect(key('chat-storage-old-12'), findsNothing);
    expect(find.textContaining('1204 files from chats, tasks'), findsOne);
    expect(find.textContaining('3.2 GB'), findsOne);
    expect(key('chat-storage-stopped'), findsOne);
    await tap(tester, 'chat-storage-clear-6');
    expect(inbox.calls.where((c) => c.$1 == 'inbox_storage_clear'), isEmpty);
    await tester.tap(find.text('Clear 95 files'));
    await tester.pumpAndSettle();
    expect(inbox.last('inbox_storage_clear')['p_months'], 6);
    expect(key('chat-storage-full'), findsNothing);
    expect(key('chat-storage-done'), findsOne);
    expect(tester.takeException(), isNull);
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
      await pump(
        tester,
        size: size,
        ratio: ratio,
        brightness: brightness,
        with_: sampleInbox()
          ..status[2] = {'text': 'With a client', 'until': null}
          ..seenAt[2] = FakeInbox.ago(0),
      );
      // The wallpaper is drawn beside the page.
      Future<void> drawn() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();
      }

      await drawn();
      await shot('list');
      await tap(tester, 'inbox-filter-unread');
      await shot('unread');
      await tap(tester, 'inbox-filter-all');
      await tap(tester, 'inbox-more');
      await tap(tester, 'inbox-status');
      await tap(tester, 'status-often-0');
      await tap(tester, 'status-until-hour');
      await shot('status');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'inbox-chat-1');
      await drawn();
      await shot('chat');
      await tap(tester, 'chat-attach');
      await tap(tester, 'chat-attach-poll');
      await tester.enterText(key('poll-question'), 'When do we meet?');
      await tester.enterText(key('poll-answer-0'), 'Monday at nine');
      await tester.enterText(key('poll-answer-1'), 'Friday after lunch');
      await tester.pumpAndSettle();
      await shot('poll-new');
      await tap(tester, 'poll-send');
      inbox.voteAs({2: 0, 3: 1, 4: 0});
      await tap(tester, 'poll-option-0');
      await shot('poll-card');
      await tap(tester, 'poll-votes');
      await shot('poll-votes');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await openMessageMenu(tester, 104);
      await tap(tester, 'chat-top-104');
      await openMessageMenu(tester, 107);
      await tap(tester, 'chat-star-107');
      await tester.enterText(key('comment-field'), 'Good morning!');
      await tester.pumpAndSettle();
      await tap(tester, 'chat-attach');
      await tap(tester, 'chat-attach-later');
      await shot('later-when');
      await tap(tester, 'time-ahead-0');
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await shot('poll');
      await tap(tester, 'chat-later');
      await shot('later');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await openMessageMenu(tester, 104);
      await tap(tester, 'chat-select-104');
      await shot('select');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      inbox.writing[1] = [2];
      inbox.writingTasks[1] = [2];
      container(tester).read(inboxTypingRingProvider.notifier).ring();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 500));
      await shot('typing');
      inbox.writing.clear();
      inbox.writingTasks.clear();
      container(tester).read(inboxTypingRingProvider.notifier).ring();
      // Seen by one, reached another, not yet the third.
      inbox.off.add(4);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await openMessageMenu(tester, 104);
      await shot('menu');
      await tap(tester, 'chat-info-104');
      await shot('seen-by');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      if (key('chat-to-end').evaluate().isNotEmpty) {
        await tap(tester, 'chat-to-end');
      }
      await openMessageMenu(tester, 107);
      await tap(tester, 'react-107-more');
      await shot('all-emoji');
      await tap(tester, 'react-any-107-🎓');
      await shot('reaction');
      // (Beside the list it's a button of its own.)
      if (key('chat-things').evaluate().isEmpty) {
        await tap(tester, 'chat-more');
      }
      await tap(tester, 'chat-things');
      await shot('things');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'chat-attach');
      await shot('share');
      await tap(tester, 'chat-share-task');
      await shot('share-task');
      await tap(tester, 'share-tab-revenue');
      await shot('share-revenue');
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      if (key('share-dialog').evaluate().isNotEmpty) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      await tester.enterText(key('comment-field'), 'Ask @');
      await tester.pumpAndSettle();
      await shot('mention');
      await tester.enterText(key('comment-field'), '');
      await tester.pumpAndSettle();
      ScaffoldMessenger.of(tester.element(key('comment-field'))).showSnackBar(
        SnackBar(
          content: NotificationNotice(
            text: 'Ellis Ndegwa in Admissions',
            detail:
                'The offer letter is here. Can you check the dates before we '
                'send it on?',
            who: 'Ellis Ndegwa',
            place: 'Inbox',
            openLabel: 'Reply',
            onOpen: () {},
            onRead: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await shot('notification');
      await tester.pump(const Duration(seconds: 20));
      await tester.pumpAndSettle();
      await tap(tester, 'chat-who');
      await shot('group');
      // Settings, Data: the room its files take.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            inboxServiceProvider.overrideWith(
              (ref) => InboxService(inbox.call),
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(brightness),
            home: const Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: ChatStorageSection(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await shot('storage');
    });
  }
}
