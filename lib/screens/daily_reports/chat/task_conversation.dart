import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../database/fast_dates.dart' show midnightOf;
import '../../../design/app_theme.dart';
import '../../../models/daily_report.dart';
import '../../../services/edit_queue.dart';
import '../../../widgets/emoji_sheet.dart';
import '../../../widgets/kept_pages.dart';
import '../../../widgets/motion.dart';
import '../../../widgets/parts/parts.dart';
import '../file_actions.dart';
import '../file_preview.dart';
import '../report_style.dart';
import 'chat_bubble.dart';
import 'chat_composer.dart';
import 'chat_controller.dart';
import 'chat_motion.dart';
import 'chat_poll.dart';
import 'chat_source.dart';
import 'chat_style.dart';
import 'chat_wallpaper.dart';
import 'forward_dialog.dart';
import 'message_info.dart';
import 'send_later.dart';
import '../../../l10n/words.dart';
import '../../../models/dates.dart';

/// "Mike", "Mike and Ian", "Mike, Ian and Ada".
String namesText(List<String> names) => names.length < 2
    ? names.join()
    : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

String _first(String name) {
  final n = name.trim();
  return n.isEmpty ? 'Someone' : n.split(RegExp(r'\s+')).first;
}

/// "Mike is typing…"; null when nobody is.
String? typingText(TaskChat? chat) {
  final typing = [
    for (final p in chat?.typing ?? const <ChatPerson>[]) _first(p.name),
  ];
  return typing.isEmpty
      ? null
      : '${namesText(typing)} ${typing.length == 1 ? 'is' : 'are'} typing…';
}

/// What happened in a group, in a line. [who]: "You" or their first name;
/// [mine]: the person reading did it.
String groupEventText(CommentKind kind, String who, String what) {
  final names = namesText([
    for (final n in what.split(','))
      if (n.trim().isNotEmpty) _first(n),
  ]);
  return switch (kind) {
    CommentKind.groupMade => '$who made the group “$what”',
    CommentKind.groupRenamed => '$who named the group “$what”',
    CommentKind.groupAdded => '$who added $names',
    CommentKind.groupRemoved => '$who removed $names',
    CommentKind.groupManager => '$who made $names a manager',
    CommentKind.groupMember => '$names is no longer a manager',
    CommentKind.groupLeft => '$who left the group',
    _ => '',
  };
}

/// Who is in the conversation, and who is typing.
class ChatHeader extends StatelessWidget {
  const ChatHeader({super.key, required this.controller, this.named = true});

  final ChatController controller;

