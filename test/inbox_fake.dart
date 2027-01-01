import 'dart:async';
import 'dart:convert';

import 'package:client_tracker/services/cloud/cloud_api.dart';

import 'chat_fake.dart' show FakeChat;

/// The online database's side of the Inbox, for person [me]: answers the
/// `inbox_…` calls and keeps what they change. Everyone in it is made up.
class FakeInbox {
  FakeInbox({this.me = 1});

  final int me;

  /// Everything asked, oldest first.
  final calls = <(String, Map<String, Object?>)>[];

  /// Everyone with an account.
  final staff = <int, String>{
    1: 'Amina Wanjiku',
    2: 'Ellis Ndegwa',
    3: 'Grace Otieno',
    4: 'Brian Kamau',
    5: 'Tori Mwangi',
  };

  /// Chats by number: name (null between two), people, messages, and this
  /// person's own settings.
  final chats = <int, Map<String, Object?>>{};
  final tasks = <Map<String, Object?>>[];

  /// Who is writing, by chat, and by task.
  final writing = <int, List<int>>{};
  final writingTasks = <int, List<int>>{};

  /// Chats with something new that names this person.
  final named = <int>{};

  /// Whose app is off: nothing has reached them.
  final off = <int>{};

  /// Who has seen everything.
  final read = <int>{2};
  int _next = 900;

  /// What each person is doing now, by person: text and until.
  final status = <int, Map<String, Object?>>{};
  bool hideSeen = false;

  /// Messages can't be looked through (no connection).
  bool searchDown = false;

  /// When the other person was last here, by chat between two.
  final seenAt = <int, String>{};

  /// What waits to be sent later.
  final later = <Map<String, Object?>>[];

  /// A slow connection: a message waits online once this is done.
  Completer<void>? slow;

  /// The last storage answer (admins).
  Map<String, Object?> storage = {
    'limit': 250 * 1024 * 1024,
    'used': 232 * 1024 * 1024,
    'files': 640,
    'photos': 150 * 1024 * 1024,
    'voice': 12 * 1024 * 1024,
    'old': [
      {'months': 3, 'size': 90 * 1024 * 1024, 'files': 210},
      {'months': 6, 'size': 40 * 1024 * 1024, 'files': 95},
      {'months': 12, 'size': 0, 'files': 0},
    ],
    'away': {
      'on': true,
      'problem': 'refused',
      'size': 3435973837,
      'files': 1204,
    },
  };

  static String ago(int minutes) => DateTime.now()
      .subtract(Duration(minutes: minutes))
      .toUtc()
      .toIso8601String();

  void add(
    int id, {
    String? name,
    required List<int> people,
    List<Map<String, Object?>> messages = const [],
    int upto = 1 << 30,
    Set<int> managers = const {1},
    bool pinned = false,
    bool muted = false,
    bool archived = false,
  }) => chats[id] = {
    'id': id,
    'name': name,
    'people': [...people],
    'managers': {...managers},
    'messages': [
      for (final m in messages) {...m},
    ],
    'upto': upto,
    'pinned': pinned,
    'muted': muted,
    'archived': archived,
    'marked': false,
    'made': ago(1),
  };

  Map<String, Object?> message(
    int id,
    int user,
    String body,
    int minutes, {
    Map<String, Object?> more = const {},
  }) => {
    'id': id,
    'user_id': user,
    'user_name': staff[user],
    'kind': 'comment',
    'body': body,
    'created_at': ago(minutes),
    ...more,
  };

  /// The others vote in the last poll: who, and for which answer.
  void voteAs(Map<int, int> votes) {
    final poll =
        [
              for (final c in chats.values)
                for (final m in _messages(c)) ?m['poll'],
            ].last
            as Map;
    for (final MapEntry(key: who, value: n) in votes.entries) {
      final o = (poll['options']! as List)[n] as Map;
      (o['user_ids'] as List).add(who);
      (o['names'] as List).add(staff[who]!);
    }
  }

