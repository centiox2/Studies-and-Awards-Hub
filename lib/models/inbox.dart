/// The Inbox: chats between two people, groups, and the conversations of
/// tasks (docs/inbox.md). A chat's messages are read as a task's are:
/// [ReportComment] and [TaskChat] in daily_report.dart.
library;

import 'daily_report.dart';

Map<String, Object?> _map(Object? v) => (v as Map).cast<String, Object?>();
DateTime _at(Object? v) =>
    DateTime.tryParse('${v ?? ''}')?.toLocal() ?? DateTime(2000);

/// What kind of thing is shared in a message.
enum SharedKind {
  task,
  table,
  student,
  client,
  news,
  revenue,
  payment,
  page;

  static SharedKind? of(Object? code) =>
      values.where((k) => k.name == code).firstOrNull;
}

/// Something of the app shared in a message, as this person may see it:
/// the server looks it up for each reader, so it always shows how it is
/// now, and nothing of it to someone it isn't open to.
class SharedCard {
  const SharedCard(this.json);

  final Map<String, Object?> json;

  /// Where a press goes (sahub://…).
  String get link => '${json['link'] ?? ''}';

  /// Null: from a newer version of the app.
  SharedKind? get kind => SharedKind.of(json['kind']);

  /// False: gone, or not this person's to see.
  bool get ok => json['ok'] == true;

  String text(String key) => '${json[key] ?? ''}'.trim();
  String get title => text('title');

  int number(String key) => switch (json[key]) {
    final num n => n.toInt(),
    final String s => num.tryParse(s)?.toInt() ?? 0,
    _ => 0,
  };

  DateTime? date(String key) => DateTime.tryParse(text(key));

  List<Map<String, Object?>> list(String key) => [
    for (final x in (json[key] as List?) ?? const [])
      if (x is Map) x.cast<String, Object?>(),
  ];
}

/// The chat a conversation belongs to, as it is for this person.
class ChatInfo {
  const ChatInfo({
    required this.id,
    this.name,
    this.manager = false,
    this.muted = false,
    this.pinned = false,
    this.archived = false,
    this.closed = false,
  });

  final int id;

  /// Null: between two people.
  final String? name;
  bool get isGroup => name != null;

  /// This person manages the group.
  final bool manager;
  final bool muted;
  final bool pinned;
  final bool archived;

  /// The other person no longer has an account: nothing more is sent.
  final bool closed;

  factory ChatInfo.fromJson(Map<String, Object?> j) => ChatInfo(
    id: (j['id'] as num).toInt(),
    name: j['name'] as String?,
    manager: j['manager'] == true,
    muted: j['muted'] == true,
    pinned: j['pinned'] == true,
    archived: j['archived'] == true,
    closed: j['closed'] == true,
  );
}

/// The newest message of a chat, in a line.
class LastMessage {
  const LastMessage({
    required this.id,
    required this.words,
    required this.at,
    this.kind = CommentKind.comment,
    this.userId,
    this.userName = '',
    this.got = false,
    this.seen = false,
  });

  final int id;
  final String words;
  final DateTime at;
  final CommentKind kind;
  final int? userId;
  final String userName;

  /// It has reached everyone else's app.
  final bool got;

  /// Everyone else has seen it.
  final bool seen;

  static LastMessage? of(Object? json) {
    if (json is! Map) return null;
    final j = json.cast<String, Object?>();
    return LastMessage(
      id: (j['id'] as num).toInt(),
      words: '${j['words'] ?? ''}',
      at: _at(j['at']),
      kind: CommentKind.fromCode(j['kind'] as String?),
      userId: (j['user_id'] as num?)?.toInt(),
      userName: '${j['user_name'] ?? ''}',
      got: j['got'] == true,
      seen: j['seen'] == true,
    );
  }
}

/// A line of the Inbox: a chat, or a task's conversation.
sealed class InboxRow {
  const InboxRow({
    required this.id,
    required this.at,
    required this.unread,
    this.last,
  });

  final int id;

  /// When something was last said.
  final DateTime at;
  final int unread;
  final LastMessage? last;

  bool get isNew => unread > 0;
}

class InboxChat extends InboxRow {
  const InboxChat({
    required super.id,
    required super.at,
    super.unread = 0,
    super.last,
    this.name,
    this.people = const [],
    this.manager = false,
    this.pinned = false,
    this.muted = false,
    this.archived = false,
    this.marked = false,
    this.named = false,
    this.closed = false,
  });

  final String? name;
  final List<ChatPerson> people;
  final bool manager;
  final bool pinned;
  final bool muted;
  final bool archived;

  /// Marked as unread, or a group they were just added to.
  final bool marked;

  /// Something new in it names them with an @.
  final bool named;
  final bool closed;

  bool get isGroup => name != null;

  @override
  bool get isNew => unread > 0 || marked;

  /// The other person of a chat between two.
  ChatPerson? other(int me) => isGroup
      ? null
      : people.where((p) => p.id != me).firstOrNull ?? people.firstOrNull;

  /// The same, with nothing new in it.
  InboxChat asRead() => InboxChat(
    id: id,
    at: at,
    last: last,
    name: name,
    people: people,
    manager: manager,
    pinned: pinned,
    muted: muted,
    archived: archived,
    closed: closed,
  );

  String title(int me) => name ?? other(me)?.name ?? 'Someone who left';

