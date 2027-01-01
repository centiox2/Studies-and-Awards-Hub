import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';
import '../state/app_visibility.dart';
import '../state/cloud_sync.dart';
import 'chat_book.dart';
import 'cloud/cloud_api.dart';
import 'daily_reports_service.dart';
import 'drafts.dart';
import 'error_reporter.dart';
import 'stored_file.dart';
import 'uploads.dart';

/// The Inbox, read and written online as the signed-in person. Only the
/// people in a chat get anything of it; the online database sees to that.
class InboxService {
  InboxService(this._call, {this.onChanged});

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  /// Something was sent or changed: the list is read again.
  final void Function()? onChanged;

  static Map<String, Object?> _map(Object? v) =>
      (v as Map).cast<String, Object?>();

  /// Calls [name] as it is (messages sent later, from the queue).
  Future<Object?> call(String name, Map<String, Object?> params) =>
      _call(name, params);

  // ------------------------------------------------------------ The list ---

  Future<InboxList> list([InboxList? before]) async => InboxList.fromJson(
    _map(await _call('inbox_list', {'p_known': before?.stamp})),
    before,
  );

  /// Everyone there is to write to.
  Future<List<ChatPerson>> staff() async {
    final cleared = _cleared;
    final all = [
      for (final p in (await _call('inbox_staff')) as List)
        ChatPerson.fromJson(_map(p)),
    ];
    if (cleared == _cleared) {
      _staff = all;
      _staffAt = DateTime.now();
    }
    return all;
  }

  List<ChatPerson> _staff = const [];
  DateTime _staffAt = DateTime(0);
  int _cleared = 0;

  /// Everyone, as read before (perhaps nobody yet).
  List<ChatPerson> get staffKept => _staff;

  /// Everyone, read again only when it's been a while.
  Future<List<ChatPerson>> staffNow() async =>
      DateTime.now().difference(_staffAt) < const Duration(minutes: 10)
      ? _staff
      : staff();

  /// Who is writing in this person's chats and tasks now.
  Future<InboxWriting> typing() async => InboxWriting.fromJson(
    (await _call('inbox_typing', {'p_tasks': true})) as List,
  );

  /// The chat with [user], made the first time.
  Future<int> direct(int user) async =>
      (await _call('inbox_direct', {'p_user': user}) as num).toInt();

  Future<int> makeGroup(String name, List<int> people) async {
    final id = await _call('inbox_group', {
      'p_name': name.trim(),
      'p_users': people,
    });
    onChanged?.call();
    return (id as num).toInt();
  }

  /// Changes a group: rename, add, remove, manager, member, leave.
  Future<void> changeGroup(
    int chat,
    String what, {
    List<int>? people,
    String? name,
  }) async {
    await _call('inbox_group_change', {
      'p_chat': chat,
      'p_what': what,
      'p_users': people,
      'p_name': name?.trim(),
    });
    if (what == 'leave') _forget(chat);
    onChanged?.call();
  }

  /// This person's own settings for a chat.
  Future<void> mine(
    int chat, {
    bool? pinned,
    bool? muted,
    bool? archived,
    bool? marked,
  }) async {
    await _call('inbox_mine', {
      'p_chat': chat,
      'p_pinned': pinned,
      'p_muted': muted,
      'p_archived': archived,
      'p_marked': marked,
    });
    onChanged?.call();
  }

  /// Messages with [words] in them, in [chat] or in all of them.
  Future<List<InboxFound>> search(String words, {int? chat}) async => [
    for (final f in (await _call('inbox_search', {
      'p_words': words,
      'p_chat': chat,
    })) as List)
      InboxFound.fromJson(_map(f)),
  ];

  /// The photos, files and links of [chat].
  Future<ChatThings> things(int chat) async =>
      ChatThings.fromJson(_map(await _call('inbox_things', {'p_chat': chat})));

  // --------------------------------------------------------------- A chat ---

  /// How many messages a chat opens with, and how many more each time one
  /// goes further back.
  static const page = 60;

  final _book = ChatBook();
  final _count = <int, int>{};
  final _recent = <int>[];

  /// The most chats kept in memory.
  static const kept = 20;

  TaskChat? cached(int chat) => _book[chat];