  List<Map<String, Object?>> _messages(Map<String, Object?> c) =>
      c['messages']! as List<Map<String, Object?>>;
  List<int> _ids(Map<String, Object?> c) => c['people']! as List<int>;

  Map<String, Object?> _chat(Object? id) {
    final c = chats[id];
    if (c == null || !_ids(c).contains(me)) {
      throw CloudException('unknown_chat');
    }
    return c;
  }

  List<Map<String, Object?>> _people(Map<String, Object?> c) => [
    for (final id in _ids(c))
      {
        'id': id,
        'name': staff[id],
        'username': staff[id]!.split(' ').first.toLowerCase(),
        'manager':
            c['name'] != null && (c['managers']! as Set<int>).contains(id),
        'active': true,
        'upto': read.contains(id) && !off.contains(id) ? 1 << 30 : 0,
        'got': off.contains(id) ? 0 : 1 << 30,
        'status': status[id],
      },
  ];

  Map<String, Object?> _own(Map<String, Object?> c) => {
    'id': c['id'],
    'name': c['name'],
    'manager': c['name'] != null && (c['managers']! as Set<int>).contains(me),
    'pinned': c['pinned'],
    'muted': c['muted'],
    'archived': c['archived'],
    'marked': c['marked'],
    'named': named.contains(c['id']),
    'closed': false,
    'office': c['office'] == true,
    'write': true,
    'about': c['about'] ?? '',
    'picture': c['picture'],
    'pin': c['pin'],
    'later': later.where((l) => l['chat'] == c['id']).length,
    'seen_at': seenAt[c['id']],
  };

  Map<String, Object?> _list() => {
    'stamp': '${calls.length}',
    'chats': [
      for (final c in chats.values)
        if (_ids(c).contains(me) &&
            (c['name'] != null || _messages(c).isNotEmpty))
          {
            ..._own(c),
            'people': _people(c),
            'at': _messages(c).lastOrNull?['created_at'] ?? c['made'],
            'unread': _messages(c)
                .where(
                  (m) =>
                      m['user_id'] != me &&
                      (m['id']! as int) > (c['upto']! as int),
                )
                .length,
            'last': switch (_messages(c).lastOrNull) {
              final m? => {
                'id': m['id'],
                'words': m['body'],
                'at': m['created_at'],
                'kind': m['kind'],
                'user_id': m['user_id'],
                'user_name': m['user_name'],
                'got': _ids(c).every((id) => id == me || !off.contains(id)),
                'seen': _ids(c).every(
                  (id) => id == me || read.contains(id) && !off.contains(id),
                ),
              },
              null => null,
            },
          },
    ],
    'tasks': tasks,
  };

  Map<String, Object?> _reply(Map<String, Object?> c) => {
    'stamp': '${calls.length}',
    'messages': [
      for (final m in _messages(c)) {...m},
    ],
    'upto': c['upto'],
    'people': _people(c),
    'typing': [
      for (final id in writing[c['id']] ?? const <int>[])
        {'id': id, 'name': staff[id]},
    ],
    'more': false,
    'chat': _own(c),
  };

  List<Map<String, Object?>> _waiting(Object? chat) => [
    for (final l in later)
      if (l['chat'] == chat) l,
  ];

  Map<String, Object?> _of(Object? message) => chats.values.firstWhere(
    (c) => _messages(c).any((m) => m['id'] == message),
  );

  Map<String, Object?> last(String name) =>
      calls.lastWhere((c) => c.$1 == name).$2;

  Future<Object?> call(String name, [Map<String, Object?>? params]) async {
    final p = params ?? const <String, Object?>{};
    calls.add((name, p));
    if (searchDown && name == 'inbox_search') {
      throw TimeoutException('no answer');
    }
    if (name == 'inbox_later_add') await slow?.future;
    // (As it comes over the wire.)
    return jsonDecode(jsonEncode(_answer(name, p)));
  }