  factory InboxChat.fromJson(Map<String, Object?> j) => InboxChat(
    id: (j['id'] as num).toInt(),
    at: _at(j['at']),
    unread: (j['unread'] as num?)?.toInt() ?? 0,
    last: LastMessage.of(j['last']),
    name: j['name'] as String?,
    people: [
      for (final p in (j['people'] as List?) ?? const [])
        ChatPerson.fromJson(_map(p)),
    ],
    manager: j['manager'] == true,
    pinned: j['pinned'] == true,
    muted: j['muted'] == true,
    archived: j['archived'] == true,
    marked: j['marked'] == true,
    named: j['named'] == true,
    closed: j['closed'] == true,
  );
}

/// The conversation of a task this person is on.
class InboxTask extends InboxRow {
  const InboxTask({
    required super.id,
    required super.at,
    required this.title,
    super.unread = 0,
    super.last,
  });

  final String title;

  factory InboxTask.fromJson(Map<String, Object?> j) => InboxTask(
    id: (j['id'] as num).toInt(),
    at: _at(j['at']),
    title: '${j['title'] ?? ''}',
    unread: (j['unread'] as num?)?.toInt() ?? 0,
    last: LastMessage.of(j['last']),
  );
}

/// Everything in the Inbox, the newest first.
class InboxList {
  const InboxList({this.stamp, this.chats = const [], this.tasks = const []});

  final String? stamp;
  final List<InboxChat> chats;
  final List<InboxTask> tasks;

  InboxChat? chat(int id) => chats.where((c) => c.id == id).firstOrNull;

  /// The same, with nothing new in [chat].
  InboxList withRead(int chat) => InboxList(
    stamp: stamp,
    chats: [for (final c in chats) c.id == chat ? c.asRead() : c],
    tasks: tasks,
  );

  /// Chats with something new that aren't muted.
  int get waiting => chats.where((c) => c.isNew && !c.muted).length;

  /// [json] as the server answers: without chats when nothing changed
  /// since [before].
  factory InboxList.fromJson(Map<String, Object?> json, [InboxList? before]) =>
      json['chats'] == null
      ? before ?? const InboxList()
      : InboxList(
          stamp: json['stamp'] as String?,
          chats: [
            for (final c in json['chats'] as List) InboxChat.fromJson(_map(c)),
          ],
          tasks: [
            for (final t in (json['tasks'] as List?) ?? const [])
              InboxTask.fromJson(_map(t)),
          ],
        );
}

/// Who is writing now, by their first names: in which chats, and in the
/// conversations of which tasks.
class InboxWriting {
  const InboxWriting({this.chats = const {}, this.tasks = const {}});

  final Map<int, List<String>> chats;
  final Map<int, List<String>> tasks;

  bool get isEmpty => chats.isEmpty && tasks.isEmpty;

  factory InboxWriting.fromJson(List<Object?> json) {
    Map<int, List<String>> by(String what) => {
      for (final x in json)
        if (_map(x) case {'names': final List<Object?> names} && final t
            when t[what] is num)
          (t[what]! as num).toInt(): [
            for (final n in names) '$n'.trim().split(RegExp(r'\s+')).first,
          ],
    };
    return InboxWriting(chats: by('chat'), tasks: by('task'));
  }
}

/// A photo or file sent in a chat, and in which message.
class ChatThing {
  const ChatThing(this.file, {required this.message, required this.userName});

  final ReportFile file;
  final int message;
  final String userName;
}

/// A web address sent in a chat.
class ChatLink {
  const ChatLink({
    required this.url,
    required this.title,
    required this.message,
    required this.at,
    required this.userName,
  });

  final String url;

  /// What its page is called (blank: not known).
  final String title;
  final int message;
  final DateTime at;
  final String userName;
}

/// Everything sent in a chat that isn't words, the newest first.
class ChatThings {
  const ChatThings({this.files = const [], this.links = const []});

  final List<ChatThing> files;
  final List<ChatLink> links;

  factory ChatThings.fromJson(Map<String, Object?> json) => ChatThings(
    files: [
      for (final f in (json['files'] as List?) ?? const [])
        ChatThing(
          ReportFile.fromJson(_map(f)),
          message: (_map(f)['message']! as num).toInt(),
          userName: '${_map(f)['user_name'] ?? 'Someone who left'}',
        ),
    ],
    links: [
      for (final l in ((json['links'] as List?) ?? const []).map(_map))
        ChatLink(
          url: '${l['url']}',
          title: '${l['title'] ?? ''}',
          message: (l['message']! as num).toInt(),
          at: _at(l['at']),
          userName: '${l['user_name'] ?? 'Someone who left'}',
        ),
    ],
  );
}

/// A message found by its words.
class InboxFound {
  const InboxFound({
    required this.chat,
    required this.id,
    required this.at,
    required this.userId,
    required this.userName,
    required this.words,
  });

  final int chat;
  final int id;
  final DateTime at;
  final int? userId;
  final String userName;
  final String words;

  factory InboxFound.fromJson(Map<String, Object?> j) => InboxFound(
    chat: (j['chat'] as num).toInt(),
    id: (j['id'] as num).toInt(),
    at: _at(j['at']),
    userId: (j['user_id'] as num?)?.toInt(),
    userName: '${j['user_name'] ?? ''}',
    words: '${j['words'] ?? ''}',
  );
}
