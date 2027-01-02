import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/inbox_service.dart';
import '../../services/leave_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/keyboard_lift.dart';
import '../../widgets/parts/parts.dart';
import '../../widgets/phone_bits.dart';
import '../daily_reports/chat/chat_composer.dart' show ChatShare;
import '../daily_reports/chat/chat_controller.dart';
import '../daily_reports/chat/chat_motion.dart' show SwapLine;
import '../daily_reports/chat/chat_source.dart';
import '../daily_reports/chat/chat_style.dart';
import '../daily_reports/chat/task_conversation.dart';
import '../daily_reports/report_editor.dart' show reportSnack, showReportEditor;
import '../people/profile_sheet.dart' show showPersonProfile;
import '../todo/quick_todo.dart' show showQuickTodo;
import 'chat_face.dart';
import 'chat_things.dart';
import 'group_window.dart';
import 'presence.dart';
import 'share_things.dart';

/// One chat of the Inbox: who it's with, what can be done with it, and the
/// conversation, as on a task. Beside the list, or a phone's whole page.
class ChatPane extends ConsumerStatefulWidget {
  const ChatPane({
    super.key,
    required this.chat,
    required this.name,
    this.message,
    this.turn = 0,
    this.onBack,
    this.page = false,
    required this.onLeft,
  });

  final int chat;

  /// What it's called, until it's read.
  final String name;

  /// A message to open at.
  final int? message;

  /// Goes up with each time one is asked for, also the same.
  final int turn;

  /// Back to the list, where there's only room for one of them.
  final VoidCallback? onBack;

  /// A phone's page of its own, with its back arrow.
  final bool page;

  /// They left the group, or are no longer in it.
  final VoidCallback onLeft;

  @override
  ConsumerState<ChatPane> createState() => _ChatPaneState();
}

class _ChatPaneState extends ConsumerState<ChatPane> {
  late final ProviderContainer _container = ProviderScope.containerOf(
    context,
    listen: false,
  );
  late final int _me = ref.read(currentUserProvider)?.id ?? 0;
  late final InboxChatSource _source;
  late final ChatController _chat;
  late final ChatShare _share = chatShare(_container);
  late final OpenChat _open;
  bool _shown = false;

  /// Says what didn't work, also once this is closed.
  ScaffoldMessengerState? _messenger;

  @override
  void initState() {
    super.initState();
    _open = ref.read(openChatProvider.notifier);
    _source = InboxChatSource(_container, widget.chat, widget.name);
    _chat = ChatController(
      source: _source,
      me: _me,
      say: (text) {
        final to = _messenger;
        if (to != null && to.mounted) reportSnack(to, text);
      },
    );
    _chat.addListener(_named);
    final service = ref.read(inboxServiceProvider);
    _staff = service.staffKept;
    unawaited(() async {
      try {
        final staff = await service.staffNow();
        if (mounted && !identical(staff, _staff)) {
          setState(() => _staff = staff);
        }
      } catch (_) {
        // Those in the chat can still be named.
      }
    }());
  }

  /// Everyone else in the office, to name with an @.
  late List<ChatPerson> _staff;

  /// A message gone to from here (searched for), in place of the one it was
  /// opened at.
  int? _jump;
  int _jumps = 0;

  Future<void> _go(Future<int?> Function() pick) async {
    final to = await pick();
    if (to == null || !mounted) return;
    setState(() {
      _jump = to;
      _jumps++;
    });
  }

  @override
  void didUpdateWidget(ChatPane old) {
    super.didUpdateWidget(old);
    if (widget.turn != old.turn) _jump = null;
  }

  bool _wrote = false;

  /// The last message, and how far it has got when it's this person's.
  (int, int)? _ticks;