  /// Says it's the conversation (not under a tab that says so).
  final bool named;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final people = controller.chat?.people ?? const <ChatPerson>[];
        final others = [
          for (final p in people)
            if (p.id != controller.me) p,
        ];
        final names = [
          if (others.length < people.length) 'You',
          for (final p in others) _first(p.name),
        ];
        final typing = typingText(controller.chat);
        final faces = others.take(3).toList();
        final size = named ? 34.0 : 28.0;
        final step = named ? 25.0 : 20.0;
        return Container(
          key: const ValueKey('chat-header'),
          // In line with the title over it, or with the messages' edge.
          padding: EdgeInsets.fromLTRB(named ? 18 : 16, 9, 16, 9),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              if (faces.isNotEmpty) ...[
                SizedBox(
                  width: size + step * (faces.length - 1),
                  height: size,
                  child: Stack(
                    children: [
                      for (final (i, p) in faces.indexed)
                        Positioned(
                          left: step * i,
                          child: DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: c.surface, width: 1.5),
                            ),
                            child: PersonFace(p.name, size: size),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 11),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (named)
                      TrText(
                        'Conversation',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    Text.rich(
                      TextSpan(
                        children: [
                          // Whoever is typing takes the names' place: there
                          // is rarely room for both.
                          if (typing == null)
                            TextSpan(
                              text: names.length == 1 && others.isEmpty
                                  ? 'Only you so far'
                                  : namesText(names),
                            )
                          else
                            TextSpan(
                              text: typing,
                              style: TextStyle(
                                color: StateColors.approved(theme),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                      key: const ValueKey('chat-people'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// More that can be done with a message (the Inbox: make a task of it).
class ChatAction {
  const ChatAction(this.id, this.icon, this.label, this.run);

  final String id;
  final IconData icon;
  final String label;
  final void Function(ReportComment m) run;
}

/// A conversation, a task's or a chat's: its messages from the newest up,
/// what happened between them, and the message box.
class ChatConversation extends ConsumerStatefulWidget {
  const ChatConversation({
    super.key,
    required this.controller,
    required this.meta,
    required this.admin,
    this.task,
    this.actions = const [],
    this.share,
    this.goTo,
    this.goToTurn = 0,
  });

  final ChatController controller;
  final ReportsMeta meta;

  /// May delete anyone's message (an admin on a task, a group's manager).
  final bool admin;

  /// The task it's about (null: a chat of the Inbox).
  final ActivityReport? task;

  /// More for each message's menu.
  final List<ChatAction> actions;

  /// Things of the app that can be put with a message.
  final ChatShare? share;

  /// A message to open at.
  final int? goTo;

  /// Another number: gone to again, also when it's the same message.
  final int goToTurn;

  @override
  ConsumerState<ChatConversation> createState() => _ChatConversationState();
}

/// One thing in the list, from the oldest to the newest.
sealed class _Item {}

class _Chip extends _Item {
  _Chip(this.text, {this.key, this.strong = false, this.line = false, this.at});
  final String text;
  final Key? key;
  final bool strong;

  /// With a line on each side: what's new starts here.
  final bool line;
  final DateTime? at;
}

/// Something somebody said: several within a few minutes go together.
sealed class _Spoken extends _Item {
  _Spoken(this.who, this.at);
  final int who;
  final DateTime at;
  bool first = true;
  bool last = true;

  /// Whether [next] goes on from this one.
  bool goesOn(_Spoken next) =>
      next.who == who && next.at.difference(at).inMinutes < 5;
}

class _Said extends _Spoken {
  _Said(this.m) : super(m.userId ?? 0, m.createdAt);
  final ReportComment m;
}

/// Older messages are on their way.
class _Older extends _Item {}

class _Leaving extends _Spoken {
  _Leaving(this.out, int me) : super(me, out.at);
  final Outgoing out;
}

class _Queued extends _Spoken {
  _Queued(this.edit, int me) : super(me, edit.at);
  final QueuedEdit edit;
}

class _ChatConversationState extends ConsumerState<ChatConversation> {
  final _scroll = ScrollController();
  final _composer = GlobalKey<ChatComposerState>();
  final _spots = <int, GlobalKey>{};
  bool _away = false;
  bool _dragging = false;

  /// The newest message there was as they scrolled away from the end.
  int _awayFrom = 0;

  // What comes while it's on screen moves into place, once.
  int? _newest;
  final _sent = <String>{};
  final _fresh = <Object>{};

  /// The day of what's at the top, over the messages while they're
  /// scrolled (null: not shown).
  final _dayOver = ValueNotifier<String?>(null);
  Timer? _dayGone;
  DateTime _dayAt = DateTime(0);
  final _area = GlobalKey();

  /// The message just gone to.
  int? _lit;
  Timer? _dim;

  ChatController get _chat => widget.controller;
  ReportsMeta get _meta => widget.meta;

  /// The chat of the Inbox this is (null: a task's conversation).
  InboxChatSource? get _inbox => switch (_chat.source) {
    final InboxChatSource s => s,
    _ => null,
  };
  ChatInfo? get _info => _chat.chat?.info;

  /// The messages chosen, to do something with all of them (null: none are
  /// being chosen).
  Set<int>? _picked;

  /// As many as can be sent on at once.
  static const _mostPicked = 30;

  /// Those chosen that are still there, in the order they were said.
  List<ReportComment> get _chosen => [
    for (final m in _chat.messages)
      if ((_picked?.contains(m.id) ?? false) && m.isMessage && !m.deleted) m,
  ];

  void _pick(int id) {
    final had = _picked ?? const <int>{};
    if (!had.contains(id) && _chosen.length >= _mostPicked) {
      return _chat.say('$_mostPicked messages at most.');
    }
    setState(() {
      _picked = had.contains(id)
          ? {
              for (final x in had)
                if (x != id) x,
            }
          : {...had, id};
    });
  }

  void _stopPicking() => setState(() => _picked = null);

  bool get _isGroup => _chat.chat?.info?.isGroup ?? true;

  static final _dayName = Dates.longDay;
  static final _dayYear = Dates.longDayYear;
  static final _time = Dates.time;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final away = _scroll.hasClients && _scroll.offset > 300;
      if (away != _away) {
        _awayFrom = _chat.messages.lastOrNull?.id ?? 0;
        setState(() => _away = away);
      }
      _showDay();
      if (_scroll.hasClients) _older();
    });
    if (widget.goTo case final id?) _whenRead(() => _goTo(id));
  }

  @override
  void didUpdateWidget(ChatConversation old) {
    super.didUpdateWidget(old);
    if (widget.goTo case final id?
        when id != old.goTo || widget.goToTurn != old.goToTurn) {
      _whenRead(() => _goTo(id));
    }
  }

  /// Runs [what] once the conversation is there.
  void _whenRead(VoidCallback what) {
    void run() => WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) what();
    });
    if (_chat.chat != null) return run();
    void wait() {
      if (_chat.chat == null) return;
      _chat.removeListener(wait);
      run();
    }

    _chat.addListener(wait);
  }

  /// Near the oldest message shown: the ones before it are read.
  void _older() {
    final p = _scroll.position;
    if (p.pixels < p.maxScrollExtent - 600) return;
    if (!(_chat.chat?.more ?? false) || _chat.readingOlder) return;
    unawaited(_chat.older());
  }

  @override
  void dispose() {
    _dim?.cancel();
    _dayGone?.cancel();
    _dayOver.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// To the newest message: from far back it starts near the end, so it
  /// never runs past everything in between.
  void _toEnd() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final time = Motion.of(context, Motion.slow);
    if (time == Duration.zero || p.pixels <= 0) return _scroll.jumpTo(0);
    final near = p.viewportDimension;
    if (p.pixels > near) _scroll.jumpTo(near);
    unawaited(_scroll.animateTo(0, duration: time, curve: Motion.curve));
  }

  /// Others' messages that came since they scrolled away from the end.
  int get _below => !_away
      ? 0
      : _chat.messages.reversed
            .takeWhile((m) => m.id > _awayFrom)
            .where((m) => m.isMessage && !m.deleted && m.userId != _meta.myId)
            .length;

  /// Those of [_spots] on screen now, and how far down their top is.
  Iterable<(int, double, double)> _onScreen() sync* {
    final area = _area.currentContext?.findRenderObject();
    if (area is! RenderBox || !area.hasSize) return;
    for (final MapEntry(:key, :value) in _spots.entries) {
      final box = value.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: area).dy;
      if (top + box.size.height < 0 || top > area.size.height) continue;
      yield (key, top, box.size.height);
    }
  }

  void _showDay() {
    if (!_away) {
      _dayGone?.cancel();
      _dayOver.value = null;
      return;
    }
    final now = DateTime.now();
    if (now.difference(_dayAt) < const Duration(milliseconds: 80)) return;
    _dayAt = now;
    int? top;
    var least = double.infinity;
    for (final (id, at, _) in _onScreen()) {
      if (at < least) (top, least) = (id, at);
    }
    final m = _chat.messages.where((m) => m.id == top).firstOrNull;
    if (m == null) return;
    final d = m.createdAt;
    _dayOver.value = _day(midnightOf(d));
    _dayGone?.cancel();
    _dayGone = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) _dayOver.value = null;
    });
  }

  /// Notes what is new since the last time the list was built.
  void _arrived() {
    final last = _chat.messages.lastOrNull?.id ?? 0;
    final had = _newest;
    _newest = last > (had ?? 0) ? last : had ?? 0;
    final sent = [
      for (final o in _chat.outgoing)
        if (_sent.add(o.key)) o.key,
    ];
    if (had == null) return;
    final came = [
      for (final m in _chat.messages.reversed.takeWhile((m) => m.id > had))
        // One's own has been on screen since it was sent.
        if (m.userId != _meta.myId) m.id,
    ];
    if (came.isEmpty && sent.isEmpty) return;
    if (_away) return _stay();
    // Many at once (back after a while): they're simply there.
    if (came.length + sent.length > 3) return;
    _fresh.addAll([...came, ...sent]);
    WidgetsBinding.instance.addPostFrameCallback((_) => _fresh.clear());
  }

  /// Something came under what's being read further up: that stays where it
  /// is on the screen.
  void _stay() {
    final seen = _onScreen().firstOrNull;
    if (seen == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final area = _area.currentContext?.findRenderObject();
      final box = _spots[seen.$1]?.currentContext?.findRenderObject();
      if (area is! RenderBox || box is! RenderBox || !box.attached) return;
      final moved = seen.$2 - box.localToGlobal(Offset.zero, ancestor: area).dy;
      if (moved.abs() < 1) return;
      _scroll.jumpTo(
        (_scroll.offset + moved).clamp(0, _scroll.position.maxScrollExtent),
      );
    });
  }

  // ------------------------------------------------------------- People ---

  String _who(int? id, String name) =>
      id != null && id == _meta.myId ? 'You' : _first(name);

