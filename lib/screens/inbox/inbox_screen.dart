import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/inbox_service.dart';
import '../../state/app_state.dart';
import '../../state/app_visibility.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart' show InlineEmpty;
import '../../widgets/keyboard_lift.dart';
import '../../widgets/menu_row.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';
import '../../widgets/phone_bits.dart';
import '../daily_reports/report_editor.dart' show reportSnack;
import '../daily_reports/task_detail.dart' show showReportDetails;
import '../daily_reports/chat/chat_motion.dart';
import '../daily_reports/chat/chat_bubble.dart' show ChatTick;
import '../daily_reports/chat/chat_ticks.dart';
import '../daily_reports/chat/chat_wallpaper.dart';
import 'chat_face.dart';
import 'chat_pane.dart';
import 'group_window.dart';
import '../daily_reports/chat/task_conversation.dart' show namesText;
import '../../l10n/words.dart';
import 'pick_things.dart';
import 'presence.dart';
import 'starred_messages.dart';

/// "New chat": a colleague, or a new group. The Inbox opens it.
Future<void> startChat(BuildContext context, WidgetRef ref) async {
  final service = ref.read(inboxServiceProvider);
  final requests = ref.read(chatRequestProvider.notifier);
  final messenger = ScaffoldMessenger.maybeOf(context);
  // (No person: the group.)
  const group = ChatPerson(id: 0, name: '');
  List<ChatPerson>? staff;
  final picked = await pickThings<ChatPerson>(
    context,
    title: 'New chat',
    hint: 'Search colleagues',
    keys: 'people',
    describe: describeInboxError,
    none: 'No one by that name.',
    first: const PickRow(
      group,
      id: 'group',
      title: 'New group',
      second: 'Pick people and give it a name',
      leading: ChatFace.group(size: 32),
    ),
    load: (words) async {
      staff ??= await service.staff();
      return [
        (
          'Colleagues',
          [
            for (final p in staff!)
              if (p.name.toLowerCase().contains(words.toLowerCase()))
                personRow(p),
          ],
        ),
      ];
    },
  );
  final person = picked?.firstOrNull;
  if (person == null || !context.mounted) return;
  if (person.id != group.id) {
    try {
      requests.open(ChatRequest(await service.direct(person.id)));
    } catch (e) {
      if (messenger != null) reportSnack(messenger, describeInboxError(e));
    }
    return;
  }
  final people = await pickPeople(context, title: 'New group', main: 'Next');
  if (people == null || people.isEmpty || !context.mounted) return;
  await askGroupName(
    context,
    title: 'Name the group',
    main: 'Make the group',
    save: (name) async => requests.open(
      ChatRequest(
        await service.makeGroup(name, [for (final p in people) p.id]),
      ),
    ),
  );
}

enum InboxFilter {
  all('All'),
  unread('Unread'),
  people('People'),
  groups('Groups'),
  tasks('Tasks');

  const InboxFilter(this.label);
  final String label;
}

