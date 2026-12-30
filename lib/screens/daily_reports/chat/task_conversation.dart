import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../design/app_theme.dart';
import '../../../models/daily_report.dart';
import '../../../services/edit_queue.dart';
import '../../../widgets/app_dialog.dart';
import '../../../widgets/kept_pages.dart';
import '../../../widgets/motion.dart';
import '../../../widgets/parts/people.dart';
import '../file_actions.dart';
import '../file_preview.dart';
import '../report_style.dart';
import 'chat_bubble.dart';
import 'chat_composer.dart';
import 'chat_controller.dart';
import 'chat_source.dart';
import 'chat_style.dart';
import 'chat_wallpaper.dart';
import 'forward_dialog.dart';
import '../../../widgets/parts/messages.dart';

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
                      Text(
                        'Conversation',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontSize: 15,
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
                        fontSize: 13,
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
  _Chip(this.text, {this.key, this.strong = false, this.at});
  final String text;
  final Key? key;
  final bool strong;
  final DateTime? at;
}

class _Said extends _Item {
  _Said(this.m, {required this.first});
  final ReportComment m;
  final bool first;
}

/// Older messages are on their way.
class _Older extends _Item {}

class _Leaving extends _Item {
  _Leaving(this.out, {required this.first});
  final Outgoing out;
  final bool first;
}

class _Queued extends _Item {
  _Queued(this.edit, {required this.first});
  final QueuedEdit edit;
  final bool first;
}

class _ChatConversationState extends ConsumerState<ChatConversation> {
  final _scroll = ScrollController();
  final _composer = GlobalKey<ChatComposerState>();
  final _spots = <int, GlobalKey>{};
  bool _away = false;
  bool _dragging = false;

  /// The message just gone to.
  int? _lit;
  Timer? _dim;

  ChatController get _chat => widget.controller;
  ReportsMeta get _meta => widget.meta;

  bool get _isGroup => _chat.chat?.info?.isGroup ?? true;