  void _forget(int chat) {
    _book.forget(chat);
    _count.remove(chat);
    _recent.remove(chat);
  }

  /// Forgets everything kept (signing out).
  void clearKept() {
    _cleared++;
    _staff = const [];
    _staffAt = DateTime(0);
    _book.clear();
    _count.clear();
    _recent.clear();
    _pictures.clear();
  }

  /// Closed: opened again it starts from its newest messages, so a chat
  /// read far back doesn't stay in memory whole.
  void closed(int chat) {
    if ((_count[chat] ?? page) > page) _forget(chat);
  }

  Future<TaskChat> _ask(
    int chat,
    String name,
    Map<String, Object?> params,
  ) async {
    final TaskChat out;
    try {
      out = await _book.ask(
        chat,
        () async => _map(
          await _call(name, {...params, 'p_count': _count[chat] ?? page}),
        ),
        change: name != 'inbox_chat',
        again: () => read(chat),
      );
    } catch (e) {
      // Taken out of the group: nothing of it stays here.
      if (leftChat(e)) _forget(chat);
      rethrow;
    }
    _recent
      ..remove(chat)
      ..add(chat);
    while (_recent.length > kept) {
      _forget(_recent.first);
    }
    if (name != 'inbox_chat') onChanged?.call();
    return out;
  }

  Future<TaskChat> read(int chat, {int? seen, bool? typing}) async {
    final out = await _ask(chat, 'inbox_chat', {
      'p_chat': chat,
      'p_known': _book[chat]?.stamp,
      'p_seen': seen,
      'p_typing': typing,
    });
    // One fewer waiting.
    if (seen != null) onChanged?.call();
    return out;
  }

  /// Reads further back. (Asked for more only once that has come: offline
  /// it doesn't grow with each try.)
  Future<TaskChat> older(int chat) async {
    final had = _count[chat] ?? page;
    _count[chat] = had + page * 2;
    try {
      return await read(chat);
    } catch (_) {
      if (_count.containsKey(chat)) _count[chat] = had;
      rethrow;
    }
  }

  static Map<String, Object?> messageParams(
    int chat,
    String body, {
    int? reply,
    List<int> files = const [],
    String? key,
    String? card,
  }) => {
    'p_chat': chat,
    'p_body': body.trim(),
    'p_reply': reply,
    'p_files': files.isEmpty ? null : files,
    'p_key': key,
    'p_card': card,
  };

  Future<TaskChat> send(
    int chat,
    String body, {
    int? reply,
    List<int> files = const [],
    String? key,
    String? card,
  }) => _ask(
    chat,
    'inbox_send',
    messageParams(chat, body, reply: reply, files: files, key: key, card: card),
  );

  Future<ReportFile> addFile(
    int chat, {
    required String name,
    required Uint8List bytes,
    String mime = '',
    int? voiceMs,
    List<int> wave = const [],
  }) async => ReportFile.fromJson(
    _map(
      await Uploads.track(
        () => _call('inbox_file', {
          'p_chat': chat,
          'p_name': name,
          'p_mime': mime,
          'p_data': base64Encode(bytes),
          'p_voice_ms': voiceMs,
          'p_wave': wave.isEmpty ? null : wave,
        }),
      ),
    ),
  );

  Future<Uint8List> fileBytes(int file) async => openSentFile(
    _map(await _call('inbox_file_get', {'p_file': file, 'p_links': true})),
  );

  Future<TaskChat> edit(int chat, int message, String body) =>
      _ask(chat, 'inbox_edit', {'p_message': message, 'p_body': body.trim()});

  /// All of [messages], or none when one can't be.
  Future<TaskChat> delete(int chat, List<int> messages) => messages.length == 1
      ? _ask(chat, 'inbox_delete', {'p_message': messages.single})
      : _ask(chat, 'inbox_delete_many', {'p_messages': messages});

  Future<TaskChat> react(int chat, int message, String emoji) =>
      _ask(chat, 'inbox_react', {'p_message': message, 'p_emoji': emoji});