/// The office's chats: between two people, in groups, and those of tasks.
/// The list, and the open chat beside it where there's room.
class InboxScreen extends ConsumerStatefulWidget {
  const InboxScreen({super.key});

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen> {
  final _query = TextEditingController();
  InboxFilter _filter = InboxFilter.all;
  bool _archive = false;

  /// Only what has something new.
  bool get _unread => _filter == InboxFilter.unread;

  /// The open chat, where it shows beside or in place of the list.
  int? _open;
  String _name = '';
  int? _message;
  int _turn = 0;

  /// A phone's page with a chat.
  Route<void>? _page;

  // Messages found by their words.
  List<InboxFound>? _found;

  /// They couldn't be looked through (no connection).
  bool _notFound = false;
  Timer? _typing;
  int _asked = 0;

  int get _me => ref.read(currentUserProvider)?.id ?? 0;
  String get _words => _query.text.trim();

  @override
  void dispose() {
    _typing?.cancel();
    _query.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ Opening ---

  void _show(int chat, {String? name, int? message}) {
    final known =
        name ??
        ref.read(inboxListProvider).value?.chat(chat)?.title(_me) ??
        'Chat';
    // (Not while the page is being built.)
    ref.read(inboxListProvider.notifier).opened(chat);
    if (AppLayout.sidebar(context)) {
      setState(() {
        _open = chat;
        _name = known;
        _message = message;
        _turn++;
      });
      return;
    }
    final navigator = Navigator.of(context);
    // One chat at a time: opened from a notification, it takes its place.
    if (_page case final was? when was.isActive) navigator.removeRoute(was);
    late final Route<void> page;
    page = PhonePageRoute<void>(
      animate: !(MediaQuery.maybeDisableAnimationsOf(context) ?? false),
      steady: true,
      builder: (_) => ChatPane(
        key: ValueKey('chat-$chat'),
        chat: chat,
        name: known,
        message: message,
        page: true,
        onLeft: () {
          if (page.isActive) navigator.removeRoute(page);
        },
      ),
    );
    _page = page;
    unawaited(navigator.push(page));
  }

  void _close() => setState(() {
    _open = null;
    _message = null;
  });

  /// The first of what's found, for Enter in the search.
  InboxRow? _first;

  void _openFirst() {
    final first = _first;
    if (first is InboxTask) {
      unawaited(_showTask(first));
    } else if (first != null) {
      _show(first.id);
    }
  }

  /// The same conversation as in the task, with the task it's about.
  Future<void> _showTask(InboxTask t) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final service = ref.read(dailyReportsProvider);
    void say(String text) {
      if (messenger != null && messenger.mounted) reportSnack(messenger, text);
    }

    try {
      final meta = ref.read(reportStartProvider)?.meta ?? await service.meta();
      final found = await service.list(
        ReportFilter(search: '#${t.id}', limit: 1),
      );
      final task = found.where((x) => x.id == t.id).firstOrNull;
      if (!mounted) return;
      if (task == null) {
        return say('That task was deleted, or isn’t one you can see.');
      }
      await showReportDetails(context, meta: meta, report: task, talk: true);
      if (mounted) await ref.read(inboxListProvider.notifier).refresh();
    } catch (e) {
      say(describeReportError(e));
    }
  }

  // ------------------------------------------------------------- Search ---

  void _typed(String _) {
    _typing?.cancel();
    final words = _words;
    setState(() {
      if (words.length < 2) _found = null;
      _notFound = false;
    });
    _asked++;
    if (words.length < 2) return;
    _typing = Timer(const Duration(milliseconds: 350), () => _search(words));
  }

  Future<void> _search(String words) async {
    final asked = ++_asked;
    try {
      final found = await ref.read(inboxServiceProvider).search(words);
      if (mounted && asked == _asked) setState(() => _found = found);
    } catch (_) {
      // Names are still found, on this device.
      if (mounted && asked == _asked) {
        setState(() {
          _found = const [];
          _notFound = true;
        });
      }
    }
  }

  /// The office's announcements, for an admin to write: made the first time.
  Future<void> _announce() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final chat = await ref.read(inboxServiceProvider).office();
      if (mounted) _show(chat, name: 'Announcements');
    } catch (e) {
      if (messenger != null && messenger.mounted) {
        reportSnack(messenger, describeInboxError(e));
      }
    }
  }

  // ----------------------------------------------------------- One's own ---

  Future<void> _mine(
    InboxChat chat, {
    bool? pinned,
    bool? muted,
    bool? archived,
    bool? marked,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref
          .read(inboxServiceProvider)
          .mine(
            chat.id,
            pinned: pinned,
            muted: muted,
            archived: archived,
            marked: marked,
          );
    } catch (e) {
      if (messenger != null && messenger.mounted) {
        reportSnack(messenger, describeInboxError(e));
      }
    }
  }

  Future<void> _menu(InboxChat chat, Offset at) async {
    final area =
        Overlay.of(context, rootOverlay: true).context.findRenderObject()!
            as RenderBox;
    PopupMenuItem<VoidCallback> item(
      String id,
      IconData icon,
      String label,
      VoidCallback run,
    ) => PopupMenuItem(
      key: ValueKey('chat-row-$id'),
      value: run,
      height: context.sizes.menuRow,
      child: MenuRow(icon, label),
    );
    final picked = await showMenu<VoidCallback>(
      context: context,
      useRootNavigator: true,
      position: RelativeRect.fromRect(at & Size.zero, Offset.zero & area.size),
      items: [
        chat.isNew
            ? item(
                'read',
                Icons.done_all_rounded,
                'Mark as read',
                () => _mine(chat, marked: false),
              )
            : item(
                'unread',
                Icons.mark_chat_unread_outlined,
                'Mark as unread',
                () => _mine(chat, marked: true),
              ),
        item(
          'pin',
          Icons.push_pin_outlined,
          chat.pinned ? 'Take off the top' : 'Keep at the top',
          () => _mine(chat, pinned: !chat.pinned),
        ),
        item(
          'mute',
          chat.muted
              ? Icons.notifications_none
              : Icons.notifications_off_outlined,
          chat.muted ? 'Turn notifications on' : 'Mute',
          () => _mine(chat, muted: !chat.muted),
        ),
        item(
          'archive',
          Icons.archive_outlined,
          chat.archived ? 'Out of the archive' : 'Archive',
          () => _mine(chat, archived: !chat.archived),
        ),
      ],
    );
    if (mounted) picked?.call();
  }

  // ------------------------------------------------------------- Layout ---

  @override
  Widget build(BuildContext context) {
    // Asked to open a chat (a notification, a link, a new one).
    if (ref.watch(chatRequestProvider) != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final asked = mounted ? ref.read(chatRequestProvider) : null;
        if (asked == null) return;
        ref.read(chatRequestProvider.notifier).done();
        _show(asked.chat, message: asked.message);
      });
    }
    if (!AppLayout.sidebar(context)) {
      return WithPhoneFab(
        page: _list(context, card: false),
        fab: PhoneFab(
          key: const ValueKey('inbox-new'),
          tooltip: 'New chat',
          onPressed: () => startChat(context, ref),
        ),
      );
    }
    // The list and the open chat, each a card of the page's own height.
    return NotificationListener<ScrollNotification>(
      // The page itself stays put: its title doesn't tuck away as a chat or
      // the list moves.
      onNotification: (_) => true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          clarityHPad(context),
          clarityTop(context),
          clarityHPad(context),
          Dt.s24,
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            // Room for both; else one at a time.
            final both = box.maxWidth >= 720;
            final open = _open;
            final pane = open == null
                ? null
                : ChatPane(
                    key: ValueKey('chat-$open'),
                    chat: open,
                    name: _name,
                    message: _message,
                    turn: _turn,
                    onBack: both ? null : _close,
                    onLeft: _close,
                  );
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (both) ...[
                  SizedBox(
                    width: (box.maxWidth * .32).clamp(300.0, 400.0),
                    child: _Card(
                      KeyboardLift(moves: false, child: _list(context)),
                    ),
                  ),
                  const SizedBox(width: Dt.gap),
                ] else if (pane == null)
                  Expanded(
                    child: SideIn(
                      key: const ValueKey('inbox-back'),
                      from: -18,
                      child: _Card(
                        KeyboardLift(moves: false, child: _list(context)),
                      ),
                    ),
                  ),
                if (both || pane != null)
                  Expanded(
                    key: const ValueKey('inbox-pane'),
                    child: _Card(
                      pane == null
                          ? const _NothingOpen()
                          : SideIn(key: ValueKey('pane-$open'), child: pane),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _list(BuildContext context, {bool card = true}) {
    const side = Dt.s16;
    final list = ref.watch(inboxListProvider);
    final hasTasks = ref
        .watch(availableAppTabsProvider)
        .contains(AppTab.dailyReports);
    final taskNews = list.value?.tasks.where((t) => t.isNew).length ?? 0;
    final news =
        taskNews +
        (list.value?.chats.where((c) => c.isNew && !c.archived).length ?? 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            card ? Dt.s12 : side,
            card ? 8 : 4,
            4,
            4,
          ),
          child: Row(
            children: [
              Expanded(child: _searchField(context)),
              PhoneMoreMenu(
                key: const ValueKey('inbox-more'),
                tooltip: 'More in the Inbox',
                items: [
                  (
                    key: const ValueKey('inbox-status'),
                    icon: Icons.mood_outlined,
                    label: 'Your status',
                    onTap: () => showStatusWindow(context),
                  ),
                  (
                    key: const ValueKey('inbox-starred'),
                    icon: AppIcons.star,
                    label: 'Starred messages',
                    onTap: () => showStarredMessages(context),
                  ),
                  if (ref.watch(isAdminProvider))
                    (
                      key: const ValueKey('inbox-announce'),
                      icon: Icons.campaign_outlined,
                      label: 'Write an announcement',
                      onTap: _announce,
                    ),
                ],
              ),
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: context.clarity.borderSubtle),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.only(left: side),
            child: UnderlineTabs<InboxFilter>(
              selected: _filter,
              onChanged: (f) => setState(() {
                _filter = f;
                _archive = false;
              }),
              tabs: [
                for (final f in InboxFilter.values)
                  if (f != InboxFilter.tasks || hasTasks) (f, f.label),
              ],
              keys: {
                for (final f in InboxFilter.values)
                  f: ValueKey('inbox-filter-${f.name}'),
              },
              badges: {
                if (news > 0) InboxFilter.unread: ('$news', true),
                if (taskNews > 0) InboxFilter.tasks: ('$taskNews', true),
              },
            ),
          ),
        ),
        Expanded(
          child: switch (list) {
            AsyncValue(value: final all?) => RefreshIndicator(
              onRefresh: ref.read(inboxListProvider.notifier).refresh,
              // Another part of the list comes in as a whole, from its top.
              child: FadeSlideIn(
                key: ValueKey((_filter, _archive)),
                child: _rows(context, all, card),
              ),
            ),
            AsyncValue(:final error?) => Center(
              child: SingleChildScrollView(
                child: EmptyMessage(
                  key: const ValueKey('inbox-problem'),
                  icon: AppIcons.notSent,
                  title: 'The Inbox can’t be read now',
                  text: describeInboxError(error),
                  actions: [
                    TryAgainButton(() => ref.refresh(inboxListProvider.future)),
                  ],
                ),
              ),
            ),
            _ => const AppLoading(),
          },
        ),
      ],
    );
  }

  Widget _searchField(BuildContext context) => SearchField(
    key: const ValueKey('inbox-search'),
    controller: _query,
    onChanged: _typed,
    hint: 'Search chats and messages',
    // Enter opens the first chat found.
    onSubmitted: (_) {
      if (_words.isNotEmpty && !context.sizes.isTouch) _openFirst();
    },
  );

  Widget _rows(BuildContext context, InboxList all, bool card) {
    final words = _words.toLowerCase();
    final searching = words.isNotEmpty;
    final me = _me;
    bool fits(InboxRow r) =>
        !searching ||
        (r is InboxChat
                ? r.title(me)
                : r is InboxTask
                ? r.title
                : '')
            .toLowerCase()
            .contains(words);
    // (The one being read stays while it's open.)
    bool news(InboxRow r) =>
        !_unread || searching || r.isNew || r is InboxChat && r.id == _open;
    final chats = [
      for (final c in all.chats)
        if (fits(c) &&
            news(c) &&
            // Archived ones too when something is looked for.
            (searching || c.archived == _archive) &&
            switch (_filter) {
              InboxFilter.all || InboxFilter.unread => true,
              InboxFilter.people => !c.isGroup,
              InboxFilter.groups => c.isGroup,
              InboxFilter.tasks => false,
            })
          c,
    ];
    final tasks = [
      if (_filter == InboxFilter.tasks ||
          _unread ||
          _filter == InboxFilter.all && (searching || !_archive))
        for (final t in all.tasks)
          if (fits(t) && news(t)) t,
    ];
    // Those kept at the top, then all of them, the newest first.
    final rows = <InboxRow>[
      ...chats.where((c) => c.pinned),
      ...<InboxRow>[...chats.where((c) => !c.pinned), ...tasks]
        ..sort((a, b) => b.at.compareTo(a.at)),
    ];
    _first = searching ? rows.firstOrNull : null;
    final archived =
        searching || _archive || _unread || _filter == InboxFilter.tasks
        ? 0
        : all.chats.where((c) => c.archived).length;
    final found = !searching || _filter == InboxFilter.tasks
        ? const <InboxFound>[]
        : [
            for (final f in _found ?? const <InboxFound>[])
              if (all.chat(f.chat) case final c?
                  when _filter == InboxFilter.all ||
                      _unread ||
                      c.isGroup == (_filter == InboxFilter.groups))
                f,
          ];
    Widget heading(String text) => Padding(
      key: ValueKey('inbox-part-$text'),
      padding: const EdgeInsets.fromLTRB(Dt.s16, Dt.s12, Dt.s16, Dt.s4),
      child: Semantics(
        header: true,
        child: TrText(
          text,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: context.clarity.textMuted),
        ),
      ),
    );
    // Found ones are a few: they have no parts.
    final today = DateUtils.dateOnly(DateTime.now());
    String? part(InboxRow r) => searching
        ? null
        : r is InboxChat && r.pinned
        ? 'Pinned'
        : r.at.isBefore(today)
        ? 'Earlier'
        : 'Today';
    final lines = <Widget>[
      if (_archive && !searching)
        _SmallRow(
          key: const ValueKey('inbox-archive-back'),
          icon: AppIcons.back,
          text: 'Archived',
          onTap: () => setState(() => _archive = false),
        ),
      for (final (i, r) in rows.indexed) ...[
        if (part(r) case final name? when i == 0 || part(rows[i - 1]) != name)
          heading(name),
        RowGlide(
          key: ValueKey(
            'inbox-row-${r is InboxTask ? 'task' : 'chat'}-${r.id}',
          ),
          place: i,
          turn: (_filter, _archive, words),
          child: Padding(
            padding: _inset,
            child: Glow(
              count: r is InboxChat && ref.watch(openChatProvider) == r.id
                  ? 0
                  : r.unread,
              color: context.clarity.selectedBg,
              child: _row(r),
            ),
          ),
        ),
      ],
      if (found.isNotEmpty) ...[
        heading('Messages'),
        for (final f in found)
          Padding(
            padding: _inset,
            child: _InboxTile(
              key: ValueKey('inbox-found-${f.id}'),
              face: ChatFace.of(
                all.chat(f.chat)!,
                me,
                size: _InboxTile.faceSize(context),
              ),
              title: all.chat(f.chat)!.title(me),
              line: f.words.replaceAll(RegExp(r'\s+'), ' ').trim(),
              at: f.at,
              onTap: () => _show(f.chat, message: f.id),
            ),
          ),
      ],
      if (archived > 0)
        _SmallRow(
          key: const ValueKey('inbox-archive'),
          icon: Icons.archive_outlined,
          text: 'Archived',
          count: archived,
          onTap: () => setState(() => _archive = true),
        ),
    ];
    if (searching && _notFound && rows.isNotEmpty) {
      lines.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(Dt.s16, 14, Dt.s16, 4),
          child: const InlineEmpty(
            _noMessages,
            key: ValueKey('inbox-not-searched'),
            icon: Icons.cloud_off_outlined,
          ),
        ),
      );
    }
    final nothing = rows.isEmpty && found.isEmpty;
    if (nothing && (archived == 0 || searching)) {
      return LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Center(child: _empty(searching)),
          ),
        ),
      );
    }
    final places = <Key, int>{
      for (final (i, line) in lines.indexed) ?line.key: i,
    };
    return ListView.builder(
      key: const ValueKey('inbox-list'),
      // A chat that moves up stays itself, and is seen to move.
      findChildIndexCallback: (key) => places[key],
      physics: const AlwaysScrollableScrollPhysics(),
      // Clear of the button on a phone.
      padding: EdgeInsets.only(bottom: card ? 8 : 88),
      itemCount: lines.length,
      itemBuilder: (_, i) => lines[i],
    );
  }

  /// Round each row: its colour is a rounded box, not the whole width.
  static const _inset = EdgeInsets.symmetric(horizontal: Dt.s8);

  static const _noMessages =
      'What was said can’t be searched now. Check the internet.';

  Widget _empty(bool searching) {
    if (searching && _notFound) {
      return const EmptyMessage(
        key: ValueKey('inbox-not-searched'),
        icon: Icons.cloud_off_outlined,
        title: 'No chat by that name',
        text: _noMessages,
        compact: true,
      );
    }
    if (_unread && !searching) {
      return EmptyMessage(
        key: const ValueKey('inbox-all-read'),
        icon: Icons.done_all_rounded,
        title: 'You’ve read everything',
        compact: true,
        actions: [
          AppButton(
            'Show all chats',
            onPressed: () => setState(() => _filter = InboxFilter.all),
          ),
        ],
      );
    }
    if (searching) {
      return EmptyMessage(
        icon: AppIcons.search,
        title: _found == null && _words.length > 1
            ? 'Looking…'
            : 'Nothing found',
        text: 'Search by a person, a group or words of a message.',
        compact: true,
      );
    }
    if (_filter == InboxFilter.tasks) {
      return const EmptyMessage(
        icon: AppIcons.task,
        title: 'No task conversations yet',
        text: 'What’s said on your tasks shows here too.',
        compact: true,
      );
    }
    return EmptyMessage(
      key: const ValueKey('inbox-empty'),
      icon: Icons.forum_outlined,
      title: switch (_filter) {
        _ when _archive => 'Nothing archived',
        InboxFilter.groups => 'No groups yet',
        _ => 'No chats yet',
      },
      text: _filter == InboxFilter.groups
          ? 'Anyone can start a group and choose who is in it.'
          : 'Write to a colleague or start a group. Only the people in a '
                'chat can open it.',
      actions: [
        if (!_archive)
          AppButton(
            'New chat',
            key: const ValueKey('inbox-empty-new'),
            kind: ButtonKind.main,
            icon: AppIcons.add,
            onPressed: () => startChat(context, ref),
          ),
      ],
    );
  }

  /// "Grace is typing…"; null: nobody is.
  static String? _writes(List<String>? who, {required bool group}) =>
      who == null || who.isEmpty
      ? null
      : !group
      ? 'typing…'
      : who.length == 1
      ? '${who.single} is typing…'
      : '${namesText(who)} are typing…';

  /// How far the last message has got: only one's own has ticks.
  static ChatTick? _tick(LastMessage? last, int me) =>
      last == null || last.userId != me || last.kind != CommentKind.comment
      ? null
      : last.seen
      ? ChatTick.seen
      : last.got
      ? ChatTick.got
      : ChatTick.sent;

  Widget _row(InboxRow r) {
    final me = _me;
    final last = r.last;
    switch (r) {
      case InboxChat():
        final group = r.isGroup;
        final writing = ref.watch(
          inboxTypingProvider.select((w) => w.chats[r.id]),
        );
        // What comes in the chat being read isn't new.
        final here =
            ref.watch(openChatProvider.select((open) => open == r.id)) &&
            ref.watch(appInFrontProvider);
        return _InboxTile(
          key: ValueKey('inbox-chat-${r.id}'),
          face: ChatFace.of(r, me, size: _InboxTile.faceSize(context)),
          title: r.title(me),
          status: switch (r.other(me)?.status) {
            final s? when !group => statusWords(s),
            _ => null,
          },
          line: last == null ? '' : lastLine(last, me, group: group),
          typing: _writes(writing, group: group),
          draft: here
              ? null
              : ref.watch(inboxDraftsProvider.select((d) => d['chat-${r.id}'])),
          named: !here && r.named,
          at: r.at,
          tick: _tick(last, me),
          unread: here ? 0 : r.unread,
          isNew: !here && r.isNew,
          muted: r.muted,
          // (Otherwise it stands under "Pinned".)
          pinned: r.pinned && _words.isNotEmpty,
          selected: AppLayout.sidebar(context) && _open == r.id,
          onTap: () => _show(r.id, name: r.title(me)),
          onMenu: (at) => _menu(r, at),
        );
      case InboxTask():
        return _InboxTile(
          key: ValueKey('inbox-task-${r.id}'),
          face: ChatFace.task(size: _InboxTile.faceSize(context)),
          title: r.title,
          line: last == null ? '' : lastLine(last, me, group: true),
          typing: _writes(
            ref.watch(inboxTypingProvider.select((w) => w.tasks[r.id])),
            group: true,
          ),
          draft: ref.watch(
            inboxDraftsProvider.select((d) => d['comment-${r.id}']),
          ),
          at: r.at,
          tick: _tick(last, me),
          unread: r.unread,
          isNew: r.isNew,
          onTap: () => _showTask(r),
        );
    }
  }
}