  /// The others here, whom your messages are for.
  List<ChatPerson> get _others =>
      ChatPerson.others(_chat.chat?.people ?? const [], _meta.myId);

  /// Those of them who have seen [m].
  List<ChatPerson> _seenBy(ReportComment m) => [
    for (final p in _others)
      if (p.upto >= m.id) p,
  ];

  /// How far your message [m] has got with all of them.
  ChatTick _tickOf(ReportComment m) {
    final others = _others;
    return others.isEmpty || others.any((p) => p.got < m.id && p.upto < m.id)
        ? ChatTick.sent
        : others.any((p) => p.upto < m.id)
        ? ChatTick.got
        : ChatTick.seen;
  }

  /// What [s] shows of how far it has got (others' messages: nothing).
  ChatTick _tickFor(_Spoken s) => switch (s) {
    _Said(:final m) =>
      m.userId != _meta.myId || _chat.shownAs(m).deleted
          ? ChatTick.none
          : _tickOf(m),
    _Queued(:final edit) =>
      edit.error == null ? ChatTick.waiting : ChatTick.failed,
    _Leaving(:final out) =>
      out.problem == null ? ChatTick.waiting : ChatTick.failed,
  };

  String _seenText(ReportComment m) {
    final others = _others.length;
    if (others == 0) return '';
    final seen = _seenBy(m);
    return seen.isEmpty
        ? (_tickOf(m) == ChatTick.got
              ? 'Reached ${others > 1 ? 'everyone' : _first(_others.first.name)}, not seen yet'
              : 'Not seen yet')
        : seen.length == others && seen.length > 1
        ? 'Seen by everyone'
        : 'Seen by ${namesText([for (final p in seen) _first(p.name)])}';
  }

  // -------------------------------------------------------------- Items ---

  String _day(DateTime d) {
    final today = _meta.today;
    if (d == today) return 'Today';
    if (d == DateTime(today.year, today.month, today.day - 1)) {
      return 'Yesterday';
    }
    return (d.year == today.year ? _dayName : _dayYear).format(d);
  }

  /// What happened to the task, in a line.
  String _event(ReportComment m) {
    final who = _who(m.userId, m.userName);
    final what = m.body.trim();
    return switch (m.kind) {
      CommentKind.submitted => '$who sent it for review',
      CommentKind.approved => '$who approved it',
      CommentKind.returned => '$who returned it',
      CommentKind.dueChanged =>
        what == 'no due date'
            ? '$who took the due date off'
            : '$who moved the due date to $what',
      CommentKind.snoozed => '$who snoozed it until $what',
      CommentKind.helpersAdded => '$who added ${_names(what)}',
      CommentKind.helpersRemoved =>
        '${_names(what)} no longer ${what.contains(',') ? 'help' : 'helps'}',
      CommentKind.comment => '',
      _ => groupEventText(m.kind, who, what),
    };
  }

  static String _names(String list) => namesText([
    for (final n in list.split(','))
      if (n.trim().isNotEmpty) _first(n),
  ]);

  List<_Item> _items(List<QueuedEdit> queued) {
    final t = widget.task;
    final out = <_Item>[if (_chat.chat?.more ?? false) _Older()];
    DateTime? day;
    void onDay(DateTime at) {
      final d = midnightOf(at);
      if (d == day) return;
      day = d;
      out.add(_Chip(_day(d), strong: true));
    }

    if (t?.createdAt case final at? when t != null) {
      onDay(at);
      final owner = t.userId == _meta.myId ? 'you' : _first(t.userName);
      out.add(
        _Chip(
          t.isAssigned
              ? '${_who(t.assignedBy, t.assignedByName.isEmpty ? _meta.nameOf(t.assignedBy) : t.assignedByName)} assigned this to $owner'
              : '${_who(t.userId, t.userName)} created this task',
          key: const ValueKey('timeline-created'),
          at: at,
        ),
      );
    }
    for (final m in _chat.messages) {
      onDay(m.createdAt);
      if (_chat.newFrom == m.id) {
        out.add(
          _Chip(
            _chat.newCount == 1
                ? '1 new message'
                : '${_chat.newCount} new messages',
            key: const ValueKey('chat-new'),
            strong: true,
            line: true,
          ),
        );
      }
      if (!m.isMessage) {
        out.add(
          _Chip(
            _event(m),
            key: ValueKey('timeline-${m.kind.name}-${m.id}'),
            at: m.createdAt,
          ),
        );
        // A reviewer's note is something they said.
        final said =
            (m.kind == CommentKind.returned ||
                m.kind == CommentKind.approved) &&
            m.body.trim().isNotEmpty;
        if (!said) continue;
      }
      out.add(_Said(m));
    }
    final me = _meta.myId;
    for (final q in queued) {
      onDay(q.at);
      out.add(_Queued(q, me));
    }
    for (final o in _chat.outgoing) {
      onDay(o.at);
      out.add(_Leaving(o, me));
    }
    for (var i = 1; i < out.length; i++) {
      if ((out[i - 1], out[i]) case (final _Spoken a, final _Spoken b)
          when a.goesOn(b)) {
        b.first = false;
        // (One that got less far, or further, says so itself.)
        a.last = _tickFor(a) != _tickFor(b);
      }
    }
    return out;
  }

  // ------------------------------------------------------------ Actions ---

  Future<void> _view(ReportFile f) async {
    if (previewKindOf(f.openName) == PreviewKind.none) {
      await _do(() async {
        await openReportFile(f, await _chat.fileBytes(f));
      }, 'Couldn’t open ${f.name}.');
      return;
    }
    await showFilePreview(
      context,
      file: f,
      load: () => _chat.fileBytes(f),
      onOpen: (bytes) => openReportFile(f, bytes),
      onSave: (bytes) => saveReportFile(f, bytes),
    );
  }

  Future<void> _save(ReportFile f) => _do(() async {
    final bytes = await _chat.fileBytes(f);
    await saveReportFile(f, bytes);
  }, 'Couldn’t save ${f.name}.');

  /// Does [what]; what went wrong is said at the bottom of the app.
  Future<bool> _do(Future<void> Function() what, [String? problem]) async {
    try {
      await what();
      return true;
    } catch (e) {
      final why = _chat.source.describe(e);
      _chat.say(problem == null ? why : '$problem $why');
      return false;
    }
  }