  /// Sends messages on, from a chat or a task's conversation: all of them,
  /// or none when one can't be.
  Future<void> forward(
    List<int> messages, {
    required bool fromTask,
    List<int> chats = const [],
    List<int> tasks = const [],
    String? key,
  }) async {
    await _call('inbox_forward_many', {
      'p_from': fromTask ? 'task' : 'chat',
      'p_messages': messages,
      'p_chats': chats,
      'p_tasks': tasks,
      'p_key': key,
    });
    onChanged?.call();
  }

  /// Keeps [message] at the top of the chat, or takes it off.
  Future<TaskChat> pin(int chat, int message, {required bool on}) =>
      _ask(chat, 'inbox_pin', {'p_message': message, 'p_on': on});

  Future<TaskChat> star(int chat, List<int> messages, {required bool on}) =>
      _ask(chat, 'inbox_star', {'p_messages': messages, 'p_on': on});

  /// The messages this person starred, the last one first.
  Future<List<InboxFound>> starred() async => [
    for (final f in (await _call('inbox_starred')) as List)
      InboxFound.fromJson(_map(f)),
  ];

  // --------------------------------------------------------------- Polls ---

  Future<TaskChat> poll(
    int chat,
    String question,
    List<String> options, {
    required bool many,
    required String key,
    DateTime? ends,
    bool hidden = false,
    bool open = false,
  }) => _ask(chat, 'inbox_poll_ask', {
    'p_chat': chat,
    'p_question': question.trim(),
    'p_options': options,
    'p_many': many,
    'p_key': key,
    'p_ends': ends?.toUtc().toIso8601String(),
    'p_hidden': hidden,
    'p_open': open,
  });

  /// One more answer to a poll that takes them.
  Future<TaskChat> addAnswer(int chat, int message, String text) => _ask(
    chat,
    'inbox_poll_add',
    {'p_message': message, 'p_text': text.trim()},
  );

  /// What this person chooses now, all of it (by place).
  Future<TaskChat> vote(int chat, int message, Set<int> choices) => _ask(
    chat,
    'inbox_vote',
    {'p_message': message, 'p_choices': choices.toList()..sort()},
  );

  Future<TaskChat> closePoll(int chat, int message) =>
      _ask(chat, 'inbox_poll_close', {'p_message': message});

  // ---------------------------------------------------------- Sent later ---

  static List<LaterMessage> _later(Object? rows) => [
    for (final l in rows! as List) LaterMessage.fromJson(_map(l)),
  ];

  /// What this person has waiting in [chat], the first to go first.
  Future<List<LaterMessage>> later(int chat) async =>
      _later(await _call('inbox_later', {'p_chat': chat}));

  Future<List<LaterMessage>> sendLater(
    int chat,
    String body,
    DateTime at, {
    int? reply,
    List<int> files = const [],
    String? key,
    String? card,
  }) async => _later(
    await _call('inbox_later_add', {
      ...messageParams(
        chat,
        body,
        reply: reply,
        files: files,
        key: key,
        card: card,
      ),
      'p_at': at.toUtc().toIso8601String(),
    }),
  );

  /// Another time for one that waits.
  Future<List<LaterMessage>> laterAt(int id, DateTime at) async => _later(
    await _call('inbox_later_change', {
      'p_later': id,
      'p_what': 'at',
      'p_at': at.toUtc().toIso8601String(),
    }),
  );

  /// Sends one that waits at once, or never ([drop]).
  Future<List<LaterMessage>> laterNow(int id, {bool drop = false}) async {
    final left = _later(
      await _call('inbox_later_change', {
        'p_later': id,
        'p_what': drop ? 'drop' : 'now',
      }),
    );
    if (!drop) onChanged?.call();
    return left;
  }

  // --------------------------------------------------- A group's look ---

  /// What a group is about, and its picture (null: as it was; empty: none).
  Future<void> groupLook(int chat, {String? about, Uint8List? picture}) async {
    await _call('inbox_group_look', {
      'p_chat': chat,
      'p_about': about?.trim(),
      'p_picture': picture == null ? null : base64Encode(picture),
    });
    onChanged?.call();
  }

  /// Pictures of groups, as they came (each is small): by chat, with the
  /// number of the one kept.
  final _pictures = <int, (int, Future<Uint8List?>)>{};