  static final _dayName = DateFormat('EEEE d MMMM');
  static final _dayYear = DateFormat('EEEE d MMMM y');
  static final _time = DateFormat('HH:mm');

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final away = _scroll.hasClients && _scroll.offset > 300;
      if (away != _away) setState(() => _away = away);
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
    _scroll.dispose();
    super.dispose();
  }

  void _toEnd() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  // ------------------------------------------------------------- People ---

  String _who(int? id, String name) =>
      id != null && id == _meta.myId ? 'You' : _first(name);

  /// The others on the task who have seen [m].
  List<ChatPerson> _seenBy(ReportComment m) => [
    for (final p in _chat.chat?.people ?? const <ChatPerson>[])
      if (p.id != _meta.myId && p.upto >= m.id) p,
  ];

  int get _others =>
      _chat.chat?.people.where((p) => p.id != _meta.myId).length ?? 0;

  String _seenText(ReportComment m) {
    if (_others == 0) return '';
    final seen = _seenBy(m);
    return seen.isEmpty
        ? 'Not seen yet'
        : seen.length == _others && seen.length > 1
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
    int? last;
    void onDay(DateTime at) {
      final d = DateTime(at.year, at.month, at.day);
      if (d == day) return;
      day = d;
      last = null;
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
          ),
        );
        last = null;
      }
      if (!m.isMessage) {
        out.add(
          _Chip(
            _event(m),
            key: ValueKey('timeline-${m.kind.name}-${m.id}'),
            at: m.createdAt,
          ),
        );
        last = null;
        // A reviewer's note is something they said.
        final said =
            (m.kind == CommentKind.returned ||
                m.kind == CommentKind.approved) &&
            m.body.trim().isNotEmpty;
        if (!said) continue;
      }
      final who = m.userId ?? 0;
      out.add(_Said(m, first: last != who));
      last = who;
    }
    final me = _meta.myId;
    for (final q in queued) {
      onDay(q.at);
      out.add(_Queued(q, first: last != me));
      last = me;
    }
    for (final o in _chat.outgoing) {
      onDay(o.at);
      out.add(_Leaving(o, first: last != me));
      last = me;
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

  Future<void> _delete(ReportComment m) async {
    final mine = m.userId == _meta.myId;
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (context) => ReportTheme(
        child: AppDialog(
          title: const Text('Delete this message?'),
          content: Text(
            '${mine ? 'It’s' : 'What ${_first(m.userName)} sent is'} deleted '
            'for everyone, with its files. This can’t be undone.',
          ),
          actions: [
            DismissButton(
              'Cancel',
              onPressed: () => Navigator.of(context).pop(false),
            ),
            FilledButton(
              key: const ValueKey('chat-delete-go'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ),
    );
    if (sure == true && mounted) await _do(() => _chat.delete(m));
  }

  Future<void> _forward(ReportComment m) async {
    final source = _chat.source;
    final to = await pickForward(
      context,
      exceptTask: source is TaskChatSource ? source.id : null,
      exceptChat: source is InboxChatSource ? source.id : null,
    );
    if (to == null || to.names.isEmpty) return;
    if (await _do(() => _chat.forward(m, chats: to.chats, tasks: to.tasks))) {
      _chat.say(
        to.names.length == 1
            ? 'Forwarded to “${to.names.single}”'
            : 'Forwarded to ${to.names.length} conversations',
      );
    }
  }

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
        if (m.files.isNotEmpty)
          item(
            'save',
            Icons.download_rounded,
            m.files.length == 1 ? 'Save a copy' : 'Save copies',
          ),
        for (final a in widget.actions) item(a.id, a.icon, a.label),
        if (mine && !m.forwarded) item('edit', Icons.edit_outlined, 'Edit'),
        if (mine || widget.admin)
          item(
            'delete',
            Icons.delete_outline_rounded,
            'Delete',
            color: c.negativeFg,
          ),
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
        await Clipboard.setData(ClipboardData(text: m.body));
        _chat.say('Copied');
      case 'forward':
        await _forward(m);
      case 'save':
        for (final f in m.files) {
          await _save(f);
        }
      case 'edit':
        _composer.currentState?.edit(m);
      case 'delete':
        await _delete(m);
      default:
        final more = widget.actions.where((a) => a.id == picked).firstOrNull;
        if (more != null) return more.run(m);
        await _chat.react(m, picked);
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
    // Perhaps below what's on screen: looked for from the newest up.
    if (mounted && _spots[id]?.currentContext == null && _scroll.hasClients) {
      _scroll.jumpTo(0);
      await WidgetsBinding.instance.endOfFrame;
    }
    for (var i = 0; i < 400 && mounted; i++) {
      if (!mounted) return;
      final time = Motion.of(context, Motion.medium);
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
      _scroll.jumpTo(
        (p.pixels + p.viewportDimension).clamp(0, p.maxScrollExtent),
      );
      await WidgetsBinding.instance.endOfFrame;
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
    final c = ChatColors.of(context);
    final waiting = [
      for (final q in ref.watch(editQueueProvider))
        if (_chat.source.waits(q)) q,
    ];
    final list = ListenableBuilder(
      listenable: _chat,
      builder: (context, _) => _list(context, c, waiting),
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ChatWallpaper(
            child: Stack(
              children: [
                Positioned.fill(child: list),
                if (_away)
                  Positioned(
                    right: 14,
                    bottom: 12,
                    child: FloatingActionButton.small(
                      key: const ValueKey('chat-to-end'),
                      heroTag: null,
                      shape: const CircleBorder(),
                      elevation: 2,
                      tooltip: 'To the newest message',
                      backgroundColor: c.chip,
                      foregroundColor: c.chipText,
                      onPressed: _toEnd,
                      child: const Icon(Icons.keyboard_arrow_down_rounded),
                    ),
                  ),
                if (_dragging)
                  Positioned.fill(
                    child: ColoredBox(
                      color: c.paper.withValues(alpha: .9),
                      child: const Center(
                        child: Text('Drop to send in the conversation'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_chat.live)
          ListenableBuilder(
            listenable: _chat,
            builder: (context, _) => _chat.chat?.info?.closed ?? false
                ? const _ClosedNote()
                : ChatComposer(
                    key: _composer,
                    controller: _chat,
                    meta: _meta,
                    nameOf: (m) => _who(m.userId, m.userName),
                    onSent: _toEnd,
                    share: widget.share,
                  ),
          ),
      ],
    );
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

  Widget _list(BuildContext context, ChatColors c, List<QueuedEdit> waiting) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.theirsMuted,
      fontSize: 13,
    );
    if (_chat.live && _chat.chat == null) {
      return Center(
        child: _chat.unreachable
            ? Container(
                decoration: BoxDecoration(
                  color: c.paper,
                  borderRadius: BorderRadius.circular(Dt.rMd),
                ),
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'The conversation shows when you’re online.',
                      key: const ValueKey('chat-offline'),
                      textAlign: TextAlign.center,
                      style: muted,
                    ),
                    TextButton(
                      onPressed: _chat.refresh,
                      child: const Text('Try again'),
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
    final list = ListView.builder(
      key: const ValueKey('chat-list'),
      controller: _scroll,
      // From the newest up: it opens at the end, and stays there.
      reverse: true,
      padding: const EdgeInsets.fromLTRB(12, 14, 8, 14),
      itemCount: items.length,
      itemBuilder: (context, i) => switch (items[items.length - 1 - i]) {
        final _Chip chip => _chip(theme, c, chip),
        final _Said said => _said(said, byId),
        _Older() => const AppLoading(
          key: ValueKey('chat-older'),
          what: 'Loading older messages',
        ),
        final _Queued q => _queued(theme, c, q, byId),
        final _Leaving o => _leaving(theme, c, o, byId),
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

  Widget _chip(ThemeData theme, ChatColors c, _Chip chip) {
    final text = Text(
      chip.text,
      key: chip.key,
      textAlign: TextAlign.center,
      style: theme.textTheme.bodySmall?.copyWith(
        color: c.chipText,
        fontSize: 12.5,
        fontWeight: chip.strong ? FontWeight.w600 : FontWeight.w400,
      ),
    );
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: c.chip,
          borderRadius: BorderRadius.circular(Dt.rMd),
          boxShadow: theme.brightness == Brightness.light
              ? const [BoxShadow(color: Color(0x14000000), blurRadius: 1.5)]
              : null,
        ),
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
          : shortMessage(
              body: m.body,
              deleted: m.deleted,
              files: [
                for (final f in m.files)
                  (name: f.name, photo: f.isPhoto, voiceMs: f.voiceMs),
              ],
              card: m.card,
            ),
      onTap: m == null && !earlier ? null : () => _goTo(id),
    );
  }

  Widget _said(_Said said, Map<int, ReportComment> byId) {
    final m = _chat.shownAs(said.m);
    final mine = m.userId == _meta.myId;
    final seen = mine && _others > 0 && _seenBy(m).length == _others;
    final can = m.isMessage && !m.deleted && _chat.live;
    return KeyedSubtree(
      key: _spots.putIfAbsent(m.id, GlobalKey.new),
      child: ChatBubble(
        key: ValueKey(
          m.isMessage
              ? 'message-${m.id}'
              : 'timeline-note-${m.kind.name}-${m.id}',
        ),
        mine: mine,
        first: said.first,
        faces: _isGroup,
        name: _first(m.userName),
        body: m.body.trim(),
        at: m.editedAt ?? m.createdAt,
        controller: _chat,
        message: m,
        meta: _meta,
        files: m.files,
        quote: m.deleted ? null : _quoteOf(m.parentId, byId),
        tick: !mine || m.deleted
            ? ChatTick.none
            : seen
            ? ChatTick.seen
            : ChatTick.sent,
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
      fontSize: 12,
    );
    // On plain paper: small words over the wallpaper are hard to read.
    return Container(
      margin: const EdgeInsets.only(top: 3),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: ChatColors.of(context).paper,
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Text(text, style: small),
          for (final (key, label, run) in links)
            InkWell(
              key: ValueKey(key),
              borderRadius: BorderRadius.circular(4),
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
  Widget _queued(
    ThemeData theme,
    ChatColors c,
    _Queued item,
    Map<int, ReportComment> byId,
  ) {
    final q = item.edit;
    final queue = ref.read(editQueueProvider.notifier);
    final refused = q.error != null;
    return ChatBubble(
      key: ValueKey('timeline-waiting-${q.id}'),
      mine: true,
      first: item.first,
      name: _meta.myName,
      body: q.text ?? '',
      at: q.at,
      controller: _chat,
      quote: _quoteOf(
        ((q.params['p_reply'] ?? q.params['p_comment']) as num?)?.toInt(),
        byId,
      ),
      tick: refused ? ChatTick.failed : ChatTick.waiting,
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
    ChatColors c,
    _Leaving item,
    Map<int, ReportComment> byId,
  ) {
    final o = item.out;
    return ChatBubble(
      key: ValueKey('outgoing-${o.key}'),
      mine: true,
      first: item.first,
      name: _meta.myName,
      body: o.body,
      at: o.at,
      controller: _chat,
      outgoing: o.files,
      card: o.card,
      quote: _quoteOf(o.reply, byId),
      tick: o.problem == null ? ChatTick.waiting : ChatTick.failed,
      below: o.problem == null
          ? null
          : _notGone(
              theme,
              text: 'Not sent: ${o.problem}',
              refused: true,
              links: [
                ('outgoing-again', 'Try again', () => _chat.again(o)),
                ('outgoing-drop', 'Discard', () => _chat.drop(o)),
              ],
            ),
    );
  }
}

/// Instead of the message box, when the other person has left the office.
class _ClosedNote extends StatelessWidget {
  const _ClosedNote();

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
        'They no longer have an account, so nothing more can be sent.',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: c.textMuted),
      ),
    );
  }
}

/// The six reactions, over the rest of a message's menu.
class _ReactRow extends PopupMenuEntry<String> {
  const _ReactRow(this.message, this.me);

  final ReportComment message;
  final int me;

  @override
  double get height => 46;

  @override
  bool represents(String? value) => false;

  @override
  State<_ReactRow> createState() => _ReactRowState();
}

class _ReactRowState extends State<_ReactRow> {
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
                  dimension: 38,
                  child: Center(
                    child: Text(
                      e,
                      textScaler: TextScaler.noScaling,
                      style: emojiFont.copyWith(fontSize: 21),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