  void _ticked() {
    final chat = _chat.chat;
    final last = chat?.messages.lastOrNull;
    if (last == null || last.userId != _me) return;
    final others = ChatPerson.others(chat!.people, _me);
    if (others.isEmpty) return;
    final now = (
      last.id,
      others.every((p) => p.upto >= last.id)
          ? 2
          : others.every((p) => p.got >= last.id)
          ? 1
          : 0,
    );
    if (now == _ticks) return;
    _ticks = now;
    // The list's ticks go on with those here.
    if (!ref.exists(inboxListProvider)) return;
    final row = ref.read(inboxListProvider).value?.chat(widget.chat)?.last;
    if (row == null || row.id != last.id) return;
    if ((row.seen
            ? 2
            : row.got
            ? 1
            : 0) <
        now.$2) {
      unawaited(ref.read(inboxListProvider.notifier).refresh());
    }
  }

  void _named() {
    _source.name = _title;
    _ticked();
    // The list beside it says so too, at once.
    final writes = _chat.chat?.typing.isNotEmpty ?? false;
    if (writes != _wrote) {
      _wrote = writes;
      if (ref.exists(inboxTypingProvider)) {
        ref.read(inboxTypingProvider.notifier).look();
      }
    }
    if (!_chat.gone || _toldGone) return;
    // Its last words go from the list too.
    _toldGone = true;
    ref.read(inboxChangedProvider.notifier).bump();
  }