  /// The picture of group [chat], number [no]: read once.
  Future<Uint8List?> groupPicture(int chat, int no) {
    final had = _pictures[chat];
    if (had != null && had.$1 == no) return had.$2;
    final read = () async {
      final data = await _call('inbox_group_picture', {'p_chat': chat});
      return data is String && data.isNotEmpty ? sentBytes(data) : null;
    }();
    _pictures[chat] = (no, read);
    // Not read now: asked for again the next time it shows.
    read.then(
      (_) {},
      onError: (_) {
        if (identical(_pictures[chat]?.$2, read)) _pictures.remove(chat);
      },
    );
    return read;
  }

  /// The chat of the office's announcements, for an admin: made the first
  /// time.
  Future<int> office() async => (await _call('inbox_office') as num).toInt();

  // ------------------------------------------- Here, and what they do ---

  /// The app is in front of this person now.
  Future<void> here() async => await _call('inbox_here');

  Future<({PersonStatus? status, bool hideSeen})> presence() async =>
      _presence(await _call('inbox_presence'));

  /// Changes what's given: a status (an empty one takes it off), or whether
  /// the others see when they were last here.
  Future<({PersonStatus? status, bool hideSeen})> setPresence({
    String? status,
    DateTime? until,
    bool? hideSeen,
  }) async {
    final now = _presence(
      await _call('inbox_presence_set', {
        'p_status': status?.trim(),
        'p_until': until?.toUtc().toIso8601String(),
        'p_hide_seen': hideSeen,
      }),
    );
    if (status != null) onChanged?.call();
    return now;
  }

  static ({PersonStatus? status, bool hideSeen}) _presence(Object? json) => (
    status: PersonStatus.of(_map(json)['status']),
    hideSeen: _map(json)['hide_seen'] == true,
  );

  // ------------------------------------------------------ Room for files ---

  Future<InboxStorage> storage() async =>
      InboxStorage.fromJson(_map(await _call('inbox_storage')));

  /// Clears files older than [months], for good; what's left comes back.
  Future<InboxStorage> clearStorage(int months) async {
    final left = InboxStorage.fromJson(
      _map(await _call('inbox_storage_clear', {'p_months': months})),
    );
    onChanged?.call();
    return left;
  }

  Future<Uint8List?> linkPicture(int message) async {
    final data = await _call('inbox_page_picture', {'p_message': message});
    return data is String && data.isNotEmpty ? sentBytes(data) : null;
  }
}

final inboxServiceProvider = Provider<InboxService>((ref) {
  final service = InboxService(
    ref.read(cloudSyncProvider.notifier).callAsUser,
    onChanged: () => ref.read(inboxChangedProvider.notifier).bump(),
  );
  // Signing out or in: nothing kept of the last person's chats.
  ref.listen(
    currentUserProvider.select((u) => u?.id),
    (_, _) => service.clearKept(),
  );
  return service;
});

/// How much room the Inbox's files take (Settings, admins).
final inboxStorageProvider = FutureProvider.autoDispose<InboxStorage>(
  (ref) => ref.read(inboxServiceProvider).storage(),
  retry: (_, _) => null,
);

/// Goes up when something may be new in the Inbox: sent from here, or the
/// online database rang (it says only that, not what or whose).
final inboxChangedProvider = NotifierProvider<InboxChanged, int>(
  InboxChanged.new,
);

class InboxChanged extends Notifier<int> {
  @override
  int build() {
    ref.listen(inboxRingProvider, (_, _) => bump());
    return 0;
  }

  void bump() => state++;
}

/// The Inbox's list, while someone looks at it: read when it opens, when
/// something is new, and now and then.
final inboxListProvider =
    AsyncNotifierProvider.autoDispose<InboxListNotifier, InboxList>(
      InboxListNotifier.new,
      retry: (_, _) => null,
    );

class InboxListNotifier extends AsyncNotifier<InboxList> {
  /// The bell rings for something new; this is for when that's missed.
  static const every = Duration(seconds: 45);

  Future<void>? _reading;
  bool _again = false;

  /// Since when the Inbox isn't the page that shows (null: it is). Kept
  /// open behind another, it reads nothing, and catches up when it's back.
  DateTime? _hidden;
  bool _missed = false;
  static const _away = Duration(seconds: 2);