/// Beside the list, until a chat is opened.
class _NothingOpen extends StatelessWidget {
  const _NothingOpen();

  @override
  Widget build(BuildContext context) => const ChatWallpaper(
    child: Center(
      child: FadeSlideIn(
        child: EmptyMessage(
          key: ValueKey('inbox-nothing-open'),
          icon: Icons.forum_outlined,
          title: 'Pick a chat',
          text:
              'Messages and files are stored encrypted, and only the people '
              'in a chat can open it.',
        ),
      ),
    ),
  );
}

/// The list, or the open chat: a card as high as the page.
class _Card extends StatelessWidget {
  const _Card(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) => ClarityCard(
    padding: EdgeInsets.zero,
    // (Presses show on the card, not under it.)
    child: Material(type: MaterialType.transparency, child: child),
  );
}

/// "Archived 3".
class _SmallRow extends StatelessWidget {
  const _SmallRow({
    super.key,
    required this.icon,
    required this.text,
    required this.onTap,
    this.count,
  });

  final IconData icon;
  final String text;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final style = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: c.textSecondary);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: context.sizes.listRow),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Dt.s16),
            child: Row(
              children: [
                SizedBox(
                  width: _InboxTile.faceSize(context),
                  child: Icon(icon, size: 20, color: c.textMuted),
                ),
                const SizedBox(width: Dt.s12),
                Expanded(child: Text(text, style: style)),
                if (count case final n?) Text('$n', style: style),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One conversation in the list: its face, its name and when something was
/// last said, then what was, with ticks, and how much is new.
class _InboxTile extends StatelessWidget {
  const _InboxTile({
    super.key,
    required this.face,
    required this.title,
    required this.line,
    required this.at,
    required this.onTap,
    this.status,
    this.tick,
    this.typing,
    this.draft,
    this.named = false,
    this.unread = 0,
    this.isNew = false,
    this.muted = false,
    this.pinned = false,
    this.selected = false,
    this.onMenu,
  });

  final Widget face;
  final String title;

  /// What the other person is doing now ("With a client").
  final String? status;
  final String line;
  final DateTime at;

  /// Their own message: how far it has got (null: someone else’s).
  final ChatTick? tick;

  /// Who is writing: in place of the last line.
  final String? typing;

  /// What they began to write here and haven't sent.
  final String? draft;

  /// Something new names them with an @.
  final bool named;
  final int unread;
  final bool isNew;
  final bool muted;
  final bool pinned;
  final bool selected;
  final VoidCallback onTap;
  final void Function(Offset at)? onMenu;

  /// How large the faces are.
  static double faceSize(BuildContext context) =>
      context.sizes.isTouch ? 44 : 36;

  static final _time = DateFormat('HH:mm');
  static final _weekday = DateFormat('EEE');
  static final _day = DateFormat('d MMM');
  static final _year = DateFormat('d MMM y');

  static String when(DateTime at, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(at.year, at.month, at.day);
    // (Rounded: a day is 23 hours when the clocks change.)
    final ago = (today.difference(day).inHours / 24).round();
    if (ago <= 0) return _time.format(at);
    if (ago == 1) return 'Yesterday';
    if (ago < 7) return _weekday.format(at);
    return (at.year == now.year ? _day : _year).format(at);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final loud = isNew && !muted;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: loud ? c.text : c.textMuted,
    );
    final mark = theme.textTheme.bodySmall?.copyWith(
      color: loud ? c.text : c.textMuted,
      fontWeight: loud ? FontWeight.w600 : null,
    );
    return Semantics(
      selected: selected,
      child: _Chosen(
        selected,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(Dt.rSm),
          // Touch: held. A mouse: the right button.
          onLongPress: onMenu == null
              ? null
              : () {
                  final box = context.findRenderObject()! as RenderBox;
                  onMenu!(box.localToGlobal(box.size.center(Offset.zero)));
                },
          onSecondaryTapUp: onMenu == null
              ? null
              : (d) => onMenu!(d.globalPosition),
          child: Padding(
            padding: const EdgeInsets.all(Dt.s8),
            child: Row(
              children: [
                face,
                const SizedBox(width: Dt.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                text: title,
                                children: [
                                  if (status case final status?)
                                    TextSpan(
                                      text: '  $status',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(color: c.textMuted),
                                    ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: isNew
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          const SizedBox(width: Dt.s8),
                          Text(when(at, DateTime.now()), style: mark),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (tick case final tick?
                              when typing == null && draft == null) ...[
                            SwapPop(
                              child: ChatTicks(
                                tick == ChatTick.sent ? 1 : 2,
                                key: ValueKey('ticks-${tick.name}'),
                                color: tick == ChatTick.seen
                                    ? seenColor(context)
                                    : c.textMuted,
                                label: switch (tick) {
                                  ChatTick.seen => 'Seen',
                                  ChatTick.got => 'Reached',
                                  _ => 'Sent',
                                },
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: SwapLine(
                              child: typing == null && draft != null
                                  ? Text.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(
                                            text: 'Draft: ',
                                            style: TextStyle(
                                              color: c.tone(Tone.amber).fg,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          TextSpan(
                                            text: draft!.replaceAll(
                                              RegExp(r'\s+'),
                                              ' ',
                                            ),
                                          ),
                                        ],
                                      ),
                                      key: const ValueKey('draft'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: small,
                                    )
                                  : typing != null
                                  ? Row(
                                      key: const ValueKey('typing'),
                                      children: [
                                        TypingDots(
                                          color: c.tone(Tone.green).fg,
                                          size: 4,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            typing!,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: small?.copyWith(
                                              color: c.tone(Tone.green).fg,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    )
                                  : Text(
                                      line,
                                      key: ValueKey(line),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: small,
                                    ),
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
                          if (pinned) ...[
                            const SizedBox(width: 6),
                            Icon(
                              Icons.push_pin,
                              size: 14,
                              color: c.textMuted,
                              semanticLabel: 'Kept at the top',
                            ),
                          ],
                          if (named) ...[
                            const SizedBox(width: 6),
                            Semantics(
                              label: 'You were named',
                              child: const _Named(),
                            ),
                          ],
                          SwapPop(
                            child: unread > 0
                                ? Padding(
                                    key: ValueKey(unread),
                                    padding: const EdgeInsets.only(left: 6),
                                    child: Semantics(
                                      label: 'New messages',
                                      child: CountBadge(unread, forYou: !muted),
                                    ),
                                  )
                                : isNew
                                ? Padding(
                                    key: const ValueKey('marked'),
                                    padding: const EdgeInsets.only(left: 6),
                                    child: Semantics(
                                      label: 'Marked as unread',
                                      child: Container(
                                        width: 10,
                                        height: 10,
                                        decoration: BoxDecoration(
                                          color: muted ? c.textMuted : c.accent,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The row of the open chat: its colour comes and goes softly.
class _Chosen extends StatelessWidget {
  const _Chosen(this.on, {required this.child});

  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: on ? 1 : 0),
      duration: Motion.of(context, Motion.medium),
      curve: Motion.curve,
      child: Pressed(to: .985, child: child),
      builder: (context, t, child) => Material(
        color: c.selectedBg.withValues(alpha: c.selectedBg.a * t),
        borderRadius: BorderRadius.circular(Dt.rSm),
        child: child,
      ),
    );
  }
}

/// "@": something new in the group names them.
class _Named extends StatelessWidget {
  const _Named();

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
      child: Icon(Icons.alternate_email_rounded, size: 12, color: c.onAccent),
    );
  }
}
