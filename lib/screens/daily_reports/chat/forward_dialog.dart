import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/daily_reports_service.dart';
import '../../../services/inbox_service.dart';
import '../../../state/app_state.dart';
import '../../../state/mobile_navigation.dart';
import '../../inbox/chat_face.dart';
import '../../inbox/pick_things.dart';
import '../report_editor.dart' show reportSnack;

/// The most conversations a message is sent on to at once.
const maxForward = 5;

/// A conversation picked from the list. Nobody has written to [person] yet:
/// their chat is made when it's needed.
typedef _Talk = ({int? chat, int? person, int? task, String name});

typedef PickedTalks = ({List<int> chats, List<int> tasks, List<String> names});

/// Asks which chats and tasks to send a message on to. Null: cancelled.
Future<PickedTalks?> pickForward(
  BuildContext context, {
  int? exceptTask,
  int? exceptChat,
}) async {
  final picked = await _pickTalks(
    context,
    title: 'Forward to',
    most: maxForward,
    exceptTask: exceptTask,
    exceptChat: exceptChat,
    tasks: true,
  );
  if (picked == null || !context.mounted) return null;
  final chats = await _chatsOf(context, picked);
  if (chats == null) return null;
  return (
    chats: chats,
    tasks: [for (final t in picked) ?t.task],
    names: [for (final t in picked) t.name],
  );
}

/// Asks for one chat. Null: cancelled.
Future<({int id, String name})?> pickChat(
  BuildContext context, {
  required String title,
}) async {
  final picked = await _pickTalks(context, title: title);
  if (picked == null || !context.mounted) return null;
  final id = (await _chatsOf(context, picked))?.firstOrNull;
  return id == null ? null : (id: id, name: picked.single.name);
}

/// Asks for one task: one there is (`task`), or a new one (null in it,
/// unless [existing]: only open ones, and not [except]). Null: cancelled.
Future<({ActivityReport? task})?> pickTask(
  BuildContext context, {
  required String title,
  bool existing = false,
  int? except,
}) async {
  final service = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(dailyReportsProvider);
  final picked = await pickThings<({ActivityReport? task})>(
    context,
    title: title,
    hint: 'Search tasks',
    keys: 'pick-task',
    describe: describeReportError,
    first: existing
        ? null
        : const PickRow(
            (task: null),
            id: 'new',
            title: 'New task',
            second: 'Write it now; what was shared goes with it',
            leading: ChatFace.task(size: 32),
          ),
    load: (words) async => [
      (
        'Tasks',
        [
          for (final t in await service.list(
            ReportFilter(
              search: words,
              openOnly: existing || words.isEmpty,
              limit: 40,
            ),
          ))
            if (t.isSaved && t.id != except)
              PickRow(
                (task: t),
                id: '${t.id}',
                title: t.description,
                second: [
                  t.ref,
                  if (t.userName.isNotEmpty) t.userName,
                ].join(' · '),
                leading: const ChatFace.task(size: 32),
              ),
        ],
      ),
    ],
  );
  return picked?.firstOrNull;
}

/// The chats of [picked], made for the people nobody has written to yet.
/// Null when that didn't work (it's said).
Future<List<int>?> _chatsOf(BuildContext context, List<_Talk> picked) async {
  final service = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(inboxServiceProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    return [
      for (final t in picked)
        if (t.chat case final id?)
          id
        else if (t.person case final id?)
          await service.direct(id),
    ];
  } catch (e) {
    if (messenger != null) reportSnack(messenger, describeInboxError(e));
    return null;
  }
}

Future<List<_Talk>?> _pickTalks(
  BuildContext context, {
  required String title,
  int most = 1,
  int? exceptTask,
  int? exceptChat,
  bool tasks = false,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final me = container.read(currentUserProvider)?.id ?? 0;
  final mayTask =
      tasks &&
      container.read(availableAppTabsProvider).contains(AppTab.dailyReports);
  final inbox = container.read(inboxServiceProvider);
  // Asked for once; found by name on this device.
  (InboxList, List<ChatPerson>)? known;
  Future<(InboxList, List<ChatPerson>)> people() async =>
      known ??= await () async {
        final list = inbox.list();
        final staff = inbox.staff();
        // (Not `.wait` on the pair: its error hides what went wrong.)
        final got = await Future.wait<Object>([list, staff]);
        return (got[0] as InboxList, got[1] as List<ChatPerson>);
      }();
  return pickThings<_Talk>(
    context,
    title: title,
    hint: mayTask
        ? 'Search people, groups and tasks'
        : 'Search people and groups',
    keys: 'forward',
    most: most,
    mainFor: (n) => n < 2 ? 'Forward' : 'Forward to $n',
    describe: describeInboxError,
    load: (words) async {
      final find = words.toLowerCase();
      bool fits(String name) => name.toLowerCase().contains(find);
      var chats = const <InboxChat>[];
      var staff = const <ChatPerson>[];
      Object? problem;
      try {
        final (list, everyone) = await people();
        chats = [
          for (final c in list.chats)
            if (c.id != exceptChat && !c.closed && fits(c.title(me))) c,
        ];
        final had = {for (final c in list.chats) ?c.other(me)?.id};
        staff = [
          for (final p in everyone)
            if (!had.contains(p.id) && fits(p.name)) p,
        ];
      } catch (e) {
        problem = e;
      }
      var found = const <ActivityReport>[];
      if (mayTask) {
        try {
          found = await container
              .read(dailyReportsProvider)
              .list(
                ReportFilter(
                  search: words,
                  // Finished ones only when they're looked for.
                  openOnly: words.isEmpty,
                  limit: 40,
                ),
              );
        } catch (e) {
          problem ??= e;
        }
      }
      // What could be read is offered; with nothing to offer it's said why.
      if (problem != null && chats.isEmpty && staff.isEmpty && found.isEmpty) {
        throw problem;
      }
      return [
        (
          'Chats',
          [
            for (final c in chats)
              PickRow(
                (chat: c.id, person: null, task: null, name: c.title(me)),
                id: 'chat-${c.id}',
                title: c.title(me),
                second: c.isGroup ? '${c.people.length} people' : null,
                leading: ChatFace.of(c, me, size: 32),
              ),
          ],
        ),
        (
          'People',
          [
            for (final p in staff)
              PickRow(
                (chat: null, person: p.id, task: null, name: p.name),
                id: 'person-${p.id}',
                title: p.name,
                leading: ChatFace.person(p.name, size: 32),
              ),
          ],
        ),
        (
          'Tasks',
          [
            for (final t in found)
              if (t.isSaved && t.id != exceptTask)
                PickRow(
                  (chat: null, person: null, task: t.id, name: t.description),
                  id: '${t.id}',
                  title: t.description,
                  second: [
                    t.ref,
                    if (t.userName.isNotEmpty) t.userName,
                  ].join(' · '),
                  leading: const ChatFace.task(size: 32),
                ),
          ],
        ),
      ];
    },
  );
}
