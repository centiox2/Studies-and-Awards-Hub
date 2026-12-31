import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart'
    show ImageProvider, MemoryImage, ResizeImage, ResizeImagePolicy;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/daily_report.dart';
import '../../../services/cloud/connection_error.dart';
import '../../../models/notify_settings.dart';
import '../../../services/alert_sound.dart';
import '../../../services/app_diagnostic_log.dart';
import '../../../services/inbox_service.dart' show leftChat;
import '../../../services/kept_notify_settings.dart';
import '../../../services/voice.dart';
import '../../../state/app_state.dart' show currentUserProvider, uiPrefProvider;
import '../../../state/app_visibility.dart';
import '../../../state/cloud_sync.dart';
import '../comment_reactions.dart' show toggledReaction;
import 'chat_source.dart';

/// A photo, file or voice message chosen here, not online yet.
class ChatFile {
  ChatFile(this.name, this.bytes, {this.voice});

  factory ChatFile.voice(VoiceNote note) =>
      ChatFile(VoiceNote.name, note.bytes, voice: note);

  final String name;
  final Uint8List bytes;
  final VoiceNote? voice;

  /// Its id once it's online (sent again, it isn't put there twice).
  int? id;

  bool get isPhoto => voice == null && ReportFile.isPhotoName(name);
}

/// A message on its way: shown at once, with a clock.
class Outgoing {
  Outgoing({
    required this.body,
    this.reply,
    this.files = const [],
    this.card,
    String? key,
    DateTime? at,
    this.problem,
  }) : key = key ?? newKey(),
       at = at ?? DateTime.now();

  /// Tried again after a lost answer, it's there once.
  final String key;
  final DateTime at;
  final String body;
  final int? reply;
  final List<ChatFile> files;

  /// The link of what's shared with it (the Inbox).
  final SharedCard? card;

  /// Why it hasn't gone (null: it's going).
  String? problem;

  /// Handed to the edits that wait on this device, which keep it.
  bool handed = false;

  /// Only words: with no connection they wait on this device.
  bool get onlyWords => files.isEmpty && card == null;

  static final _random = Random.secure();
  static String newKey() => [
    for (var i = 0; i < 12; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// A key for something that is asked for once: the same until what is
/// asked changes, or it's [done].
class OnceKey {
  String? _what;
  String _key = '';

  String of(String what) {
    if (what != _what) {
      _what = what;
      _key = Outgoing.newKey();
    }
    return _key;
  }

  void done() => _what = null;
}

/// The messages on their way or refused, by conversation: kept while the app
/// is open, also when the conversation isn't, so a photo that didn't go is
/// still there to try again. Their words are kept on this device too.
final chatOutboxProvider = Provider<ChatOutbox>((ref) {
  // Each person their own.
  final box = ChatOutbox(ref.watch(currentUserProvider.select((u) => u?.id)));
  ref.onDispose(box.dispose);
  return box;
});

class ChatOutbox extends ChangeNotifier {
  ChatOutbox(this.user) {
    unawaited(_load());
  }

  /// Whose messages these are.
  final int? user;

  final _by = <String, List<Outgoing>>{};
  bool _closed = false;

  List<Outgoing> of(String chat) => _by[chat] ?? const [];

  void add(String chat, Outgoing out) {
    (_by[chat] ??= []).add(out);
    changed();
  }

  void remove(String chat, Outgoing out) {
    final all = _by[chat];
    if (all == null || !all.remove(out)) return;
    if (all.isEmpty) _by.remove(chat);
    changed();
  }

  void changed() {
    if (_closed) return;
    // (Most are gone before that: then nothing is written.)
    _writing ??= Timer(const Duration(milliseconds: 300), _write);
    notifyListeners();
  }

  // ---- On this device, so words aren't lost when the app closes ----

  String get _key => 'chat_unsent_$user';
  Timer? _writing;
  String? _written;

  /// Its files stay behind: what is kept is only words.
  static const _lost = 'the app closed first, and only its words were kept';

  Future<void> _load() async {
    if (user == null) return;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      _written = raw;
      if (raw == null || _closed) return;
      final kept = (jsonDecode(raw) as Map).cast<String, Object?>();
      for (final MapEntry(key: chat, :value) in kept.entries) {
        _by[chat] = [
          for (final m in (value! as List).cast<Map>())
            Outgoing(
              key: '${m['key']}',
              at: DateTime.tryParse('${m['at']}'),
              body: '${m['body']}',
              reply: (m['reply'] as num?)?.toInt(),
              problem: m['more'] == true ? _lost : 'the app closed first',
            ),
          ...of(chat),
        ];
      }
      notifyListeners();
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Unsent messages not read', e, s);
    }
  }

  void _write() {
    _writing = null;
    final kept = {
      for (final MapEntry(key: chat, value: all) in _by.entries)
        if ([
              for (final o in all)
                if (!o.handed && o.body.isNotEmpty)
                  {
                    'key': o.key,
                    'at': o.at.toIso8601String(),
                    'body': o.body,
                    'reply': ?o.reply,
                    if (!o.onlyWords || o.problem == _lost) 'more': true,
                  },
            ]
            case final words when words.isNotEmpty)
          chat: words,
    };
    final text = kept.isEmpty ? null : jsonEncode(kept);
    if (user == null || text == _written) return;
    _written = text;
    unawaited(_store(text));
  }

  Future<void> _store(String? text) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await (text == null ? prefs.remove(_key) : prefs.setString(_key, text));
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Unsent messages not kept', e, s);
    }
  }