  @override
  Future<InboxList> build() async {
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    if (me == null) return const InboxList();
    final timer = Timer.periodic(every, (_) => refresh());
    ref.onDispose(timer.cancel);
    _hidden = null;
    _missed = false;
    ref.onCancel(() => _hidden = DateTime.now());
    ref.onResume(() {
      // (Each rebuild of the page lets go of this for a moment too.)
      final since = _hidden;
      _hidden = null;
      if (since == null) return;
      if (!_missed && DateTime.now().difference(since) < _away) return;
      _missed = false;
      scheduleMicrotask(() {
        if (ref.mounted) refresh();
      });
    });
    ref.listen(inboxChangedProvider, (_, _) => refresh());
    ref.listen(appVisibleProvider, (_, on) {
      if (on) refresh();
    });
    await ref.read(cloudSyncProvider.notifier).ready;
    return ref.read(inboxServiceProvider).list();
  }

  /// Reads it now; what's shown stays when it can't. (Asked again while
  /// it's being read: once more after.)
  Future<void> refresh() {
    if (_hidden != null) {
      _missed = true;
      return Future.value();
    }
    if (_reading case final now?) {
      _again = true;
      return now;
    }
    return _reading = _refresh().whenComplete(() {
      _reading = null;
      if (_again && ref.mounted) {
        _again = false;
        unawaited(refresh());
      }
    });
  }

  /// [chat] was opened: nothing new in it, also before the online database
  /// says so.
  void opened(int chat) {
    final now = state.value;
    final row = now?.chat(chat);
    if (row == null || !row.isNew) return;
    state = AsyncData(now!.withRead(chat));
    if (!row.muted) ref.read(reportBadgeProvider.notifier).chatRead();
  }

  Future<void> _refresh() async {
    if (!ref.read(appVisibleProvider)) return;
    final me = ref.read(currentUserProvider)?.id;
    final had = state.value;
    try {
      final next = await ref.read(inboxServiceProvider).list(had);
      if (!ref.mounted || ref.read(currentUserProvider)?.id != me) return;
      if (!identical(next, had)) state = AsyncData(next);
    } catch (e, s) {
      if (ref.mounted && had == null) state = AsyncError(e, s);
    }
  }
}

/// Who is writing: read as the Inbox's list comes on screen, when someone
/// begins or stops, and every few seconds as long as anyone does.
final inboxTypingProvider =
    NotifierProvider.autoDispose<InboxTyping, InboxWriting>(InboxTyping.new);

class InboxTyping extends Notifier<InboxWriting> {
  static const every = Duration(seconds: 5);
  Timer? _timer;
  bool _reading = false;
  bool _again = false;

  @override
  InboxWriting build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    ref.listen(inboxTypingRingProvider, (_, _) => look());
    ref.listen(appVisibleProvider, (_, on) {
      if (on) look();
    });
    ref.onDispose(() => _timer?.cancel());
    // Someone may have been writing for a while.
    scheduleMicrotask(() {
      if (ref.mounted) look();
    });
    return const InboxWriting();
  }

  /// Someone began or stopped, perhaps: read it now.
  void look() => unawaited(_read());

  Future<void> _read() async {
    if (!ref.read(appVisibleProvider)) return;
    if (_reading) {
      _again = true;
      return;
    }
    _reading = true;
    _timer?.cancel();
    final me = ref.read(currentUserProvider)?.id;
    try {
      if (me == null) return;
      final now = await ref.read(inboxServiceProvider).typing();
      if (!ref.mounted || ref.read(currentUserProvider)?.id != me) return;
      if (!now.isEmpty || !state.isEmpty) state = now;
    } catch (_) {
      // Offline, or an online database from before this: nobody shows.
      if (ref.mounted && !state.isEmpty) state = const InboxWriting();
    } finally {
      _reading = false;
      if (ref.mounted) {
        if (_again) {
          _again = false;
          look();
        } else if (!state.isEmpty) {
          _timer = Timer(every, look);
        }
      }
    }
  }
}

/// What was typed in a chat's or a task's message box and not sent, by its
/// draft's key ("chat-2", "comment-10"): while the Inbox's list shows.
final inboxDraftsProvider =
    NotifierProvider.autoDispose<InboxDrafts, Map<String, String>>(
      InboxDrafts.new,
    );