  bool _toldGone = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
    final shown = PageActivity.of(context);
    if (shown == _shown) return;
    _shown = shown;
    // After this frame: both tell others.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _chat.shown = _shown;
      _open.set(_shown ? widget.chat : null);
    });
  }

  @override
  void dispose() {
    final (open, chat) = (_open, widget.chat);
    scheduleMicrotask(() => open.closed(chat));
    _chat.dispose();
    super.dispose();
  }

  // -------------------------------------------------------------- Words ---

  List<ChatPerson> get _people => _chat.chat?.people ?? const [];
  ChatPerson? get _other => _people.where((p) => p.id != _me).firstOrNull;
  bool get _isGroup => _chat.chat?.info?.isGroup ?? false;

  String get _title =>
      _chat.chat?.info?.name ??
      (_chat.chat == null ? widget.name : _other?.name ?? 'Someone who left');

  static String _first(String name) => name.trim().split(RegExp(r'\s+')).first;

  String get _line {
    if (typingText(_chat.chat) case final typing?) return typing;
    final info = _chat.chat?.info;
    if (info == null) return '';
    if (info.office) return 'Everyone in the office · admins write here';
    if (!_isGroup) {
      final status = _other?.status;
      final said = [
        if (info.seenAt case final at?) seenWords(at),
        if (status != null) statusWords(status),
      ].join(' · ');
      return said.isEmpty ? 'Only the two of you can open this' : said;
    }
    return namesText([
      if (_people.any((p) => p.id == _me)) 'You',
      for (final p in _people)
        if (p.id != _me) _first(p.name),
    ]);
  }

  ReportsMeta get _meta => ReportsMeta(
    today: midnightOf(DateTime.now()),
    myId: _me,
    myName: ref.read(currentUserProvider)?.fullName ?? 'You',
    myDepartmentId: null,
    scope: ReportScope.own,
    departments: const [],
    people: const [],
    mentionable: [
      for (final p in _people)
        if (p.id != _me && p.active) MentionPerson(p.id, p.name, p.username),
      // Named too, though this chat isn't theirs to open.
      for (final p in _staff)
        if (p.username.isNotEmpty && !_people.any((x) => x.id == p.id))
          MentionPerson(p.id, p.name, p.username, note: 'Not in this chat'),
    ],
  );

  // ------------------------------------------------------------ Actions ---

  Future<void> _do(Future<void> Function() what) async {
    try {
      await what();
      if (mounted) await _chat.refresh();
    } catch (e) {
      _chat.say(describeInboxError(e));
    }
  }

  Future<void> _mine({bool? pinned, bool? muted, bool? archived}) => _do(
    () => ref
        .read(inboxServiceProvider)
        .mine(widget.chat, pinned: pinned, muted: muted, archived: archived),
  );

  Future<void> _group() async {
    final left = await showGroupWindow(context, _chat);
    if (left && mounted) widget.onLeft();
  }

  void _profile() {
    if (_other case final other?) {
      unawaited(showPersonProfile(context, ref, other.id, message: false));
    }
  }

  Future<void> _leave() async {
    if (await leaveGroup(context, widget.chat, _title) && mounted) {
      widget.onLeft();
    }
  }

  void _find() => unawaited(_go(() => findInChat(context, widget.chat)));
  void _things() => unawaited(_go(() => showChatThings(context, _chat)));

  List<PhoneMenuItem> get _items {
    final info = _chat.chat?.info;
    if (info == null) return const [];
    return [
      if (info.isGroup && !info.office)
        (
          key: const ValueKey('chat-group'),
          icon: AppIcons.team,
          label: 'People and group',
          onTap: _group,
        ),
      if (!info.isGroup && _other != null)
        (
          key: const ValueKey('chat-profile'),
          icon: AppIcons.person,
          label: 'See their profile',
          onTap: _profile,
        ),
      // (Beside the list they're buttons of their own.)
      if (widget.page) ...[
        (
          key: const ValueKey('chat-find'),
          icon: AppIcons.search,
          label: 'Search in this chat',
          onTap: _find,
        ),
        (
          key: const ValueKey('chat-things'),
          icon: Icons.photo_library_outlined,
          label: 'Photos, files and links',
          onTap: _things,
        ),
      ],
      (
        key: const ValueKey('chat-mute'),
        icon: info.muted
            ? Icons.notifications_none
            : Icons.notifications_off_outlined,
        label: info.muted ? 'Turn notifications on' : 'Mute',
        onTap: () => _mine(muted: !info.muted),
      ),
      (
        key: const ValueKey('chat-pin'),
        icon: Icons.push_pin_outlined,
        label: info.pinned ? 'Take off the top' : 'Keep at the top',
        onTap: () => _mine(pinned: !info.pinned),
      ),
      (
        key: const ValueKey('chat-archive'),
        icon: Icons.archive_outlined,
        label: info.archived ? 'Out of the archive' : 'Archive',
        onTap: () => _mine(archived: !info.archived),
      ),
      if (info.isGroup && !info.office)
        (
          key: const ValueKey('chat-leave'),
          icon: Icons.logout,
          label: 'Leave the group',
          onTap: _leave,
        ),
    ];
  }

  /// A message as a task: its first line is the title, the rest its
  /// details, for them to look over first.
  Future<void> _toTask(ReportComment m) async {
    try {
      final meta =
          ref.read(reportStartProvider)?.meta ??
          await ref.read(dailyReportsProvider).meta();
      if (!mounted) return;
      final (title, details) = _titled(m.body);
      final made = await showReportEditor(
        context,
        meta: meta,
        title: title,
        details: details,
      );
      if (made != null) _chat.say('Added to Tasks');
    } catch (e) {
      _chat.say(describeReportError(e));
    }
  }

  Future<void> _toTodo(ReportComment m) {
    final (title, notes) = _titled(m.body);
    return showQuickTodo(context, title: title, notes: notes);
  }

  static (String, String) _titled(String body) {
    final words = body.trim();
    final line = words.split('\n').first.trim();
    return line.length <= 120
        ? (line, words == line ? '' : words)
        : ('${line.characters.take(117)}…', words);
  }

  late final _tabs = ref.read(availableAppTabsProvider);
  late final _actions = [
    if (_tabs.contains(AppTab.dailyReports))
      ChatAction('make-task', AppIcons.task, 'Make a task', _toTask),
    if (_tabs.contains(AppTab.todo))
      ChatAction('make-todo', Icons.checklist, 'Add to your to-do', _toTodo),
  ];

  // ------------------------------------------------------------- Layout ---

  /// "Away until 5 Jan" while [user] is on leave today.
  static String? _awayNow(WidgetRef ref, int? user) {
    if (user == null) return null;
    final today = nairobiToday();
    final away = ref.watch(upcomingLeaveProvider).value?.awayOn(today);
    final r = away?.where((r) => r.userId == user).firstOrNull;
    return r == null ? null : awayText(r, today);
  }

  Widget _who(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final typing = typingText(_chat.chat) != null;
    final info = _chat.chat?.info;
    final muted = info?.muted ?? false;
    final row = Row(
      children: [
        if (info?.office ?? false)
          ChatFace.office(size: 36, chat: info!.id, picture: info.picture)
        else if (_isGroup)
          ChatFace.group(size: 36, chat: info!.id, picture: info.picture)
        else
          ChatFace.person(_title, size: 36),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      _title,
                      key: const ValueKey('chat-name'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (muted) ...[
                    const SizedBox(width: 6),
                    Icon(
                      Icons.notifications_off_outlined,
                      size: 15,
                      color: c.textMuted,
                      semanticLabel: 'Muted',
                    ),
                  ],
                ],
              ),
              if (_line.isNotEmpty)
                SwapLine(
                  child: KeyedSubtree(
                    // (Who's writing may change; the line stays.)
                    key: ValueKey(typing),
                    child: Consumer(
                      builder: (context, ref, _) => Text(
                        [
                          // On leave: said before anyone waits for an answer.
                          if (!typing && !_isGroup) ?_awayNow(ref, _other?.id),
                          _line,
                        ].join(' · '),
                        key: const ValueKey('chat-people'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: typing ? c.tone(Tone.green).fg : c.textMuted,
                          fontWeight: typing ? FontWeight.w600 : null,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    if (info == null || info.office || !_isGroup && _other == null) return row;
    return Semantics(
      button: true,
      child: InkWell(
        key: const ValueKey('chat-who'),
        borderRadius: BorderRadius.circular(Dt.rSm),
        onTap: _isGroup ? _group : _profile,
        child: row,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _chat,
    builder: (context, _) {
      final c = context.clarity;
      final gone = _chat.gone;
      final menu = gone ? const <PhoneMenuItem>[] : _items;
      final talk = gone
          ? Center(
              child: EmptyMessage(
                key: const ValueKey('chat-gone'),
                icon: AppIcons.locked,
                title: 'You’re no longer in this chat',
                text: 'You left it, or a manager took you off.',
                actions: [
                  AppButton('Back to the Inbox', onPressed: widget.onLeft),
                ],
              ),
            )
          : KeyboardLift(
              child: ChatConversation(
                controller: _chat,
                meta: _meta,
                admin: _chat.chat?.info?.manager ?? false,
                actions: _actions,
                share: _share,
                goTo: _jump ?? widget.message,
                goToTurn: widget.turn + _jumps,
              ),
            );
      if (widget.page) {
        return PhonePageFrame(
          title: _who(context),
          tools: [PhoneMoreMenu(key: const ValueKey('chat-more'), items: menu)],
          padding: EdgeInsets.zero,
          fill: true,
          child: talk,
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: EdgeInsets.fromLTRB(
              widget.onBack == null ? 16 : 4,
              6,
              8,
              6,
            ),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.border)),
            ),
            child: Row(
              children: [
                if (widget.onBack case final back?)
                  AppIconButton(
                    AppIcons.back,
                    key: const ValueKey('chat-back'),
                    name: 'All chats',
                    onPressed: back,
                  ),
                Expanded(child: _who(context)),
                if (menu.isNotEmpty) ...[
                  const SizedBox(width: Dt.s8),
                  AppIconButton(
                    AppIcons.search,
                    key: const ValueKey('chat-find'),
                    name: 'Search in this chat',
                    onPressed: _find,
                  ),
                  AppIconButton(
                    Icons.photo_library_outlined,
                    key: const ValueKey('chat-things'),
                    name: 'Photos, files and links',
                    onPressed: _things,
                  ),
                ],
                PhoneMoreMenu(key: const ValueKey('chat-more'), items: menu),
              ],
            ),
          ),
          Expanded(child: talk),
        ],
      );
    },
  );
}

/// What a chat last said, in a line: the list's second line.
String lastLine(LastMessage m, int me, {required bool group}) {
  final who = m.userId == me
      ? 'You'
      : m.userName.isEmpty
      ? 'Someone'
      : _ChatPaneState._first(m.userName);
  if (m.kind != CommentKind.comment) {
    return groupEventText(m.kind, who, m.words);
  }
  final words = m.words.replaceAll(RegExp(r'\s+'), ' ').trim();
  return group && m.userId != me ? '$who: $words' : words;
}

/// The colour of a chat's ticks once everyone has seen it.
Color seenColor(BuildContext context) => ChatColors.of(context).link;