  @override
  void dispose() {
    if (_writing != null) {
      _writing!.cancel();
      _write();
    }
    _closed = true;
    super.dispose();
  }
}

/// Someone else signed in while it was on its way.
class _SomeoneElse implements Exception {
  const _SomeoneElse();
}

/// What a voice message being played is up to.
class VoiceState {
  const VoiceState(
    this.file,
    this.at, {
    this.playing = false,
    this.loading = false,
  });

  /// The file's id.
  final int file;
  final Duration at;
  final bool playing;
  final bool loading;
}

/// A conversation while it's open (a task's, or a chat of the Inbox): reads
/// it every few seconds, says what this person has seen and that they're
/// typing, and sends. Messages still on their way when it closes go all the
/// same; [say] tells the person about one that couldn't.
class ChatController extends ChangeNotifier {
  ChatController({required this.source, required this.me, required this.say}) {
    _chat = source.cached;
    _waiting = outgoing.length;
    _outbox.addListener(_sentElsewhere);
    // The bells: something new in the Inbox, or someone writing, there or
    // on a task; perhaps here.
    for (final bell in [
      if (source is InboxChatSource) inboxRingProvider,
      inboxTypingRingProvider,
    ]) {
      _heard.add(
        container.listen(bell, (_, _) {
          if (_shown && container.read(appVisibleProvider)) {
            unawaited(refresh());
          }
        }),
      );
    }
    // Back in front of it: now it's seen.
    _heard.add(
      container.listen<bool>(appInFrontProvider, (_, front) {
        if (front) _seen();
      }),
    );
    _begin();
  }

  final ChatSource source;
  ProviderContainer get container => source.container;
  final _heard = <ProviderSubscription<Object?>>[];
  final int me;
  final void Function(String text) say;

  /// How often it's read while it's on screen, and while only its number
  /// of new messages shows.
  static const every = Duration(seconds: 5);
  static const everyHidden = Duration(seconds: 15);

  int? _was;
  TaskChat? _chat;
  Object? _failed;
  Timer? _timer;
  bool _closed = false;
  bool _shown = false;
  DateTime _read = DateTime(0);
  int? _newFrom;
  int _newCount = 0;

  int? get _id => source.id;

  /// Messages can be written.
  bool get live => _id != null;

  /// Null: not read yet.
  TaskChat? get chat => _chat;
  List<ReportComment> get messages => _chat?.messages ?? const [];

  /// This person is no longer in the chat.
  bool gone = false;

  /// It has never been read and couldn't be.
  bool get unreachable => _chat == null && _failed != null;

  late final ChatOutbox _outbox = container.read(chatOutboxProvider);
  late final String _key = source.draftKey;
  List<Outgoing> get outgoing => _outbox.of(_key);
  int _waiting = 0;

  /// One sent before this was opened has gone, or was refused.
  void _sentElsewhere() {
    final fewer = outgoing.length < _waiting;
    _waiting = outgoing.length;
    _changed();
    if (fewer && !_sendingHere) unawaited(refresh());
  }

  bool _sendingHere = false;

  /// The first message that was new when it was opened, and how many were
  /// (null: none).
  int? get newFrom => _newFrom;
  int get newCount => _newCount;

  int get unread => _chat?.unread(me) ?? 0;

  /// What it's about changed (a task sent for the first time, say).
  void sourceChanged() {
    if (_id != _was) _begin();
  }