  Object? _answer(String name, Map<String, Object?> p) {
    switch (name) {
      case 'inbox_list':
        return _list();
      case 'inbox_staff':
        return [
          for (final MapEntry(:key, :value) in staff.entries)
            if (key != me)
              {
                'id': key,
                'name': value,
                'username': value.split(' ').first.toLowerCase(),
              },
        ];
      case 'inbox_typing':
        return [
          for (final MapEntry(:key, :value) in writing.entries)
            {
              'chat': key,
              'names': [for (final id in value) staff[id]],
            },
          if (p['p_tasks'] == true)
            for (final MapEntry(:key, :value) in writingTasks.entries)
              {
                'task': key,
                'names': [for (final id in value) staff[id]],
              },
        ];
      case 'inbox_direct':
        final other = p['p_user']! as int;
        for (final c in chats.values) {
          if (c['name'] == null && _ids(c).contains(other)) return c['id'];
        }
        final id = _next++;
        add(id, people: [me, other]);
        return id;
      case 'inbox_group':
        final id = _next++;
        add(
          id,
          name: p['p_name']! as String,
          people: [me, ...(p['p_users']! as List).cast<int>()],
          managers: {me},
          messages: [
            {
              ...message(_next++, me, p['p_name']! as String, 0),
              'kind': 'group',
            },
          ],
        );
        return id;
      case 'inbox_group_change':
        final c = _chat(p['p_chat']);
        final who = ((p['p_users'] as List?) ?? const []).cast<int>();
        final managers = c['managers']! as Set<int>;
        switch (p['p_what']) {
          case 'rename':
            c['name'] = p['p_name'];
          case 'add':
            _ids(c).addAll(who);
          case 'remove':
            _ids(c).removeWhere(who.contains);
          case 'manager':
            managers.addAll(who);
          case 'member':
            managers.removeAll(who);
          case 'leave':
            _ids(c).remove(me);
        }
        return null;
      case 'inbox_mine':
        final c = _chat(p['p_chat']);
        for (final what in ['pinned', 'muted', 'archived', 'marked']) {
          if (p['p_$what'] case final bool on) c[what] = on;
        }
        if (p['p_marked'] == false) c['upto'] = 1 << 30;
        return null;
      case 'inbox_search':
        final words = '${p['p_words']}'.toLowerCase();
        return [
          for (final c in chats.values)
            for (final m in _messages(c))
              if ((p['p_chat'] ?? c['id']) == c['id'] &&
                  '${m['body']}'.toLowerCase().contains(words))
                {
                  'chat': c['id'],
                  'id': m['id'],
                  'at': m['created_at'],
                  'user_id': m['user_id'],
                  'user_name': m['user_name'],
                  'words': m['body'],
                },
        ];
      case 'inbox_things':
        final all = _messages(_chat(p['p_chat']));
        return {
          'files': [
            for (final m in all.reversed)
              for (final f in (m['files'] as List?) ?? const [])
                {
                  ...(f as Map).cast<String, Object?>(),
                  'message': m['id'],
                  'user_name': m['user_name'],
                },
          ],
          'links': [
            for (final m in all.reversed)
              if (RegExp(r'https?://\S+').stringMatch('${m['body']}')
                  case final url?)
                {
                  'message': m['id'],
                  'at': m['created_at'],
                  'url': url,
                  'title': '',
                  'user_name': m['user_name'],
                },
          ],
        };
      case 'inbox_react':
        final c = _of(p['p_message']);
        final m = _messages(c).firstWhere((m) => m['id'] == p['p_message']);
        m['reactions'] = [
          {
            'emoji': p['p_emoji'],
            'user_ids': [me],
            'names': [staff[me]],
          },
        ];
        return _reply(c);
      case 'inbox_chat':
        final c = _chat(p['p_chat']);
        if (p['p_seen'] case final int seen) {
          c['upto'] = seen;
          c['marked'] = false;
        }
        return _reply(c);
      case 'inbox_send':
        final c = _chat(p['p_chat']);
        _messages(c).add({
          ...message(_next++, me, '${p['p_body']}', 0),
          'created_at': FakeChat.now(),
          'parent_id': p['p_reply'],
          if (p['p_card'] case final String link)
            'card': {'link': link, 'kind': 'page', 'ok': true},
        });
        return _reply(c);
      case 'inbox_delete_many':
        final ids = (p['p_messages']! as List).cast<int>();
        final c = _of(ids.first);
        for (final m in _messages(c).where((m) => ids.contains(m['id']))) {
          m
            ..['body'] = ''
            ..['deleted'] = true
            ..['deleted_by'] = me;
        }
        return _reply(c);
      case 'inbox_star':
        final ids = (p['p_messages']! as List).cast<int>();
        final c = _of(ids.first);
        for (final m in _messages(c).where((m) => ids.contains(m['id']))) {
          m['starred'] = p['p_on'];
        }
        return _reply(c);
      case 'inbox_starred':
        return [
          for (final c in chats.values)
            for (final m in _messages(c))
              if (m['starred'] == true)
                {
                  'chat': c['id'],
                  'id': m['id'],
                  'at': m['created_at'],
                  'user_id': m['user_id'],
                  'user_name': m['user_name'],
                  'words': m['body'],
                },
        ];
      case 'inbox_pin':
        final c = _of(p['p_message']);
        final m = _messages(c).firstWhere((m) => m['id'] == p['p_message']);
        c['pin'] = p['p_on'] == true
            ? {
                'id': m['id'],
                'user_id': m['user_id'],
                'user_name': m['user_name'],
                'words': m['body'],
              }
            : null;
        return _reply(c);
      case 'inbox_poll_ask':
        final c = _chat(p['p_chat']);
        _messages(c).add({
          ...message(_next++, me, '${p['p_question']}', 0),
          'created_at': FakeChat.now(),
          'poll': {
            'many': p['p_many'],
            'closed': false,
            'ends': p['p_ends'],
            'hidden': p['p_hidden'],
            'open': p['p_open'],
            'options': [
              for (final o in p['p_options']! as List)
                {'text': o, 'user_ids': <int>[], 'names': <String>[]},
            ],
          },
        });
        return _reply(c);
      case 'inbox_poll_add':
        final c = _of(p['p_message']);
        final m = _messages(c).firstWhere((m) => m['id'] == p['p_message']);
        ((m['poll']! as Map)['options']! as List).add({
          'text': p['p_text'],
          'user_ids': <int>[],
          'names': <String>[],
        });
        return _reply(c);
      case 'inbox_vote':
        final c = _of(p['p_message']);
        final m = _messages(c).firstWhere((m) => m['id'] == p['p_message']);
        final options = (m['poll']! as Map)['options']! as List;
        final chosen = (p['p_choices']! as List).cast<int>();
        for (final (i, o) in options.indexed) {
          final ids = [
            for (final id in (o as Map)['user_ids']! as List)
              if (id != me) id as int,
            if (chosen.contains(i)) me,
          ];
          o['user_ids'] = ids;
          o['names'] = [for (final id in ids) staff[id]];
        }
        return _reply(c);
      case 'inbox_later':
        return _waiting(p['p_chat']);
      case 'inbox_later_add':
        later.add({
          'id': _next++,
          'chat': p['p_chat'],
          'body': p['p_body'],
          'at': p['p_at'],
          'files': const <Object?>[],
        });
        return _waiting(p['p_chat']);
      case 'inbox_later_change':
        final l = later.firstWhere((l) => l['id'] == p['p_later']);
        if (p['p_what'] == 'at') {
          l['at'] = p['p_at'];
        } else {
          later.remove(l);
        }
        return _waiting(l['chat']);
      case 'inbox_group_look':
        final c = _chat(p['p_chat']);
        if (p['p_about'] case final about?) c['about'] = about;
        return null;
      case 'inbox_office':
        if (!chats.containsKey(77)) {
          add(77, name: 'Announcements', people: [...staff.keys]);
          chats[77]!['office'] = true;
        }
        return 77;
      case 'inbox_presence':
        return {'status': status[me], 'hide_seen': hideSeen};
      case 'inbox_presence_set':
        if (p['p_status'] case final String text) {
          text.isEmpty
              ? status.remove(me)
              : status[me] = {'text': text, 'until': p['p_until']};
        }
        hideSeen = (p['p_hide_seen'] as bool?) ?? hideSeen;
        return {'status': status[me], 'hide_seen': hideSeen};
      case 'inbox_storage':
        return storage;
      case 'inbox_storage_clear':
        return storage = {...storage, 'used': 1024 * 1024, 'old': const []};
      case 'inbox_delete':
        final c = _of(p['p_message']);
        _messages(c).firstWhere((m) => m['id'] == p['p_message'])
          ..['body'] = ''
          ..['deleted'] = true
          ..['deleted_by'] = me;
        return _reply(c);
    }
    return null;
  }
}