  Future<void> _delete(List<ReportComment> all) async {
    final m = all.first;
    final one = all.length == 1;
    final mine = m.userId == _meta.myId;
    final sure = await askToDelete(
      context,
      title: one ? 'Delete this message?' : 'Delete ${all.length} messages?',
      what:
          '${!one
              ? 'They’re'
              : mine
              ? 'It’s'
              : 'What ${_first(m.userName)} sent is'} deleted '
          'for everyone, with ${one ? 'its' : 'their'} files. This can’t be '
          'undone.',
      action: one ? 'Delete message' : 'Delete messages',
      actionKey: const ValueKey('chat-delete-go'),
    );
    if (!sure || !mounted) return;
    if (await _do(() => _chat.delete(all)) && mounted) _stopPicking();
  }

  /// What's chosen, as words: with who said it and when, when there are
  /// several.
  Future<void> _copy(List<ReportComment> all) async {
    final at = DateFormat('d MMM HH:mm');
    await Clipboard.setData(
      ClipboardData(
        text: all.length == 1
            ? _words(all.single)
            : [
                for (final m in all)
                  '${m.userName}, ${at.format(m.createdAt)}\n${_words(m)}',
              ].join('\n\n'),
      ),
    );
    _chat.say('Copied');
    if (mounted) _stopPicking();
  }

  /// A message as words: a poll with its answers.
  static String _words(ReportComment m) => m.body.trim().isEmpty
      ? _short(m)
      : [
          m.body,
          for (final o in m.poll?.options ?? const <PollOption>[])
            '• ${o.text}',
        ].join('\n');

  Future<void> _star(List<ReportComment> all, {required bool on}) async {
    final inbox = _inbox;
    if (inbox == null) return;
    if (await _do(
          () async => _chat.show(
            await inbox.service.star(inbox.id, [
              for (final m in all) m.id,
            ], on: on),
          ),
        ) &&
        mounted) {
      _stopPicking();
    }
  }

  Future<void> _keepAtTop(int id, {required bool on}) async {
    final inbox = _inbox;
    if (inbox == null) return;
    await _do(
      () async => _chat.show(await inbox.service.pin(inbox.id, id, on: on)),
    );
  }

  Future<void> _endPoll(ReportComment m) async {
    final inbox = _inbox;
    if (inbox == null) return;
    await _do(
      () async => _chat.show(await inbox.service.closePoll(inbox.id, m.id)),
    );
  }

  Future<void> _later() async {
    final inbox = _inbox;
    if (inbox == null) return;
    final changed = await showLater(
      context,
      service: inbox.service,
      chat: inbox.id,
    );
    if (changed && mounted) await _chat.refresh();
  }

  Future<void> _whoSaw(ReportComment m) {
    final others = _others;
    return showMessageInfo(
      context,
      words: _short(m),
      seen: _seenBy(m),
      reached: [
        for (final p in others)
          if (p.upto < m.id && p.got >= m.id) p,
      ],
      notYet: [
        for (final p in others)
          if (p.upto < m.id && p.got < m.id) p,
      ],
    );
  }

  Future<void> _forward(List<ReportComment> all) async {
    final source = _chat.source;
    final to = await pickForward(
      context,
      exceptTask: source is TaskChatSource ? source.id : null,
      exceptChat: source is InboxChatSource ? source.id : null,
    );
    if (to == null || to.names.isEmpty) return;
    if (await _do(() => _chat.forward(all, chats: to.chats, tasks: to.tasks))) {
      final what = all.length == 1 ? '' : '${all.length} messages ';
      _chat.say(
        to.names.length == 1
            ? _sentence('${what}forwarded to “${to.names.single}”')
            : _sentence('${what}forwarded to ${to.names.length} conversations'),
      );
      if (mounted) _stopPicking();
    }
  }

  static String _sentence(String s) =>
      '${s.substring(0, 1).toUpperCase()}${s.substring(1)}';

  /// What can be done with [m], at [at].
  Future<void> _menu(ReportComment m, Offset at) async {
    final mine = m.userId == _meta.myId;
    final area =
        Overlay.of(context, rootOverlay: true).context.findRenderObject()!
            as RenderBox;
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    PopupMenuItem<String> item(
      String what,
      IconData icon,
      String label, {
      Color? color,
    }) => PopupMenuItem(
      key: ValueKey('chat-$what-${m.id}'),
      value: what,
      height: Dt.menuRow,
      child: Row(
        children: [
          Icon(icon, size: 18, color: color ?? c.textSecondary),
          const SizedBox(width: 12),
          Text(label, style: color == null ? null : TextStyle(color: color)),
        ],
      ),
    );
    final seen = mine ? _seenText(m) : '';
    final picked = await showMenu<String>(
      context: context,
      useRootNavigator: true,
      position: RelativeRect.fromRect(at & Size.zero, Offset.zero & area.size),
      items: [
        _ReactRow(_chat.shownAs(m), _meta.myId),
        item('reply', Icons.reply_rounded, 'Reply'),
        if (m.body.trim().isNotEmpty) item('copy', Icons.copy_rounded, 'Copy'),
        item('forward', Icons.shortcut_rounded, 'Forward'),
        if (_inbox != null) ...[
          item(
            'star',
            m.starred ? AppIcons.starred : AppIcons.star,
            m.starred ? 'Take off its star' : 'Star',
          ),
          if (_info?.write ?? false)
            item(
              'top',
              Icons.push_pin_outlined,
              _info?.pin?.id == m.id ? 'Take off the top' : 'Keep at the top',
            ),
        ],
        item('select', Icons.checklist_rounded, 'Select'),
        if (m.files.any((f) => !f.gone))
          item(
            'save',
            Icons.download_rounded,
            m.files.length == 1 ? 'Save a copy' : 'Save copies',
          ),
        if (m.poll case final poll?
            when !poll.over(DateTime.now()) && (mine || widget.admin))
          item('end', Icons.how_to_vote_outlined, 'End the poll'),
        for (final a in widget.actions) item(a.id, a.icon, a.label),
        if (mine && !m.forwarded && m.poll == null)
          item('edit', Icons.edit_outlined, 'Edit'),
        if (mine || widget.admin)
          item(
            'delete',
            Icons.delete_outline_rounded,
            'Delete',
            color: c.negativeFg,
          ),
        if (mine && _others.length > 1)
          item('info', Icons.info_outline_rounded, 'Who has seen it'),
        if (seen.isNotEmpty) ...[
          const PopupMenuDivider(height: 9),
          PopupMenuItem(
            enabled: false,
            height: 30,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: Text(
                seen,
                key: const ValueKey('chat-seen-by'),
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
            ),
          ),
        ],
      ],
    );
    if (picked == null || !mounted) return;
    switch (picked) {
      case 'reply':
        _composer.currentState?.reply(m);
      case 'copy':
        await _copy([m]);
      case 'forward':
        await _forward([m]);
      case 'star':
        await _star([m], on: !m.starred);
      case 'top':
        await _keepAtTop(m.id, on: _info?.pin?.id != m.id);
      case 'select':
        _pick(m.id);
      case 'end':
        await _endPoll(m);
      case 'save':
        for (final f in m.files) {
          if (!f.gone) await _save(f);
        }
      case 'edit':
        _composer.currentState?.edit(m);
      case 'delete':
        await _delete([m]);
      case 'info':
        await _whoSaw(m);
      case _ReactRow.more:
        final emoji = await showMenu<String>(
          context: context,
          useRootNavigator: true,
          position: RelativeRect.fromRect(
            at & Size.zero,
            Offset.zero & area.size,
          ),
          constraints: const BoxConstraints(),
          items: [_AllReactions(m.id)],
        );
        if (emoji != null && mounted) await _chat.react(m, emoji);
      default:
        final more = widget.actions.where((a) => a.id == picked).firstOrNull;
        if (more != null) return more.run(m);
        await _chat.react(m, picked);
    }
  }

  static String _short(ReportComment m) => shortMessage(
    body: m.body,
    deleted: m.deleted,
    files: [
      for (final f in m.files)
        (name: f.name, photo: f.isPhoto, voiceMs: f.voiceMs),
    ],
    card: m.card,
  );

  /// Up in an empty message box: their last message, to put right.
  void _editLast() {
    final m = _chat.messages.reversed
        .where((m) => m.isMessage && !m.deleted && m.userId == _meta.myId)
        .firstOrNull;
    if (m != null && !m.forwarded && m.poll == null) {
      _composer.currentState?.edit(m);
    }
  }

  /// Goes to message [id], further up. Only what's near the screen is laid
  /// out, so it goes up a screen at a time until it's there.
  Future<void> _goTo(int id) async {
    // One from further back: read until it's there.
    bool there() => _chat.messages.any((m) => m.id == id);
    for (var i = 0; !there() && i < 20; i++) {
      final had = _chat.messages.firstOrNull?.id;
      if (!(_chat.chat?.more ?? false) || had == null || id > had) break;
      await _chat.older();
      if (!mounted || _chat.messages.firstOrNull?.id == had) break;
    }
    // Newer than what's kept from the last time: read until it's in. (The
    // first look may have been asked before it was sent.)
    for (var i = 0; !there() && i < 3; i++) {
      if (!mounted || id <= (_chat.messages.lastOrNull?.id ?? 0)) break;
      if (i > 0) await Future<void>.delayed(const Duration(milliseconds: 500));
      if (mounted) await _chat.refresh();
    }
    if (!mounted || _chat.gone) return;
    if (!there()) {
      _chat.say(
        _chat.missed
            ? 'Couldn’t reach that message. Check the internet and try again.'
            : 'That message isn’t there any more.',
      );
      return;
    }
    await WidgetsBinding.instance.endOfFrame;
    // Perhaps below what's on screen: looked for from the newest up. (Not
    // when all that's there is newer: it goes on up from here.)
    final seen = [
      for (final m in _chat.messages)
        if (_spots[m.id]?.currentContext != null) m.id,
    ];
    if (mounted &&
        _spots[id]?.currentContext == null &&
        !(seen.isNotEmpty && seen.every((s) => s > id)) &&
        _scroll.hasClients) {
      _scroll.jumpTo(0);
      await WidgetsBinding.instance.endOfFrame;
    }
    for (var i = 0; i < 400 && mounted; i++) {
      if (!mounted) return;
      final time = Motion.of(context, Motion.slow);
      final spot = _spots[id]?.currentContext;
      if (spot != null && spot.mounted) {
        await Scrollable.ensureVisible(
          spot,
          alignment: .5,
          duration: time,
          curve: Motion.curve,
        );
        break;
      }
      if (!_scroll.hasClients) return;
      final p = _scroll.position;
      if (p.pixels >= p.maxScrollExtent) return;
      final up = (p.pixels + p.viewportDimension).clamp(0.0, p.maxScrollExtent);
      // The first two screens go past, to see which way it went.
      if (i < 2 && time != Duration.zero) {
        await _scroll.animateTo(
          up,
          duration: Motion.fast,
          curve: i == 0 ? Curves.easeIn : Curves.linear,
        );
      } else {
        _scroll.jumpTo(up);
        await WidgetsBinding.instance.endOfFrame;
      }
    }
    if (!mounted) return;
    setState(() => _lit = id);
    _dim?.cancel();
    _dim = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _lit = null);
    });
  }

  // ------------------------------------------------------------- Layout ---

  @override
  Widget build(BuildContext context) {
    final waiting = [
      for (final q in ref.watch(editQueueProvider))
        if (_chat.source.waits(q)) q,
    ];
    final list = ListenableBuilder(
      listenable: _chat,
      builder: (context, _) => _list(context, waiting),
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_inbox != null)
          ListenableBuilder(
            listenable: _chat,
            builder: (context, _) => SmoothSize(
              alignment: Alignment.topCenter,
              child: _info?.pin == null
                  ? const SizedBox(width: double.infinity)
                  : ChatTopBar(
                      _info!.pin!,
                      who: _who(_info!.pin!.userId, _info!.pin!.userName),
                      onTap: () => _goTo(_info!.pin!.id),
                      onOff: _info!.write
                          ? () => _keepAtTop(_info!.pin!.id, on: false)
                          : null,
                    ),
            ),
          ),
        Expanded(
          child: ChatWallpaper(
            child: Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        key: _area,
                        // (A phone's page comes in as a whole.)
                        child: context.sizes.isTouch
                            ? list
                            : FadeSlideIn(child: list),
                      ),
                      Positioned(
                        top: 6,
                        left: 0,
                        right: 0,
                        child: _DayOver(_dayOver),
                      ),
                      Positioned(
                        right: 14,
                        bottom: 12,
                        child: SwapPop(
                          child: !_away
                              ? const SizedBox.shrink()
                              : ListenableBuilder(
                                  listenable: _chat,
                                  builder: (_, _) => _ToEnd(_below, _toEnd),
                                ),
                        ),
                      ),
                      if (_dragging)
                        Positioned.fill(
                          child: ColoredBox(
                            color: ChatColors.of(context).paper
                                .withValues(alpha: .9),
                            child: const Center(
                              child: TrText('Drop to send in the conversation'),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                // Under the messages, so the newest can be chosen too.
                if (_picked != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: ListenableBuilder(
                      listenable: _chat,
                      builder: (_, _) => _chosenBar(),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_chat.live)
          ListenableBuilder(
            listenable: _chat,
            builder: (context, _) => _info?.closed ?? false
                ? const _ClosedNote(
                    'They no longer have an account, so nothing more can be '
                    'sent.',
                  )
                : !(_info?.write ?? true)
                ? const _ClosedNote(
                    'Announcements for the whole office. Only admins write '
                    'here.',
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if ((_info?.later ?? 0) > 0)
                        ChatLaterBar(_info!.later, onTap: _later),
                      ChatComposer(
                        key: _composer,
                        controller: _chat,
                        meta: _meta,
                        nameOf: (m) => _who(m.userId, m.userName),
                        onSent: _toEnd,
                        onEditLast: _editLast,
                        share: widget.share,
                      ),
                    ],
                  ),
          ),
      ],
    );
    return PopScope(
      // Back ends the choosing first.
      canPop: _picked == null,
      onPopInvokedWithResult: (gone, _) {
        if (!gone && _picked != null) _stopPicking();
      },
      child: CallbackShortcuts(
        bindings: {
          if (_picked != null)
            const SingleActivator(LogicalKeyboardKey.escape): _stopPicking,
        },
        child: _drops(body),
      ),
    );
  }

  /// What can be done with the messages chosen.
  Widget _chosenBar() {
    final all = _chosen;
    final some = all.isNotEmpty;
    Widget button(String key, String label, IconData icon, VoidCallback run) =>
        AppButton(
          label,
          key: ValueKey('chosen-$key'),
          kind: ButtonKind.quiet,
          icon: icon,
          onPressed: some ? run : null,
        );
    final starred = some && all.every((m) => m.starred);
    return ChosenBar(
      key: const ValueKey('chat-chosen-bar'),
      count: all.length,
      onClear: _stopPicking,
      actions: [
        button(
          'forward',
          'Forward',
          Icons.shortcut_rounded,
          () => _forward(all),
        ),
        button('copy', 'Copy', Icons.copy_rounded, () => _copy(all)),
        if (_inbox != null)
          button(
            'star',
            starred ? 'Take off stars' : 'Star',
            starred ? AppIcons.starred : AppIcons.star,
            () => _star(all, on: !starred),
          ),
        if (some && (widget.admin || all.every((m) => m.userId == _meta.myId)))
          button('delete', 'Delete', AppIcons.delete, () => _delete(all)),
      ],
    );
  }

  Widget _drops(Widget body) {
    if (!chatTakesDrops || !_chat.live) return body;
    return DropTarget(
      enable: PageActivity.takesDrops(context),
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (d) {
        setState(() => _dragging = false);
        unawaited(_composer.currentState?.dropped(d));
      },
      child: body,
    );
  }

  Widget _list(BuildContext context, List<QueuedEdit> waiting) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: context.clarity.textMuted,
    );
    if (_chat.live && _chat.chat == null) {
      return Center(
        child: _chat.unreachable
            ? Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TrText(
                      'The conversation shows when you’re online.',
                      key: const ValueKey('chat-offline'),
                      textAlign: TextAlign.center,
                      style: muted,
                    ),
                    TextButton(
                      onPressed: _chat.refresh,
                      child: const TrText('Try again'),
                    ),
                  ],
                ),
              )
            : const AppLoading(),
      );
    }
    final items = _items(waiting);
    final byId = {for (final m in _chat.messages) m.id: m};
    _spots.removeWhere((id, _) => !byId.containsKey(id));
    _arrived();
    final typing = _away ? null : typingText(_chat.chat);
    final places = <Key, int>{
      for (final (i, item) in items.indexed) ?_keyOf(item): items.length - i,
    };
    final list = ListView.builder(
      key: const ValueKey('chat-list'),
      controller: _scroll,
      // From the newest up: it opens at the end, and stays there.
      reverse: true,
      padding: context.sizes.isTouch
          ? const EdgeInsets.fromLTRB(12, 12, 12, 14)
          : const EdgeInsets.fromLTRB(16, 12, 16, 16),
      itemCount: items.length + 1,
      // A new message moves the others along: each stays itself (its photo,
      // what it's in the middle of).
      findChildIndexCallback: (key) => places[key],
      itemBuilder: (context, i) =>
          switch (i == 0 ? null : items[items.length - i]) {
            null => _TypingRow(
              text: typing,
              who: _isGroup ? _chat.chat!.typing.firstOrNull?.name : null,
              faces: _isGroup,
            ),
            final _Chip chip => _chip(chip),
            final _Said said => _said(said, byId),
            _Older() => const AppLoading(
              key: ValueKey('chat-older'),
              what: 'Loading older messages',
            ),
            final _Queued q => _queued(theme, q, byId),
            final _Leaving o => _leaving(theme, o, byId),
          },
    );
    // With a mouse, words can be marked and copied (Ctrl+C); on a phone a
    // long press opens the message's menu, which has Copy.
    return switch (theme.platform) {
      TargetPlatform.android || TargetPlatform.iOS => list,
      _ => SelectionArea(
        contextMenuBuilder: (_, _) => const SizedBox.shrink(),
        child: list,
      ),
    };
  }

  /// What tells an item from the others as the list grows.
  Key? _keyOf(_Item item) => switch (item) {
    final _Said s => _spots.putIfAbsent(s.m.id, GlobalKey.new),
    final _Leaving l => ValueKey('leaving-${l.out.key}'),
    _ => null,
  };

  Widget _chip(_Chip chip) {
    final c = context.clarity;
    // (On plain paper: no drawing runs through it.)
    final text = Container(
      padding: const EdgeInsets.symmetric(horizontal: Dt.s12, vertical: 2),
      decoration: BoxDecoration(
        color: ChatColors.of(context).paper,
        borderRadius: BorderRadius.circular(Dt.rPill),
      ),
      child: Text(
        chip.text,
        key: chip.key,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: chip.line ? c.blue.fg : c.textMuted,
          fontWeight: chip.strong ? FontWeight.w600 : null,
        ),
      ),
    );
    if (chip.line) {
      final rule = Expanded(child: Divider(height: 1, color: c.border));
      return Padding(
        padding: const EdgeInsets.only(top: Dt.s16, bottom: Dt.s4),
        child: Row(children: [rule, text, rule]),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(top: Dt.s12),
        child: chip.at == null
            ? text
            : Tooltip(message: _time.format(chip.at!), child: text),
      ),
    );
  }

  ChatQuote? _quoteOf(int? id, Map<int, ReportComment> byId) {
    if (id == null) return null;
    final m = byId[id];
    // (Perhaps only further back than what's been read.)
    final earlier = m == null && (_chat.chat?.more ?? false);
    return ChatQuote(
      who: m == null ? 'Message' : _who(m.userId, m.userName),
      mine: m == null || m.userId == _meta.myId,
      words: m == null
          ? (earlier ? 'An earlier message' : 'No longer there')
          : _short(m),
      onTap: m == null && !earlier ? null : () => _goTo(id),
    );
  }

  Widget _said(_Said said, Map<int, ReportComment> byId) {
    final m = _chat.shownAs(said.m);
    final mine = m.userId == _meta.myId;
    final can = m.isMessage && !m.deleted && _chat.live;
    final picking = _picked != null;
    final inbox = _inbox;
    // Announcements say how many have read them, to those who write them.
    final read = (_info?.office ?? false) && (_info?.write ?? false) && can;
    final bubble = ChatBubble(
      key: ValueKey(
        m.isMessage
            ? 'message-${m.id}'
            : 'timeline-note-${m.kind.name}-${m.id}',
      ),
      mine: mine,
      first: said.first,
      last: said.last,
      faces: _isGroup,
      name: _first(m.userName),
      body: m.body.trim(),
      at: m.createdAt,
      controller: _chat,
      message: m,
      meta: _meta,
      files: m.files,
      quote: m.deleted ? null : _quoteOf(m.parentId, byId),
      tick: _tickFor(said),
      seenBy: mine && !m.deleted ? _seenText(m) : '',
      lit: _lit == m.id,
      deleted: !m.deleted
          ? null
          : m.deletedBy == _meta.myId
          ? 'You deleted this message'
          : m.deletedBy != null && m.deletedBy != m.userId
          ? widget.task != null
                ? 'An admin deleted this message'
                : 'A manager deleted this message'
          : 'This message was deleted',
      onMenu: can ? (at) => _menu(m, at) : null,
      onFile: _view,
      onSave: _save,
      onReact: can ? (emoji) => _chat.react(m, emoji) : null,
      onVote: can && inbox != null
          ? (choices) => _do(
              () async =>
                  _chat.show(await inbox.service.vote(inbox.id, m.id, choices)),
            )
          : null,
      onVotes: m.poll == null
          ? null
          : () => showPollVotes(
              context,
              question: m.body,
              // (Votes that come while it's open show.)
              changes: _chat,
              poll: () =>
                  _chat.messages.where((x) => x.id == m.id).firstOrNull?.poll ??
                  m.poll!,
              me: _meta.myId,
              people: _others,
            ),
      onAnswer: can && inbox != null && m.poll != null
          ? () => showAddAnswer(
              context,
              question: m.body,
              describe: _chat.source.describe,
              send: (text) async => _chat.show(
                await inbox.service.addAnswer(inbox.id, m.id, text),
              ),
            )
          : null,
      below: !read
          ? null
          : _notGone(
              Theme.of(context),
              text: '',
              refused: false,
              links: [
                (
                  'read-by-${m.id}',
                  'Read by ${_seenBy(m).length} of ${_others.length}',
                  () => _whoSaw(m),
                ),
              ],
            ),
    );
    // Held and drawn to the side to answer it, with a finger.
    final touch = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    return KeyedSubtree(
      key: _keyOf(said),
      child: Arrive(
        play: _fresh.contains(m.id),
        mine: mine,
        child: picking
            ? _Pickable(
                key: ValueKey('chat-pick-${m.id}'),
                on: _picked!.contains(m.id),
                onTap: can ? () => _pick(m.id) : null,
                child: bubble,
              )
            : can && touch && (_info?.write ?? true)
            ? SwipeToReply(
                onReply: () => _composer.currentState?.reply(m),
                child: bubble,
              )
            : bubble,
      ),
    );
  }

  /// Under a message that hasn't gone: why, and what can be done.
  Widget _notGone(
    ThemeData theme, {
    required String text,
    required bool refused,
    required List<(String, String, VoidCallback)> links,
  }) {
    final c = Clarity.of(theme);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: refused ? c.negativeFg : c.textMuted,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          if (text.isNotEmpty) Text(text, style: small),
          for (final (key, label, run) in links)
            InkWell(
              key: ValueKey(key),
              borderRadius: BorderRadius.circular(Dt.rTag),
              onTap: run,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text(
                  label,
                  style: small?.copyWith(
                    color: c.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Written offline: kept on this device until there's a connection.
  Widget _queued(ThemeData theme, _Queued item, Map<int, ReportComment> byId) {
    final q = item.edit;
    final queue = ref.read(editQueueProvider.notifier);
    final refused = q.error != null;
    return ChatBubble(
      key: ValueKey('timeline-waiting-${q.id}'),
      mine: true,
      first: item.first,
      last: item.last,
      name: _meta.myName,
      body: q.text ?? '',
      at: q.at,
      controller: _chat,
      quote: _quoteOf(
        ((q.params['p_reply'] ?? q.params['p_comment']) as num?)?.toInt(),
        byId,
      ),
      tick: _tickFor(item),
      below: _notGone(
        theme,
        text: refused ? 'Not sent: ${q.error}' : 'Waiting to send',
        refused: refused,
        links: [
          if (refused)
            ('waiting-retry-${q.id}', 'Try again', () => queue.retry(q.id)),
          ('waiting-discard-${q.id}', 'Discard', () => queue.discard(q.id)),
        ],
      ),
    );
  }

  Widget _leaving(
    ThemeData theme,
    _Leaving item,
    Map<int, ReportComment> byId,
  ) {
    final o = item.out;
    final bubble = ChatBubble(
      key: ValueKey('outgoing-${o.key}'),
      mine: true,
      first: item.first,
      last: item.last,
      name: _meta.myName,
      body: o.body,
      at: o.at,
      controller: _chat,
      outgoing: o.files,
      card: o.card,
      quote: _quoteOf(o.reply, byId),
      tick: _tickFor(item),
      below: o.problem == null
          ? null
          : _notGone(
              theme,
              text: 'Not sent: ${o.problem}',
              refused: true,
              links: [
                ('outgoing-again', 'Try again', () => _chat.again(o)),
                if (o.onlyWords)
                  (
                    'outgoing-edit',
                    'Change',
                    () {
                      if (_composer.currentState?.putBack(
                            o.body,
                            reply: o.reply,
                          ) ??
                          false) {
                        _chat.drop(o);
                      } else {
                        _chat.say('Send what’s in the message box first.');
                      }
                    },
                  ),
                ('outgoing-drop', 'Discard', () => _chat.drop(o)),
              ],
            ),
    );
    return Arrive(
      key: _keyOf(item),
      play: _fresh.contains(o.key),
      mine: true,
      child: bubble,
    );
  }
}

/// A day, over the messages.
class _Pill extends StatelessWidget {
  const _Pill(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rPill),
        boxShadow: c.shadowCard,
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: c.textSecondary, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// The day of what's at the top while the messages are scrolled.
class _DayOver extends StatelessWidget {
  const _DayOver(this.day);

  final ValueNotifier<String?> day;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder(
        valueListenable: day,
        builder: (context, text, _) => AnimatedSwitcher(
          duration: Motion.of(context, Motion.fast),
          child: text == null
              ? const SizedBox.shrink()
              : _Pill(text, key: ValueKey('chat-day-$text')),
        ),
      ),
    );
  }
}

/// Back to the newest message, with how many have come meanwhile.
class _ToEnd extends StatelessWidget {
  const _ToEnd(this.count, this.onPressed);

  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        FloatingActionButton.small(
          key: const ValueKey('chat-to-end'),
          heroTag: null,
          shape: CircleBorder(side: BorderSide(color: c.border)),
          elevation: 2,
          tooltip: 'To the newest message',
          backgroundColor: c.surfaceRaised,
          foregroundColor: c.textSecondary,
          onPressed: onPressed,
          child: const Icon(Icons.keyboard_arrow_down_rounded),
        ),
        Positioned(
          top: -4,
          right: -4,
          child: IgnorePointer(
            child: SwapPop(
              child: count == 0
                  ? const SizedBox.shrink()
                  : Semantics(
                      key: ValueKey('chat-below-$count'),
                      label: 'New messages',
                      child: CountBadge(count, forYou: true),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Under the newest message while someone writes the next one.
class _TypingRow extends StatelessWidget {
  const _TypingRow({
    required this.text,
    required this.who,
    required this.faces,
  });

  /// "Mike is typing…" (null: nobody is).
  final String? text;
  final String? who;
  final bool faces;

  @override
  Widget build(BuildContext context) {
    final c = ChatColors.of(context);
    return SmoothSize(
      duration: Motion.medium,
      alignment: Alignment.bottomLeft,
      child: text == null
          ? const SizedBox(width: double.infinity)
          : Semantics(
              label: text,
              child: Padding(
                key: const ValueKey('chat-typing'),
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: faces ? ChatBubble.gutter : 0,
                      child: faces && who != null
                          ? Align(
                              alignment: Alignment.topLeft,
                              child: PersonFace(who!, size: 28),
                            )
                          : null,
                    ),
                    CustomPaint(
                      painter: BubblePainter(color: c.theirs, edge: c.edge),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
                        child: TypingDots(color: c.muted),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// A message while several are being chosen: a press ticks it, and nothing
/// in it can be opened.
class _Pickable extends StatelessWidget {
  const _Pickable({
    super.key,
    required this.on,
    required this.onTap,
    required this.child,
  });

  final bool on;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      checked: onTap == null ? null : on,
      button: onTap != null,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.press),
        color: on ? context.clarity.selectedBg : Colors.transparent,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Row(
              children: [
                SizedBox(
                  width: 36,
                  child: onTap == null ? null : Center(child: TickMark(on: on)),
                ),
                Expanded(child: IgnorePointer(child: child)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The message kept at the top of a chat: a press goes to it.
class ChatTopBar extends StatelessWidget {
  const ChatTopBar(
    this.pin, {
    super.key,
    required this.who,
    required this.onTap,
    this.onOff,
  });

  final PinnedMessage pin;
  final String who;
  final VoidCallback onTap;

  /// Takes it off (null: not theirs to do).
  final VoidCallback? onOff;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.fill,
        border: Border(bottom: BorderSide(color: c.borderSubtle)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('chat-top'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: Row(
              children: [
                Icon(
                  Icons.push_pin,
                  size: 16,
                  color: c.textMuted,
                  semanticLabel: 'Kept at the top',
                ),
                const SizedBox(width: Dt.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        who,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium,
                      ),
                      Text(
                        pin.words.replaceAll(RegExp(r'\s+'), ' ').trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onOff case final off?)
                  AppIconButton(
                    AppIcons.close,
                    key: const ValueKey('chat-top-off'),
                    name: 'Take it off the top',
                    small: true,
                    onPressed: off,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Over the message box: how many of this person's messages wait here to be
/// sent later.
class ChatLaterBar extends StatelessWidget {
  const ChatLaterBar(this.count, {super.key, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('chat-later'),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: context.sizes.isTouch ? 48 : 36,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Icon(AppIcons.time, size: 16, color: c.textMuted),
                  const SizedBox(width: Dt.s12),
                  Expanded(
                    child: Text(
                      count == 1
                          ? '1 message will be sent later'
                          : '$count messages will be sent later',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: c.textSecondary),
                    ),
                  ),
                  Icon(AppIcons.goesIn, size: 18, color: c.textMuted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Instead of the message box, where nothing can be written: why.
class _ClosedNote extends StatelessWidget {
  const _ClosedNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      key: const ValueKey('chat-closed'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: c.textMuted),
      ),
    );
  }
}

/// All the emoji, to react with one that isn't among the six.
class _AllReactions extends PopupMenuEntry<String> {
  const _AllReactions(this.message);

  final int message;

  @override
  double get height => 240;

  @override
  bool represents(String? value) => false;

  @override
  State<_AllReactions> createState() => _AllReactionsState();
}

class _AllReactionsState extends State<_AllReactions> {
  @override
  Widget build(BuildContext context) => EmojiSheet(
    keys: 'react-any-${widget.message}',
    onPick: (e) => Navigator.of(context).pop(e),
  );
}

/// The six reactions used most, over the rest of a message's menu, and the
/// way to all the others.
class _ReactRow extends PopupMenuEntry<String> {
  const _ReactRow(this.message, this.me);

  final ReportComment message;
  final int me;

  /// Asked for another emoji.
  static const more = '+';

  @override
  double get height => 46;

  @override
  bool represents(String? value) => false;

  @override
  State<_ReactRow> createState() => _ReactRowState();
}

class _ReactRowState extends State<_ReactRow> {
  /// Seven in a row, in a menu as wide as Material lets it be (280).
  static const _side = 36.0;

  @override
  Widget build(BuildContext context) {
    final c = Clarity.of(Theme.of(context));
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in CommentReaction.set)
            Material(
              color: widget.message.reacted(e, widget.me)
                  ? c.selectedBg
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(Dt.rSm),
              child: InkWell(
                key: ValueKey('react-${widget.message.id}-$e'),
                borderRadius: BorderRadius.circular(Dt.rSm),
                onTap: () => Navigator.of(context).pop(e),
                child: SizedBox.square(
                  dimension: _side,
                  child: Center(
                    child: Text(
                      e,
                      textScaler: TextScaler.noScaling,
                      style: emojiFont.copyWith(
                        fontSize: 21,
                      ), // style: an emoji
                    ),
                  ),
                ),
              ),
            ),
          IconButton(
            key: ValueKey('react-${widget.message.id}-more'),
            tooltip: 'More emoji',
            constraints: const BoxConstraints.tightFor(
              width: _side,
              height: _side,
            ),
            padding: EdgeInsets.zero,
            onPressed: () => Navigator.of(context).pop(_ReactRow.more),
            icon: Icon(Icons.add_rounded, size: 21, color: c.textSecondary),
          ),
        ],
      ),
    );
  }
}