  /// Reads further back, while there is more.
  Future<void>? _older;
  bool get readingOlder => _older != null;
  Future<void> older() => _older ??= () async {
    try {
      _set(await source.older());
    } catch (e) {
      if (!_closed) say(source.describe(e));
    }
  }().whenComplete(() => _older = null);

  void _begin() {
    _timer?.cancel();
    _was = _id;
    if (_id == null) return;
    unawaited(refresh());
    _timer = Timer.periodic(every, (_) => _tick());
  }

  /// The conversation is on screen (its tab is chosen).
  set shown(bool on) {
    if (_shown == on) return;
    _shown = on;
    _caughtUp = false;
    if (!on) return;
    _seen();
    // (Not read while it's hidden, and it was asked for as it was made.)
    if (source is InboxChatSource && _chat != null) unawaited(refresh());
  }

  void _tick() {
    if (!container.read(appVisibleProvider)) return;
    // A chat in the background: the list says what's new.
    if (!_shown && source is InboxChatSource) return;
    if (!_shown && DateTime.now().difference(_read) < everyHidden) return;
    unawaited(refresh());
  }

  /// The last look at it didn't get through.
  bool missed = false;

  Future<void>? _refreshing;

  /// Reads it now. (While one is on its way, that one.)
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    if (_id == null) return;
    _read = DateTime.now();
    final typing = _typingNow;
    try {
      _set(
        await source.read(
          // Kept up while they go on writing.
          typing: typing ? true : null,
        ),
      );
      missed = false;
    } catch (e) {
      if (_left(e)) return;
      missed = true;
      // The one shown stays; asked again in a moment.
      if (_chat == null && _failed == null) {
        _failed = e;
        _changed();
      }
    }
  }

  /// When [e] says this person is no longer in the chat: nothing of it
  /// stays on screen, whatever was being asked.
  bool _left(Object e) {
    if (!leftChat(e)) return false;
    gone = true;
    _chat = null;
    _changed();
    return true;
  }

  void _set(TaskChat next) {
    final before = _chat;
    _chat = next;
    _failed = null;
    if (_shown) {
      if (_caughtUp && before != null) _sound(before, next);
      _caughtUp = true;
    }
    if (!_opened && _shown) _open();
    if (!identical(before?.messages, next.messages) ||
        before?.upto != next.upto ||
        before?.more != next.more ||
        !identical(before?.info, next.info) ||
        !_same(before?.people, next.people) ||
        !_same(before?.typing, next.typing)) {
      _changed();
    }
    _seen();
    _readLinks();
  }

  static bool _same(List<ChatPerson>? a, List<ChatPerson> b) =>
      a != null &&
      a.length == b.length &&
      a.indexed.every((x) {
        final (p, q) = (x.$2, b[x.$1]);
        return p.id == q.id &&
            p.upto == q.upto &&
            p.got == q.got &&
            p.status?.text == q.status?.text &&
            p.status?.until == q.status?.until;
      });

  /// Read since it came on screen: what comes from now on is new.
  bool _caughtUp = false;

  /// Someone else's message came while it's on screen and in front. There's
  /// no notification for that one, but its sound plays.
  void _sound(TaskChat before, TaskChat next) {
    if (identical(before.messages, next.messages) ||
        !container.read(appInFrontProvider) ||
        (next.info?.muted ?? false)) {
      return;
    }
    final last = before.messages.lastOrNull?.id ?? 0;
    if (!next.messages.reversed
        .takeWhile((m) => m.id > last)
        .any((m) => m.isMessage && !m.deleted && m.userId != me)) {
      return;
    }
    final NotifySettings? settings = keptNotifySettings(
      container.read(uiPrefProvider),
      me,
    );
    final kind = source is InboxChatSource
        ? NotificationKind.message
        : NotificationKind.comment;
    if (!(settings?.wants(kind.code) ?? true)) return;
    unawaited(container.read(alertSoundsProvider).alert(front: true));
  }

  bool _opened = false;

  /// Seen for the first time here: what was new gets its line.
  void _open() {
    final chat = _chat;
    if (chat == null) return;
    _opened = true;
    _newCount = chat.unread(me);
    if (_newCount == 0) return;
    _newFrom = chat.messages
        .firstWhere(
          (m) =>
              m.id > chat.upto && m.isMessage && !m.deleted && m.userId != me,
        )
        .id;
  }

  /// Tells the others how far this person has read.
  void _seen() {
    final chat = _chat;
    if (!_shown || _closed || _id == null || chat == null) return;
    // Behind another window it isn't read yet: the notification still comes.
    if (!container.read(appInFrontProvider)) return;
    if (!_opened) {
      _open();
      if (_newFrom != null) _changed();
    }
    final last = chat.messages.isEmpty ? 0 : chat.messages.last.id;
    // A chat marked as unread is said to be seen though nothing is new.
    if ((last <= chat.upto && _saidOpen) || last <= _told) return;
    if (last <= chat.upto && source is! InboxChatSource) return;
    _saidOpen = true;
    _told = last;
    source.read(seen: last).then(_set).catchError((Object e) {
      if (!_left(e)) _told = 0;
    });
  }

  int _told = 0;
  bool _saidOpen = false;

  // ------------------------------------------------------------- Typing ---

  DateTime _typed = DateTime(0);
  bool _saidTyping = false;
  Timer? _pause;

  bool get _typingNow =>
      DateTime.now().difference(_typed) < const Duration(seconds: 6);

  /// A letter was typed in the message box (or it was emptied).
  void typing(bool writing) {
    if (writing) {
      _typed = DateTime.now();
      if (_saidTyping) return;
      _saidTyping = true;
      _pause?.cancel();
      // Said again as long as it goes on, with each read.
      _tellTyping(true);
      _pause = Timer(const Duration(seconds: 6), _stillTyping);
    } else {
      _typed = DateTime(0);
      if (_saidTyping) _tellTyping(false);
      _saidTyping = false;
    }
  }

  void _stillTyping() {
    if (_closed || !_saidTyping) return;
    if (_typingNow) {
      _pause = Timer(const Duration(seconds: 2), _stillTyping);
    } else {
      typing(false);
    }
  }

  void _tellTyping(bool on) {
    if (_id == null) return;
    source.read(typing: on).then(_set).catchError((Object e) {
      _left(e);
    });
  }

  // ------------------------------------------------------------ Sending ---

  Future<void> _line = Future.value();

  /// Sends a message, after those before it. Words alone wait on this
  /// device when there's no connection. One that is refused stays in the
  /// conversation, with why, to be tried again.
  Future<void> send(
    String body, {
    int? reply,
    List<ChatFile> files = const [],
    SharedCard? card,
  }) {
    final out = Outgoing(
      body: body.trim(),
      reply: reply,
      files: files,
      card: card,
    );
    _outbox.add(_key, out);
    _saidTyping = false;
    _typed = DateTime(0);
    _changed();
    return _send(out);
  }

  /// Tries one that didn't go again.
  Future<void> again(Outgoing out) {
    out.problem = null;
    _outbox.changed();
    return _send(out);
  }

  void drop(Outgoing out) => _outbox.remove(_key, out);

  /// It has gone: [sent] is the conversation with it.
  void _gone(Outgoing out, TaskChat? sent) {
    _sendingHere = true;
    if (sent != null && !_closed) _set(sent);
    _outbox.remove(_key, out);
    _sendingHere = false;
    _changed();
  }

  /// Files chosen for a message that is sent later, put online first.
  Future<List<int>> filesOnline(List<ChatFile> files) async {
    for (final f in files) {
      if (!_mine) throw const _SomeoneElse();
      f.id ??= (await source.addFile(
        name: f.name,
        bytes: f.bytes,
        mime: f.voice == null ? _mime(f.name) : VoiceNote.mime,
        voiceMs: f.voice?.ms,
        wave: f.voice?.wave ?? const [],
      )).id;
    }
    return [for (final f in files) f.id!];
  }

  /// Shows [chat], the answer to something changed here.
  void show(TaskChat chat) {
    if (!_closed) _set(chat);
  }

  Future<void> _send(Outgoing out) {
    final run = _line.then((_) => _sendNow(out));
    _line = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Whoever wrote here is still the one signed in. (What waits in line
  /// may not go under the next person's name: its words are kept for them.)
  bool get _mine => container.read(currentUserProvider)?.id == _outbox.user;

  Future<void> _sendNow(Outgoing out) async {
    if (!_mine) return;
    try {
      if (out.onlyWords) {
        out.handed = true;
        // Null: it waits on this device, and shows as "Waiting to send".
        return _gone(
          out,
          await source.sendWords(out.body, reply: out.reply, key: out.key),
        );
      }
      final files = await filesOnline(out.files);
      if (!_mine) return;
      _gone(
        out,
        await source.send(
          out.body,
          reply: out.reply,
          files: files,
          key: out.key,
          card: out.card?.link,
        ),
      );
    } on _SomeoneElse {
      // Theirs to try again.
    } catch (e) {
      out.handed = false;
      _left(e);
      out.problem = isConnectionError(e) ? 'No connection' : source.describe(e);
      _outbox.changed();
      if (_closed) {
        say('A message on “${source.name}” didn’t go: ${out.problem}');
      }
    }
  }

  static String _mime(String name) =>
      switch (name.substring(name.lastIndexOf('.') + 1).toLowerCase()) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'gif' => 'image/gif',
        'webp' => 'image/webp',
        'pdf' => 'application/pdf',
        _ => '',
      };

  // ------------------------------------------------------------ Changes ---

  Future<void> edit(ReportComment m, String body) async =>
      _set(await source.edit(m.id, body));

  Future<void> delete(Iterable<ReportComment> all) async {
    try {
      _set(await source.delete([for (final m in all) m.id]));
    } catch (_) {
      // Some of them may be gone already.
      unawaited(refresh());
      rethrow;
    }
  }

  Future<void> forward(
    Iterable<ReportComment> all, {
    List<int> chats = const [],
    List<int> tasks = const [],
  }) async {
    final messages = [for (final m in all) m.id];
    await source.forward(
      messages,
      chats: chats,
      tasks: tasks,
      key: _forwarding.of('$messages $chats $tasks'),
    );
    _forwarding.done();
  }

  final _forwarding = OnceKey();

  Future<Uint8List> fileBytes(ReportFile f) => source.fileBytes(f.id);

  /// Reactions on their way (message and emoji): a second press waits.
  final _reacting = <String>{};
  final _own = <int, Set<String>>{};

  /// [m] with the reactions this person has just pressed.
  ReportComment shownAs(ReportComment m) {
    var out = m;
    for (final emoji in _own[m.id] ?? const <String>{}) {
      out = toggledReaction(out, emoji, me);
    }
    return out;
  }

  /// Adds or takes back [emoji], shown at once.
  Future<void> react(ReportComment m, String emoji) async {
    final which = '${m.id}:$emoji';
    if (_id == null || !_reacting.add(which)) return;
    void press(bool on) {
      final of = _own.putIfAbsent(m.id, () => {});
      on ? of.add(emoji) : of.remove(emoji);
      if (of.isEmpty) _own.remove(m.id);
    }

    press(true);
    _changed();
    try {
      final next = await source.react(m.id, emoji);
      press(false);
      _set(next);
      _changed();
    } catch (e) {
      press(false);
      _changed();
      say(source.describe(e));
    } finally {
      _reacting.remove(which);
    }
  }

  // -------------------------------------------------------------- Links ---

  static final _link = RegExp(r'https?://[^\s<>"]+');

  /// Links asked for on this device: the message's id and the address (one
  /// that is changed is asked for again).
  static final _askedLinks = <String>{};

  /// Has the server read the pages newer messages link to (it reads each
  /// one once; the site is never asked from here).
  void _readLinks() {
    final since = DateTime.now().subtract(const Duration(days: 7));
    final ask = <int>[];
    for (final m in messages.reversed) {
      // The rest with the next read.
      if (ask.length == 5 || m.createdAt.isBefore(since)) break;
      if (m.link != null || !m.isMessage || m.deleted) continue;
      final url = _link.stringMatch(m.body);
      if (url != null && _askedLinks.add('${source.draftKey} ${m.id} $url')) {
        ask.add(m.id);
      }
    }
    for (final id in ask) {
      unawaited(() async {
        try {
          final found = await container
              .read(cloudSyncProvider.notifier)
              .callEdgeAsUser('link-preview', source.pageOf(id));
          if (found is Map && found['read'] == true && !_closed) {
            await refresh();
          }
        } catch (_) {
          // Shown as a plain link.
        }
      }());
    }
  }

  // ------------------------------------------------------------- Photos ---

  /// Photos shown, the last used last. They're kept as they came (small);
  /// the least used go once there are more than [_photoRoom] bytes.
  final _photos = <String, (ImageProvider, int)>{};
  final _fetching = <String, Future<ImageProvider?>>{};
  static const _photoRoom = 12 * 1024 * 1024;

  /// The pixels a photo in the conversation is drawn at, at most.
  static const photoWidth = 720;

  ImageProvider? photoNow(String key) {
    final had = _photos.remove(key);
    if (had != null) _photos[key] = had;
    return had?.$1;
  }

  Future<ImageProvider?> photo(ReportFile f) =>
      _photo('f${f.id}', () => source.fileBytes(f.id));

  Future<ImageProvider?> linkPicture(ReportComment m) =>
      _photo('l${m.link!.url}', () => source.linkPicture(m.id));

  Future<ImageProvider?> _photo(
    String key,
    Future<Uint8List?> Function() load,
  ) async {
    if (photoNow(key) case final had?) return had;
    final run = _fetching[key] ??= () async {
      final bytes = await load();
      if (bytes == null || _closed) return null;
      final image = ResizeImage(
        MemoryImage(bytes),
        width: photoWidth,
        height: photoWidth,
        policy: ResizeImagePolicy.fit,
      );
      _photos[key] = (image, bytes.length);
      var all = _photos.values.fold(0, (sum, p) => sum + p.$2);
      while (all > _photoRoom && _photos.length > 1) {
        final (old, size) = _photos.remove(_photos.keys.first)!;
        unawaited(old.evict());
        all -= size;
      }
      return image;
    }().whenComplete(() => _fetching.remove(key));
    return run;
  }

  // -------------------------------------------------------------- Voice ---

  /// The voice message being played (null: none).
  final voice = ValueNotifier<VoiceState?>(null);
  VoicePlayer? _player;

  Future<void> playVoice(ReportFile f) async {
    final now = voice.value;
    if (now != null && now.file == f.id) {
      if (now.loading) return;
      if (now.playing) {
        await _player?.pause();
        voice.value = VoiceState(f.id, now.at);
      } else {
        await _player?.resume();
        await _player?.speed(voiceSpeed.value);
        voice.value = VoiceState(f.id, now.at, playing: true);
      }
      return;
    }
    voice.value = VoiceState(f.id, Duration.zero, loading: true);
    try {
      final player = _player ??= _makePlayer();
      if (now?.playing ?? false) await player.pause();
      final bytes = await source.fileBytes(f.id);
      // Another one was pressed meanwhile, or it was closed.
      if (_closed || voice.value?.file != f.id) return;
      await player.play(bytes);
      if (voiceSpeed.value != 1) await player.speed(voiceSpeed.value);
      if (_closed || voice.value?.file != f.id) return;
      voice.value = VoiceState(f.id, Duration.zero, playing: true);
    } catch (e) {
      if (_closed) return;
      if (voice.value?.file == f.id) voice.value = null;
      say(
        isConnectionError(e)
            ? 'Couldn’t reach the voice message. Check the connection.'
            : 'This voice message couldn’t be played.',
      );
    }
  }

  /// How fast voice messages play, until the app is closed.
  static final voiceSpeed = ValueNotifier<double>(1);

  /// 1×, 1.5×, 2× and back.
  Future<void> nextVoiceSpeed() async {
    voiceSpeed.value = switch (voiceSpeed.value) {
      1 => 1.5,
      1.5 => 2,
      _ => 1,
    };
    // (Setting it on one that's paused would start it on some phones.)
    if (voice.value?.playing ?? false) await _player?.speed(voiceSpeed.value);
  }

  VoicePlayer _makePlayer() {
    final player = container.read(voicePlayerProvider)();
    player.positions.listen((at) {
      final now = voice.value;
      if (_closed || now == null || !now.playing) return;
      voice.value = VoiceState(now.file, at, playing: true);
    });
    player.ended.listen((_) {
      if (!_closed) voice.value = null;
    });
    return player;
  }

  Future<void> seekVoice(ReportFile f, double part) async {
    final now = voice.value;
    if (now == null || now.file != f.id || now.loading) return;
    final to = Duration(milliseconds: ((f.voiceMs ?? 0) * part).round());
    voice.value = VoiceState(f.id, to, playing: now.playing);
    await _player?.seek(to);
  }

  /// Recording: what's playing would be recorded too.
  Future<void> hushVoice() async {
    final now = voice.value;
    if (now == null || !now.playing) return;
    await _player?.pause();
    voice.value = VoiceState(now.file, now.at);
  }

  void _changed() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    if (_saidTyping) _tellTyping(false);
    _closed = true;
    _outbox.removeListener(_sentElsewhere);
    for (final h in _heard) {
      h.close();
    }
    _timer?.cancel();
    source.closed();
    _pause?.cancel();
    unawaited(_player?.dispose());
    for (final (image, _) in _photos.values) {
      unawaited(image.evict());
    }
    _photos.clear();
    voice.dispose();
    super.dispose();
  }
}