/// An office's Inbox: a group with things shared in it, colleagues, one
/// that's put away, and two tasks.
FakeInbox sampleInbox() {
  final inbox = FakeInbox();
  Map<String, Object?> card(String kind, String link, Map<String, Object?> m) =>
      {
        'card': {'kind': kind, 'link': link, 'ok': true, ...m},
      };
  inbox
    ..add(
      1,
      name: 'Admissions',
      people: [1, 2, 3, 4],
      pinned: true,
      upto: 105,
      messages: [
        {...inbox.message(100, 1, 'Admissions', 2900), 'kind': 'group'},
        inbox.message(
          101,
          2,
          'Morning all. Who has the bank statement for this one?',
          300,
          more: card('student', 'sahub://student/s1', {
            'title': 'Devon Achieng',
            'status': 'Documents pending',
            'about': 'Canada',
            'who': 'Grace Otieno',
          }),
        ),
        inbox.message(102, 1, 'Grace has it, I saw it yesterday 👍', 296),
        inbox.message(
          103,
          3,
          'Uploaded now. I made it a task so we don’t lose it.',
          200,
          more: card('task', 'sahub://task/12', {
            'title': 'Check the bank statement and send the application',
            'status': 'in_progress',
            'review': 'none',
            'who': 'Grace Otieno',
          }),
        ),
        inbox.message(
          104,
          1,
          'Last week’s figures, for the meeting',
          90,
          more: card('revenue', 'sahub://revenue/2026-12-21/2026-12-27', {
            'from': '2026-12-21',
            'to': '2026-12-27',
            'cents': 48250000,
            'before_cents': 41000000,
            'count': 37,
          }),
        ),
        inbox.message(
          106,
          4,
          'This changes the proof of funds for January',
          12,
          more: card('news', 'sahub://news/7', {
            'title': 'New proof of funds amounts from January',
            'about': 'The amount a student must show goes up.',
            'who': 'Immigration office',
            'url': 'https://example.com/news',
          }),
        ),
        inbox.message(107, 2, 'Thanks! I’ll tell my students today.', 9),
      ],
    )
    ..add(
      2,
      people: [1, 2],
      messages: [
        inbox.message(201, 2, 'Are you in the office today?', 65),
        inbox.message(202, 1, 'Yes, until five', 60),
      ],
    )
    ..add(
      3,
      people: [1, 3],
      upto: 0,
      messages: [
        inbox.message(301, 3, 'Can you look at the new offer letter?', 1500),
      ],
    )
    ..add(
      4,
      name: 'Friday lunch',
      people: [1, 3, 4, 5],
      muted: true,
      managers: {5},
      messages: [inbox.message(401, 5, 'Pilau or chapati this week?', 4300)],
    )
    ..add(
      5,
      people: [1, 4],
      archived: true,
      messages: [inbox.message(501, 4, 'All done, thank you', 30000)],
    );
  inbox.tasks.add({
    'id': 1,
    'title': 'Follow up outstanding university application documents',
    'at': FakeInbox.ago(30),
    'unread': 2,
    'last': {
      'id': 48,
      'words': 'I moved the appointment to Thursday',
      'at': FakeInbox.ago(30),
      'kind': 'comment',
      'user_id': 2,
      'user_name': 'Ellis Ndegwa',
      'seen': false,
    },
  });
  return inbox;
}