class InboxDrafts extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() {
    final store = ref.watch(draftsProvider);
    void read() => unawaited(() async {
      final all = await store.bodies(const ['chat-', 'comment-']);
      if (ref.mounted && !mapEquals(all, state)) state = all;
    }());
    DraftStore.changes.addListener(read);
    ref.onDispose(() => DraftStore.changes.removeListener(read));
    scheduleMicrotask(() {
      if (ref.mounted) read();
    });
    return const {};
  }
}

/// The chat on screen (null: none): what's new in it isn't announced.
final openChatProvider = NotifierProvider<OpenChat, int?>(OpenChat.new);

class OpenChat extends Notifier<int?> {
  @override
  int? build() => null;

  void set(int? chat) => state = chat;

  /// [chat] is no longer on screen (another may be by now).
  void closed(int chat) {
    if (ref.mounted && state == chat) state = null;
  }
}

/// The task whose conversation is on screen (null: none), in the same way.
final openTaskTalkProvider = NotifierProvider<OpenChat, int?>(OpenChat.new);

/// A chat, or a message in it, asked for from elsewhere (a notification, a
/// link): the Inbox opens it.
class ChatRequest {
  const ChatRequest(this.chat, {this.message});

  final int chat;
  final int? message;
}

final chatRequestProvider = NotifierProvider<ChatRequests, ChatRequest?>(
  ChatRequests.new,
);

class ChatRequests extends Notifier<ChatRequest?> {
  @override
  ChatRequest? build() => null;

  void open(ChatRequest request) => state = request;
  void done() => state = null;
}

/// Whether [e] says this person is no longer in the chat.
bool leftChat(Object e) => e is CloudException && e.code == 'unknown_chat';

/// How many chats have something new (muted ones left out).
final inboxCountProvider = Provider<int>(
  (ref) => ref.watch(reportBadgeProvider.select((b) => b?.inbox ?? 0)),
);

/// A short, plain message for something in the Inbox that didn't work.
String describeInboxError(Object e) => switch (e is CloudException
    ? e.code
    : '') {
  'unknown_chat' => 'You’re no longer in this chat.',
  'person_left' => 'They no longer have an account, so nothing can be sent.',
  'group_name' => 'Give the group a name (60 letters at most).',
  'group_empty' => 'Pick at least one other person.',
  'group_full' => 'A group takes 200 people at most.',
  'last_manager' =>
    'A group needs a manager. Make someone else a manager first.',
  'unknown_user' => 'That person isn’t there any more.',
  'comment_too_long' => 'That’s too long for one message.',
  'bad_card' => 'That can’t be shared: it’s gone, or isn’t yours to see.',
  'nothing_to_send' => 'There’s nothing in it that can be sent on.',
  'inbox_full' =>
    'The Inbox’s room for files is used up. Send it as a Google Drive link, '
        'or delete messages with files you no longer need.',
  'unknown_file' => 'That file isn’t there any more.',
  'not_allowed' => 'You can’t do that here.',
  'admins_write' => 'Only admins write in the office’s announcements.',
  'bad_time' => 'Pick a time from now on, a year ahead at most.',
  'too_many_later' =>
    'You have 50 messages waiting to be sent already. Send or delete some '
        'first.',
  'bad_poll' =>
    'A poll needs a question and 2 to 10 different answers (100 letters '
        'each at most).',
  'poll_closed' => 'This poll has ended.',
  'bad_poll_end' => 'Pick an end that’s still to come, a year ahead at most.',
  'poll_answer_there' => 'That answer is there already.',
  'group_about' => 'That’s too long: 300 letters at most.',
  'status_too_long' => 'That’s too long: 60 letters at most.',
  'bad_file' => 'That file couldn’t be read. Try another one.',
  'inbox_closed' => 'The Inbox can’t be opened right now. Tell an admin.',
  _ when e is! CloudException => _unreached(e),
  _ => describeReportError(e),
};

String _unreached(Object e) {
  ErrorReporter.shown('inbox', e);
  return 'Couldn’t reach the online database. Check the internet and try '
      'again.';
}
